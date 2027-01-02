# Selective borrow checking (experimental)

A compile-time check for use after free, double free, and freeing memory the
program does not own. There is no new syntax and no runtime check. It emits the
same code as without it, except that a program with `# sbc:own` fields clears
those fields when it allocates (in every mode, see below).

```sh
bin/zinc app.zn --borrow strict -o app   # reject what cannot be shown safe
bin/zinc app.zn --borrow warn -o app     # say the same, and build anyway
bin/zinc app.zn -o app                   # off, the default
```

A package can keep it on in `zinc.toml`, which `zinc build`, `zinc run`,
`--check-json` and the language server all follow:

```toml
[build]
borrow = "strict"
```

`ZINC_SBC=off|warn|strict` sets it for one shell. The flag wins over the
variable, and the variable over `zinc.toml`. A package is compiled as a whole, so
its mode covers its dependencies too.

## The rule

A release (`sys.free`, `sys.realloc`, `bytes.free`, or passing a pointer to a
function that does one of these) must be of memory that the function can show
nothing else still reaches:

- it came from `sys.alloc`, `sys.realloc`, a builtin that returns a new string
  or buffer, a function that returns one, or a parameter;
- it has not been stored in a struct, an array, a global or other memory, and
  has not been given to anything that keeps it;
- it has not already been released on any path to this point.

So a pointer that was **read from** memory or a global can be used but not
released. Because nothing stored can ever be released, reading is always safe
and only releases and what follows them need to be followed.

```zinc
ptr int p = sys.alloc 1
ptr int q = p
sys.free p
q[0] = 1          # error: 'q' may already have been released
```

```zinc
ptr Node next = head.next
sys.free head     # accepted: head is a local that was never stored
```

```zinc
sys.free box.data # error: something else may still reach it
```

That last one is accepted once `data` is marked as owning its memory.

## Owned fields and globals

`# sbc:own` on the line above a pointer field or a pointer global says that it
holds the only stored copy of its block. Nothing else in memory points there,
so the block can be released through it.

```zinc
struct Node [
    # sbc:own
    str name
    # sbc:own
    ptr Node next
]
# sbc:own
ptr Node g_list = null          # an owned global starts as null

fn drop [ptr Node item] int [
    while [item] [
        ptr Node next = item.next
        sys.free item.name
        sys.free item
        item = next
    ]
    = 0
]
```

What strict mode then requires:

- **Only a sole copy goes in.** A new allocation, a value moved out of another
  owned field, or a parameter (which the function then takes from its caller).
  Not a literal (copy it with `str.slice`), not a value read from unmarked
  memory, not a value that was stored or kept anywhere.
- **No second copy is made.** A value an owned field holds may be read and
  passed around, but not stored in an unmarked field, global or array, or given
  to something that keeps it.
- **A released or moved-out field is set again** before anything reads it,
  before a call that can reach it, before the pointer it is reached through
  changes, before a store or call that could replace a block on the way to it,
  and before the function returns. Releasing the block that contains
  it is enough. At shutdown this means `sys.free g` followed by `g = null`.
- **Owned fields form trees.** A block can't be put where it may come to own
  itself. Under a block found by walking or returned by a function, only a
  block that owns nothing yet can be put (or one moved out from below there).
- **A struct with owned fields stays behind a pointer.** No locals, parameters,
  returns or copies by value, no reallocating arrays of them, and no casting
  another pointer to it. A struct literal stored into allocated memory is fine.

An allocation of a struct with owned fields stores null into them, whether or
not the check is on. Only the first element of an allocated array is cleared.

### Elements of an array

An owned field of a struct in an array is released by setting it to `null` in
the very next statement:

```zinc
while [i lt count] [
    sys.free items[i].name
    items[i].name = null
    i = i add 1
]
sys.free items
```

The check does not know which element that was, so it ends the use of every
borrow of `name`, from any element, as a call that releases the field would. Any
other statement between the two, or a different index, is rejected. An array of
plain strings or pointers has no field to mark: put each in a struct with one
owned field. Set the owned fields of every element before reading them, since an
allocation clears only the first.

## What is promised

