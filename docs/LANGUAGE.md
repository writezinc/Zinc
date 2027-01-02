# Zinc language notes

Zinc is designed around a zero-shift typing philosophy. The language is still evolving, but the self-hosted LLVM compiler now covers the public reference surface plus arrays, structs, memory helpers, match expressions, interpolation, and array iteration.

## Lexical rules

- Comments begin with `#` and continue to end of line.
- Strings use single quotes. `\n`, `\r` and `\t` are line feed, carriage return and tab; a
  backslash before any other character stands for that character.
- `[name]` in a string puts in the value of the variable `name`: `str text = 'Score [score]'`.
  See [Strings with values](#strings-with-values).
- Blocks and structural groups use `[` and `]`.
- Identifiers use letters, digits, and `_`, but may not begin with a digit.

Zinc source files use the `.zn` extension.

## Strings with values

A variable name in brackets is replaced by the variable's value wherever a string is used:

```zn
int score = 40
str text = 'Score [score]'
canvas_text 'Lives [lives]', 12.0, 28.0, 16.0
```

- The variable has to be a `str`, `int`, `char`, `bool` or `float`. A `bool` becomes `1` or
  `0`. Only names work, not expressions or fields such as `[p.x]`.
- Brackets that do not hold the name of a variable in scope are ordinary text, as in
  `'[package]'`. In `io.print` they are an error, which catches misspelled names.
- `\[` is always an ordinary bracket: `'\[score] is [score]'`.
- Initial values of globals are constants, so brackets are ordinary text there.
- Each use makes a new string, as `str.concat` does. Where that matters, for example in a loop
  that runs for a long time, make it inside a [`temp` block](#temp-blocks) or free it with
  `sys.free`.

## Values and declarations

```zn
int age = 25
float ratio = 1.5
str name = 'zinc'
bool ready = true
arr values = [1, 2, 3]
```

Pointers use an explicit element type:

```zn
ptr Token tokens = sys.alloc 8
```

## Functions

```zn
fn add_two [int a, int b] int [
    = a add b
]
```

Calls do not use parentheses:

```zn
int result = add_two 10, 20
```

Call arguments bind tighter than textual binary operators: `fib n sub 1` means
`[fib n] sub 1`. Group a computed argument in brackets, as in `fib [n sub 1]`.
The compiler warns when a function calls itself with its own parameters unchanged
and then applies an arithmetic operator to the result, because that call never stops.

A function must end with `= value` on every path. A `while [true]` loop with no
`break`, and a call to C's `exit` or `abort`, count as never reaching the end.

A statement has to do something: one that only works out a value, such as the
`99` left over in `x = a add b 99`, is an error. A local that nothing reads gets
a warning; start its name with `_` or `ignored` to say that is meant.

## Textual operators

Arithmetic: `add`, `sub`, `mul`, `div`, `mod`.

Negative numbers: a minus sign goes directly before a number, a name, a call or brackets, and binds tighter than any operator. It never subtracts; that is `sub`. Global initializers take negative numbers too.

```zn
int low = -40
int up = -low
int gap = -5 add 3
int flipped = -[low add 1]
int near = between -2, 3
```

Comparison: `eq`, `ne`, `gt`, `lt`, `ge`, `le`.

Logical: `and`, `or`, `not`.

`and` stops at the first side that is false and `or` at the first that is true; what comes after it does not run. The left side can therefore make sure that the right side is safe:

```zn
if [item ne null and item.count gt 0] [ use item ]
while [i lt size and text[i] ne 32] [ i = i add 1 ]
```

Before this, both sides always ran. When a right side has to run every time, call it first and use its result.

Bits (ints only): `band`, `bor`, `bxor`, `shl` (shift left), `shr` (shift right keeping the sign) and `ushr` (shift right bringing in zeros, Java's `>>>`). They bind like `mul`, so `x shl 3 add 1` is `[x shl 3] add 1`.

```zn
int rgb = [red shl 16] bor [green shl 8] bor blue
int low = value band 255
```

A float may be written with a power of ten: `1.0e-5`, `2.5e3`, `4e2`.

## long and f32

`long` is a 64-bit int and `f32` a 32-bit float, the sizes Java calls `long`
and `float`.

```zn
long seed = [seed mul 25214903917 add 11] band 281474976710655
int bits = [seed ushr 16] as int

f32 speed = 0.98
f32 next = speed mul 0.5
```

- An int becomes a long or an f32 by itself. Going back needs `as int`.
- A number too large for an int is a long.
- `long` with `int` gives a long. `f32` with `int` or `long` gives an f32.
- A number written with a dot takes the type of the f32 beside it, so
  `speed mul 0.5` stays an f32. Put a float variable into an f32 with `as f32`.
  An f32 and a float variable give a float.
- `as` binds tighter than the other operators: bracket first, as in
  `[seed ushr 16] as int`.
- A C function declared to return `long` gives an int unless a long wants it:
  `long now = time null` keeps all 64 bits.

They work in normal, `--release`, `--quick` and `-g` builds, and not yet with
`--backend native`, SCG or WebAssembly. An f32 cannot be a global yet.

## Function pointers

`fn [int, int] int` is the type of a function that takes two ints and returns an
int. `&name` is the address of a function, and `.call` calls through it.

```zn
fn add_up [int x, int y] int [
    = x add y
]

struct Block [
    fn [int, int] int on_use
]

fn apply [fn [int, int] int op, int x, int y] int [
    = op.call x, y
]

# inside a function
fn [int, int] int f = &add_up
int five = f.call 2, 3
Block stone = Block [&add_up]
int nine = stone.on_use.call 4, 5
```

- `&name` takes a Zinc function of this file or `&module.name`, not a C or
  built-in function.
- A function with no parameters is called with `.call []`.
- A function pointer can be `null`, kept in a struct, an array or on the heap,
  passed and returned. In a global, such as a table of structs, it starts as
  `null` and `main` sets it.
- Like `long`, it does not work with `--backend native`, SCG or WebAssembly, and
  the strict borrow check rejects calls through one.

## Addresses

`&` before a variable, an array element or a struct field gives a pointer to it:
`&count`, `&boxes[i]`, `&box.min`. A function can then change it through the
pointer, as `p[0] = p[0] add 1`. The pointer is only good while what it points
at exists, so the address of a local cannot be returned. The experimental
strict borrow check does not follow the address of a local yet and reports it.

```zn
fn grow [ptr Box box] int [
    box[0].max = box[0].max add 10
    = 0
]

# inside a function, with arr Box 2 boxes
grow &boxes[i]
```

## Conditionals

```zn
if [count gt 0] [
    io.print 'non-empty'
]
else [
    io.print 'empty'
]
```

`else if` checks another condition when the ones before it were false:

```zn
if [n lt 0] [ = -1 ]
else if [n eq 0] [ = 0 ]
else [ = 1 ]
```

## Enums and generic functions

```zn
enum Status [ Idle, Ready, Done ]

generic T [int, float, Status] fn identity [T value] T [
    T copy = value
    = copy
]

fn main [] int [
    Status state = identity_Status Status.Ready
    = match state [
        is Status.Idle, Status.Done [ 0 ]
        else [ identity_int 42 ]
    ]
]
```

These experimental declarations belong at the top level of the entry
file. Members of enums without payloads are integer constants numbered from zero in
declaration order. Use commas or newlines between members. The enum name
acts as an alias of `int`, so mixing integers and different enums is allowed.
Explicit tag values and exhaustive checking are not implemented.

A variant can carry a value of one named type. The following example
constructs a result, infers the specialization of `identity` and binds its
payload only inside the matching arm.

```zn
enum Result [ Empty, Ok [int], Error [str] ]
generic T [Result, int, float] fn identity [T item] T [ = item ]

fn main [] int [
    Result value = identity Result.Ok [41]
    = match value [
        is Result.Ok as n [ n add 1 ]
        is Result.Error as text [ str.len text ]
        is Result.Empty [ 0 ]
        else [ 1 ]
    ]
]
```

A payload enum is an aggregate. Its representation contains a tag and a
field for each data-bearing variant. Inactive fields are zero-initialized.
Use `is Result.Ok` to ignore the payload, or `is Result.Ok as n` to bind it.
An arm with a binding accepts one pattern. The fallback arm is required.
To carry several values, use a named struct as the payload.

A generic function declares one type parameter and a list of concrete
type names. The compiler generates a function named `name_Type` for each
entry and type-checks each body independently. The first example creates
`identity_int`, `identity_float` and `identity_Status`. Reserve the parameter
identifier for type references throughout the signature and body.
The compiler substitutes whole identifier tokens and leaves comments and
string literals intact. Use named types, including structs. Inline array
and pointer specializations and generic exports are not supported.

Calling the base name selects the unique listed specialization whose
parameter types exactly match the arguments. Arguments are evaluated once.
The result context does not select a specialization. Implicit numeric
conversions are not used for selection. When two specializations have
identical signatures, such as `int` and its alias `Status`, use their
explicit names. A missing or ambiguous match is a compile error.

## Match

```zn
fn classify [int kind] str [
    = match kind [
        is 1, 3, 5 [ 'word' ]
        is 2 [ 'number' ]
        else [ 'unknown' ]
    ]
]
```

A comma separates alternative patterns within one `is` arm. Zinc evaluates
the target once and compares patterns from left to right. The first match
selects the result and skips all remaining patterns. Group function calls
as in `is 0, [next_value n] [ 42 ]` to keep argument commas unambiguous.

## Arrays

```zn
arr values = [10, 20, 30]
values[1] = 25

int first = values[0]
```

Array element type is inferred from the literal. The self-hosted compiler supports indexing, assignment, and array iteration for the current parity surface.

An index written as a number has to be inside the array, or the program does
not compile. `zinc -g` makes a debug build that also checks every other array
index while the program runs, and stops with the file and line. Indexing a
`ptr` is not checked: a pointer does not carry a length.

## Debugging and profiling

`zinc app.zn -g` makes a program that `gdb` and `lldb` understand: breakpoints
by file and line, backtraces with line numbers, and printing of parameters,
locals, globals, strings and structs. It is not optimized unless `-O1` or
higher is also given.

```sh
zinc app.zn -g -o app
gdb -ex 'break app.zn:20' -ex run app
```

`zinc app.zn --profile` makes a program that prints, when it exits, where its
CPU time went: `self` is time in the function itself, `total` includes what it
calls. It works with `--release`, on Linux and macOS.

```
profile: 117 samples of CPU time
   self  total  function
  95.7%  95.7%  slow
   2.6%   4.3%  add_fib
```

A function of another file appears as `file$name` in symbol names, such as in
`perf` or `nm`; `-g` backtraces and the profile show `file.name`.

## Loops

```zn
int i = 0
while [i lt 10] [
    i = i add 1
]

loop item in values [
    io.print 'item: [item]'
]
```

`break` and `continue` are supported in the current loop forms.

## Source modules

Import another source file with a path relative to the importing file:

```zn
use './math.zn'
```

The compiler loads imported files before the importer, ignores repeated imports,
and reports missing files and import cycles. Imports can name a module alias and
call its functions with that prefix:

```zn
use './math.zn' as math

int total = math.add_two 10, 20
```

Modules can export functions, types, and globals with `pub`, for example
`pub fn`, `pub struct`, and `pub int value = 1`. If a module uses any `pub`
declaration, only its public declarations are available through aliases or
unqualified imported lookup. Modules without `pub` keep legacy visibility for
compatibility. Imported declarations have module-specific symbols, so modules
can safely define the same name when callers use aliases. See
[Modules](MODULES.md) for the exact rules.
Fields in an explicitly exported struct are private unless marked `pub`; a
struct with private fields must be created by code inside its defining module.

## Generic modules

A file that starts with `generic module [T]` is compiled once for each set of
types it is used with, and inside it `T` is that type:

```zn
generic module [T]

pub struct Box [
    pub T value
]

pub fn keep [ptr Box box, T value] int [
    box.value = value
    = 0
]
```

```zn
use './box.zn' [int] as numbers
use './box.zn' [str] as names
```

A use with types needs a name. The types can be built-in types, `ptr` types,
enums, and structs declared in the using file, in a file it imported above
without a name, or as `module.Name`.

## Standard library

These ship with Zinc; `use 'std/...'` finds them from any program.

```zn
use 'std/list' [Mob] as mobs          # a growable list
use 'std/map' [int] as counts         # a hash map from str
use 'std/intmap' [ptr Chunk] as chunks # a hash map from long or int
use 'std/binary' as binary            # reading and writing binary data
```

A list (`std/list`):

```zn
ptr mobs.List herd = mobs.new []
mobs.push herd, cow
Mob first = mobs.get herd, 0
ptr Mob stored = mobs.at herd, 0     # to change it in place
int count = herd.len
mobs.free herd
```

It also has `set`, `pop`, `insert`, `remove`, `swap_remove`, `clear` and
`reserve`. An index out of range stops the program and says so.

A map (`std/map`, or `std/intmap` for `long` keys):

```zn
ptr counts.Map seen = counts.new []
counts.set seen, 'stone', 1
int n = counts.get seen, 'stone', 0   # 0 when it is not there
bool there = counts.has seen, 'stone'
counts.remove seen, 'stone'
int i = counts.next seen, 0           # walks the entries
while [i ge 0] [
    str name = counts.key_at seen, i
    int value = counts.value_at seen, i
    i = counts.next seen, [i add 1]
]
counts.free seen
```

Binary data (`std/binary`) is big-endian, as Java and network formats write it;
functions ending in `_le` are little-endian:

```zn
ptr binary.Reader r = binary.open 'level.dat'   # null if it cannot be read
int version = binary.i32 r
long seed = binary.i64 r
str name = binary.utf r              # two bytes of length, then the text
bool whole = not r.failed            # set by reading past the end
binary.close r

ptr binary.Writer w = binary.writer []
binary.put_i32 w, version
binary.put_utf w, name
binary.save w, 'copy.dat'
binary.free w
```

The building blocks are also built in: `fs.read_bytes`, `fs.write_bytes`,
`float.bits` and `float.from_bits` (a float's 64 bits as a `long`),
`f32.bits` and `f32.from_bits` (as an `int`), and `sys.panic 'why'`, which
prints the message and stops the program.

### Threads and channels

```zn
use 'std/thread' [ptr Job] as workers   # threads running fn [ptr Job] int
use 'std/channel' [int] as numbers      # a queue between threads
use 'std/sync' as sync                  # mutexes and conditions
```

```zn
fn work [ptr Job job] int [
    int n = 0
    while [numbers.receive job.queue, &n] [     # false once closed and empty
        sync.lock job.mutex
        job.total = job.total add n
        sync.unlock job.mutex
    ]
    = 0
]

fn main [] int [
    ptr Job job = sys.alloc 1
    job.queue = numbers.new 16
    job.mutex = sync.mutex []
    job.total = 0
    ptr workers.Thread t = workers.start &work, job
    numbers.send job.queue, 5                   # waits while full
    numbers.close job.queue
    workers.join t                              # what `work` returned
    io.print job.total
    numbers.free job.queue
    sync.free job.mutex
    sys.free job
    = 0
]
```

- `workers.start &fn, value` runs `fn` with `value` on a new thread; join every
  thread once.
- Channels also have `try_receive`, which does not wait. `send` gives false when
  the channel is closed. Free a channel only after every thread using it has
  been joined.
- `sync` has `mutex`, `lock`, `unlock`, `free`, `cond`, `wait`, `signal`,
  `broadcast`, `free_cond` and `cpu_count`.
- Threads share globals and the heap. Nothing stops two threads changing one
  value at once: lock it, or send it through a channel and stop using it.
- Strings sent through a channel are copied out of the sender's temp block and
  stay on the heap.
- They use POSIX threads (winpthreads on Windows) and need the LLVM or C
  backend. `--borrow strict` accepts `std/sync` and `std/channel`, but not
  `std/thread`, which calls through a function pointer.

A list or map does not own what its items point to: freeing it frees only its
own memory. `--borrow strict` accepts `std/list` and `std/binary`, and does not
accept the maps yet. The library needs the LLVM or C backend.

## Structs

```zn
struct Token [
    int kind
    str text
    int line
]

ptr Token tokens = sys.alloc 2
tokens[0].kind = 1
```

## Runtime surface

The current compiler/runtime surface includes:

- `io.read_text path`
- `io.write_text path, text`
- `io.print value`
- `int.str value` and `float.str value` for numeric-to-string conversion
- `str.len value`
- `str.at value, index`
- `str.slice value, start, end`
- `str.concat a, b`
- `str.eq a, b`
- `str.starts value, prefix`
- `str.trim value`
- `str.chr code`
- `int.str value`
- `sys.alloc count`
- `sys.realloc ptr, count`
- `sys.free ptr`

## Memory and lifetime

Assignment, arguments and returns copy the handle for `str`, `bytes` and
`ptr T`. They do not copy the underlying storage or automatically transfer
ownership. When returning an allocation to a caller, document who frees it.

- String literals have static storage. Never free them. On LLVM and direct Linux x86-64,
  `str.slice`, `str.concat`, `str.trim`, `str.chr` and `int.str` create independent
  heap strings. LLVM also supports `float.str`. Release owned heap strings with `sys.free`.
- `bytes.alloc`, `bytes.from_str`, `bytes.slice` and `bytes.concat` create
  independent buffers. `bytes.to_str` creates an independent heap string.
  Use `bytes.free` once for each owned bytes buffer. `bytes.ptr` borrows its
  data pointer, which is valid only while that buffer is alive.
  It exposes packed bytes for FFI. Use `bytes.at` and `bytes.set` for byte
  indexing in Zinc. A Zinc `char` occupies four bytes on the LLVM backend.
  When the compiler can prove a `ptr char` comes from `bytes.ptr`, it
  rejects indexing that pointer as a Zinc character array.
  The compiler can diagnose indexing such a pointer after a nearby free
  in the same block, or passing it as an `extern fn` argument after the free,
  including through local aliases.
- `sys.alloc` allocates storage for the requested number of elements.
  On LLVM and direct Linux x86-64, `sys.alloc` and `sys.realloc` return `null` for
  nonpositive counts or sizes that overflow the allocation size limit.
  A rejected `sys.realloc` leaves the original allocation intact.
  Use `sys.free` on the owned base pointer. For a positive-size reallocation,
  save the result of `sys.realloc` separately and update the owner only after
  success. On success, use the returned pointer and discard old aliases.
  The compiler rejects `sys.realloc` on a locally proven `bytes.ptr` view
  or a pointer it can prove was just freed in the same block.
- Freeing an allocation invalidates all aliases. Never return a pointer into
  a function's own stack or free stack storage, a borrowed pointer, or an
  interior pointer. The compiler diagnoses some locally visible cases.
  It also rejects consecutive frees of the same variable when it can trace
  that variable to a heap allocation in the same block.
  A direct pointer index or bytes access immediately after such a free
  also produces a diagnostic.
  For `bytes`, the compiler can also follow assignments between nearby local
  variables in the same block. A slice, concatenation or fresh allocation
  has its own lifetime.
  For a simple `if/else`, it also diagnoses a nearby access or free
  when every arm that reaches the join released the buffer held in the
  local variable. An arm that ends with `return` does not reach the join.
  Local integer calculations and writes to distinct stack slots can
  intervene between the join and the access.
  A local alias assigned after the join retains the lifetime of its source.
  Read-only bytes builtins such as `bytes.len` can also intervene.
  If a simple conditional frees the buffer on only one reaching path,
  the compiler warns and can still produce output. These warnings also
  appear in successful `--check-json` results and in the Zinc language server.
  Tracking lifetimes across calls and control flow remains the caller's
  responsibility.

## Temp blocks

The body of every loop that can make strings is a temp block: the strings a turn
makes and does not keep are freed when the turn ends, including those made by
the functions it calls. Nothing needs to be written and they need no `sys.free`.

Strings made inside `temp [ ... ]` are freed the same way when that block ends.
Write one to free strings sooner, or outside a loop.

```zn
fn main [] int [
    str longest = ''
    int i = 0
    while [i lt 1000000] [
        temp [
            str line = str.concat 'item ', int.str i
            if [str.len line gt str.len longest] [ longest = line ]
        ]
        i = i add 1
    ]
    io.print longest
    = 0
]
```

A string that is still wanted after the block is copied out for you. That
happens when it is stored in a variable declared outside the block (or in a
field or element of one), stored in a global, stored through a pointer, or
returned with `=`. Assigning a struct or a fixed array copies the strings it
holds. The copy belongs to where it went: in the example, `longest` is an
ordinary heap string after the block, to be freed like any other. There is
nothing to annotate, and the compiler rejects no program for how it uses these
strings.

- Variables, structs and arrays declared inside the block hold its strings
  without copying them.
- `break`, `continue` and `return` can leave a block from anywhere inside it.
  Blocks can be nested, and a loop can have one in its body.
- `temp` manages only strings. Memory from `sys.alloc` and `bytes` buffers is
  still freed by hand, and a string stored in `sys.alloc` memory is copied to
  the heap, even when the memory was allocated inside the block.
- `sys.free` on a block's string does nothing. `sys.realloc` on one moves it to
  the heap.
- An `extern fn` that keeps a pointer to a string it is given does not see the
  block end. Give it a string made outside the block.
- A string that grows across turns, as in `out = str.concat out, part`, is copied
  once more on each turn, and its earlier values are not freed.
- The LLVM, `--wasi` and `wasm` backends support temp blocks. The direct native
  backend does not yet. It and SCG build loops without them, and reject a
  written `temp [ ... ]`: `--backend auto` uses LLVM for such programs.

Build with `ZINC_AUTO_TEMP=0` to turn the automatic blocks off, for example in a
program whose C library keeps pointers to the strings it is given:

```sh
ZINC_AUTO_TEMP=0 ./bin/zinc app.zn -o app
```

A written `temp [ ... ]` block still works with that setting.

`temp` opens a block only where it cannot mean something else: a variable or
function named `temp` keeps its meaning.

## Calling C libraries

`extern fn` declares a function from a C library, and `link` names the library to link
against. The function name is the C symbol, and calls are type checked like any Zinc call.

```zn
link 'm'
extern fn sqrt [float x] float
extern fn labs [long x] long

float root = sqrt 2.0
```

Parameters and results may be `int`, `float`, `bool`, `str`, `bytes` or any `ptr` type.
Inside an `extern` declaration only, `long` stands for a 64-bit C `long`; in Zinc it is an
ordinary `int`, widened on the way in and narrowed on the way out. Structs and arrays cannot
be passed by value; pass a pointer instead. `pub extern fn` exports the function from a
package, and `link` lines in packages apply to every program that uses them.

The example uses the Linux C ABI. Use the default LLVM backend or
[Linux native C linking](ARCHITECTURE.md#native-c-linking-and-self-hosting).
Standalone `--backend native` cannot link C libraries. Direct WebAssembly output calls its
built-in C library or [functions the host provides](WASM.md#calling-c-and-javascript).

For [Windows DLL imports](NATIVE_WINDOWS.md#import-a-dll), use
`--backend native-windows` and a DLL filename such as `link 'msvcrt.dll'`.
Zinc `float` corresponds to C `double`. The PE writer accepts up to eight
fixed arguments and rejects `long`, variadic calls and aggregate values.

## Self-hosting

The compiler source is organized by responsibility under `compiler/src/`: shared state, frontend, IR, backend, and driver. The build concatenates these modules in dependency order, bootstraps Stage 1 with the trusted seed compiler, then later generations are compiled by Zinc itself.

The bootstrap implementation, compiler tools, runtime modules, generated runtime symbols, and editor integration use Zinc names.