A program that strict mode accepts has no use after free, no double free, and
no release of a literal, borrowed or stored pointer, **provided that**:

- nothing writes out of bounds or through a bad pointer (indexes are not
  checked);
- heap memory is written before pointers are read out of it;
- each `extern fn` does what its comment says, and C code that calls a Zinc
  function hands it memory it really owns;
- no `# sbc:trust` line is wrong.

This is a claim about the design, tested as described below. It has not been
proved.

Not checked at all: leaks, null dereferences, array bounds, uninitialised
memory, data races and integer overflow.

## Foreign functions

An `extern fn` that takes a pointer needs one of these on the line above it,
and one that returns new memory or a handle takes one of the last two:

| Comment | The function |
|---|---|
| `# sbc:borrow` | uses the memory only during the call |
| `# sbc:keep` | may keep the pointer, and never frees it or passes it to Zinc code that does |
| `# sbc:free` | releases every pointer it is given |
| `# sbc:new` | returns memory nothing else holds, and uses its arguments only during the call |
| `# sbc:handle` | returns something the library keeps, which points into none of its arguments, and uses them only during the call |

Without one, strict mode rejects each call that passes a pointer. A pointer
**returned** by a foreign function is taken to point into any pointer argument
or into memory of its own, so it cannot be released, and releasing an argument
ends its use too, unless the function is marked `new` or `handle`.

```zinc
# sbc:new
extern fn strdup [str text] str

fn shout [str word] int [
    str copy = strdup word
    io.print copy
    sys.free copy           # accepted; without the mark it is not
    = 0
]
```

The result of a `new` function is treated like that of `sys.alloc`: release it
once, with `sys.free` or a `# sbc:free` function, or move it into an owned
field. Mark only a function whose result that release is right for, and which
keeps no copy of it: `calloc`, `malloc`, `strdup`, not `fopen` or
`XOpenDisplay`. A function that also keeps an argument, as `XCreateImage` does,
must not be marked `new`. Memory returned through a pointer argument, as by
`posix_memalign`, is not covered.

A `new` function cannot return a pointer to a struct with owned fields, since
nothing says what C left in them; allocate those with `sys.alloc`. Giving the
result another pointer type with `as` is fine for releasing it, but a value
converted that way cannot be moved into an owned field: declare the function
with the type you need. The mark applies to the declaration it is on, so each
module that declares the function repeats it. A `keep` function is not given strings that a temp block may
take back.

With owned fields there is one more: **foreign code does not store into or
release what an owned field holds.**

A handle that a C library keeps track of itself, such as the result of `fopen`
or `XOpenDisplay`, cannot be released with `sys.free`, and the check does not
follow it to its closer. Leave the closer (`fclose`,
`XCloseDisplay`) unmarked and put `# sbc:trust` on the line that calls it. Marking
the closer `free` does not work: the handle is taken to point into the opener's
arguments, so closing it would end their use too.
Mark the opener `# sbc:handle`: the result then has nothing to do with the
arguments, and `sys.free` on it is rejected.

## The escape hatch

`# sbc:trust` on the line above a statement silences the check for that line;
above `fn`, for that function. What it silences is not checked anywhere else.
Without `# sbc:own`, freeing a linked list needs it:

```zinc
while [head ne null] [
    ptr Node next = head.next    # read from memory, so not releasable
    # sbc:trust
    sys.free head
    head = next
]
```

## What is rejected although it is correct

- Freeing what an array or buffer element holds itself. Only struct fields and
  globals can be marked, so wrap each element in a struct with an owned field.
- Freeing anything held by an unmarked field or global.
- Passing a child straight to a function that releases it, as in `drop p.next`.
  Take it out first: `ptr Node rest = p.next`, `p.next = null`, `drop rest`.
- A second pointer into owned data: a tail or parent pointer cannot be stored.
- Moving a block that owns others to a place found by walking, such as joining
  two lists at the tail. Putting a new node there is accepted.
- `sys.free shown` guarded only by `str.eq shown, g`: `shown` may be the global
  itself as far as the check knows.
- A release and a use that never happen on the same run, as in
  `if [owned] [ sys.free p ]` followed by `if [not owned] [ p[0] = 1 ]`.
- Releasing the result of a function that returns an argument, or the result of
  a `# sbc:borrow` function, ends the use of the arguments too.
- A function that returns a literal on one path, whose callers free the result.
  (Freeing a literal does crash, so this is often a real bug.)
- What a function does with its parameters is worked out without regard to
  order: assigning a parameter a new string inside an `if` or a loop and freeing
  it counts as freeing the argument. Assigning it before the function's first
  branch does not.
- `sys.realloc` without a test of its result against null.
- A C function not marked `new` that returns a new block while being given one
  that is freed.
- Two variables given a string in one temp block and both freed after it.

## How it works

`compiler/src/ir/borrow.zn`. It reads the typed IR of each function before temp
copy-out, so every backend gets the same answer, and copy-out only removes
aliases that the check assumed.

1. Every function is reduced to its operations on pointers. This is also where
   a function with none drops out. A load or store through an owned field is
   recorded as a path from a local: `p.next`, `p.next.name`.
2. Over the whole program, to a fixed point, each function gets a summary:
   which parameters it may release or keep, and where its results come from.
   Recursion needs nothing special. A function whose callees did not change is
   not computed again.
3. Only functions that release something are followed through their control
   flow. A variable holds the set of objects it may point to, and a mark when
   that memory may be gone. An object stands for "the latest allocation made
   here" or "all earlier ones", so that a loop that allocates and frees is
   accepted.

For owned fields a variable also records which paths may still hold its value
and where the blocks it owns came from, and summaries record which kinds of
field a function reads, writes and releases, which parameters it takes, and
which of them must arrive owning nothing. A function follows at most 30 paths;
beyond that a field's value can be used but not released.

A function whose analysis would take too much memory is an error in strict
mode, not a pass. A pointer the checker cannot follow is an error too.

`ZINC_SBC_FULL=1` follows every function. It exists to test that choosing the
releasing ones loses nothing. `ZINC_SBC_STATS=1` prints what was followed.

## Testing

```sh
make borrow-check                  # tests/borrow/ok_*.zn and bad_*.zn
python3 -I tests/borrow_fuzz.py 600   # needs clang and valgrind
python3 -I tests/borrow_fuzz.py --owned 600   # programs with owned fields
```

The fuzzer writes random programs. Each one strict mode accepts is run under
valgrind on several inputs, and any memory error is a bug in the check. It also
compares diagnostics with and without `ZINC_SBC_FULL`. Random programs only test
a rule when they have statements aimed at it. While owned fields were written,
three ways to get a use after free accepted were found: two by hand probing that
the fuzzer had missed, and one by the fuzzer after such statements were added.
Expect that there are more. It does not generate
foreign calls, structs passed by value, `net.call` or failing allocations, and
it runs with temp blocks off so that valgrind sees each string released.

## Cost

Nothing is added to the built program by the check. The figures below are
instructions and peak memory of the front end (`zincc`) alone, not of a whole
build with its back end.

| | instructions | memory |
|---|---|---|
| Off, against the compiler without the check (large files) | +0.3 to 0.6% | +0.1 to 0.4% |
| Strict, no `# sbc:own` (large files) | +5.4 to 5.9% | +3% |
| Strict against off, files with `# sbc:own` | +16 to 24% | not measured |

Files of a few functions cost up to 5% more when off and 11% in strict mode,
under half a million instructions. Strict mode was aimed at under 5% and does
not meet it for the front end.

A whole build spends most of its time in the back end. CPU time, strict against
off, median of eight runs: no measurable change for optimised builds of large
files, +2% with `-O0`, and +3% for `packages/zinc-fmt`.

## Not done

- `zinc-cli`, `zinc-fmt` and the examples that call C are accepted by strict
  mode. The C examples are not fully checked: they have 57 `# sbc:trust` lines,
  for containers in arrays, buffers handed to X11 or OpenGL, and C handles.
- No incremental cache and no parallel analysis. The part that could be shared
  out, following control flow, costs about 1% of the front end.
- Elements are not told apart: releasing a field of one ends the use of borrows
  from all of them, and only `null` may be stored straight after.
