# Zinc compiler architecture

Zinc is self-hosted. The canonical compiler is written in Zinc. A clean checkout
uses a bundled native compiler seed and Clang/LLVM to build and verify later
compiler generations.

## Pipeline

```text
Zinc source
    -> module loader + lexer
    -> parser + type rules
    -> typed Zinc IR
    -> selected backend
        -> LLVM IR -> Clang/LLVM -> executable (default)
        -> native x86-64 -> Linux ELF executable
        -> WebAssembly -> wasm32-wasip1 module
```

## Source layout

Compiler sources are grouped by responsibility rather than build-order numbers:

```text
compiler/src/
    core/       shared compiler state and type definitions
    frontend/   module loading, lexing, symbols, parsing, and lowering to IR
    ir/         typed IR, validation, and optimization passes
    backend/    target-specific lowering (LLVM and native x86-64)
    driver/     top-level compiler and output orchestration
```

The dependency order remains explicit in `compiler/sources.list`; directory
names describe ownership, not an implicit compilation order.

## Typed Zinc IR

Function bodies are no longer emitted as LLVM while parsing. Frontend modules
append typed target-neutral operations through `compiler/src/ir/ir.zn`.
Examples include:

- `stack_alloc`, `load`, `store`
- integer/float arithmetic and comparisons
- `array_addr`, `pointer_addr`, `field_addr`
- conversions and boolean normalization
- `call`, `phi`, `branch`, `cbranch`, `return`
- allocation/reallocation/free operations

Operands are opaque handles (`$v`, `$p`, `$g`, `$s`) rather than LLVM register,
parameter, global, or string-address syntax. A function is lowered only after
its body has been parsed and type-checked.

The IR builder now stores function records in growable parallel field arrays
(`op`, `a`, `b`, `c`, `d`, `e`) instead of repeatedly rebuilding one giant
serialized string. A compatibility serializer currently feeds the existing
validator/optimizer boundary; later passes can migrate directly onto the
structured arena without changing frontend semantics. This removes the main
quadratic string-growth cost while preserving the target-neutral IR contract.

## LLVM backend

All concrete LLVM instruction text, primitive target spellings, ABI lowering,
runtime symbol mapping, and LLVM operand rendering live in:

```text
compiler/src/backend/llvm/*.zn
```

Parser/type modules should not contain LLVM instructions or call backend
functions directly. `tests/backend_boundary.sh` enforces that rule.

## Backend evolution

A Zinc-written WebAssembly backend (`compiler/src/backend/wasm`, selected with
`ZINC_BACKEND=wasm`) emits complete wasm32-wasip1 modules without LLVM; it powers the
browser playground. See [WebAssembly status](WASM.md).

The LLVM backend is the production backend today. An experimental `--wasi`
driver path links a supported subset of Zinc and its runtime into a runnable
wasm32-wasip1 command module, while `--emit-wasm-object` provides a lower-level
object smoke test. Both use LLVM IR. See [WebAssembly status](WASM.md) for the
supported boundary and the separate direct backend.

The backend directories are organized by target:

```text
compiler/src/backend/
    llvm/
    native/
    wasm/
```

This keeps backend replacement a code-generation project instead of a compiler
frontend rewrite.

## Native x86-64 backend

The [Windows x64 target](NATIVE_WINDOWS.md) shares the instruction emitter,
stack layout and private Zinc calling convention with the Linux targets.
It uses a separate PE32+ writer and Microsoft x64 calling sequences at CRT
boundaries. The compiler loads `runtime/windows.zn` for file, path and
process helpers and includes it in the dependency file. Private CRT imports
use integer and pointer arguments. Child handles stay pointer-sized behind
integer tokens. The following standalone commands target Linux.

```sh
bin/zinc examples/calculator.zn --backend native -o build/calculator
build/calculator 6 mul 7
# The equivalent low-level compiler invocation
ZINC_BACKEND=native bin/zincc examples/calculator.zn build/calculator
```

This experimental backend emits a standalone, fixed-address Linux x86-64
executable. It uses Linux syscalls and has no dynamic linker dependency.
The driver accepts `--backend native` for source files, package builds and
package runs. Package cache keys include backend selection. The driver rejects
combinations with `--native`, linker arguments, LLVM/Wasm output options,
WASI or SCG batch sizes. Optimization flags for Clang have no effect on the
direct emitter. Use the default LLVM path for unsupported operations.

| Area | Direct backend support |
| --- | --- |
| Control flow | Branches, loops, recursion, forward calls and `match`. Phi inputs are copied on the selected edge, with all inputs saved before destinations change. |
| Values | Signed 32-bit arithmetic, bitwise operations, comparisons, booleans, characters, pointers, nested fixed arrays and structs. Aggregate loads and calls preserve value semantics. |
| Floating point | Binary64 addition, subtraction, multiplication, division, comparisons and numeric casts. Decimal literals allow up to 15 significant digits and 15 fractional digits. Remainder and float formatting are unsupported. |
| Text and bytes | `str.len/at/eq/starts/trim/chr/slice/concat`, `int.str`, byte buffers, slicing, concatenation, conversion, equality and payload pointers. |
| Input and output | `io.print` and interpolation for strings, integers, characters and booleans. `io.read_line` reads up to 4095 bytes. A null string prints an empty line. |
| Files | Text and binary regular-file reads and writes, copy, exists, remove, rename, mkdir, rmdir, chdir and cwd. |
| Process | `main []` or `main [int argc, ptr str argv]` returning `int`, plus borrowed values from `process.env`. |
| Memory | Checked allocation, reallocation and free. A failed reallocation preserves the old mapping. Strings returned by allocating operations can be released with `sys.free`. |

Directory enumeration, path helpers, process execution, networking, external
C calls and linking libraries still require another backend. Calls to missing
runtime functions fail compilation. The checked-in seed uses LLVM for the initial bootstrap. See the [roadmap](NATIVE_BACKEND_ROADMAP.md).

### Calling convention and ELF layout

The entry stub reads the initial Linux stack, saves the environment vector in
`r15`, calls `main` and exits with its result. The first six arguments use
`rdi`, `rsi`, `rdx`, `rcx`, `r8` and `r9`. Further arguments occupy eight-byte
stack slots in order, with padding to keep the stack 16-byte aligned before
calls. Each function reserves its own frame once. Scalar results use `rax`.

The standalone convention passes floating-point bits in general-purpose
registers or stack slots. Aggregate arguments use addresses of value copies
and aggregate results use caller-owned storage passed in `r10`. These are
private conventions. [SCG](SCG.md) restricts mixed object calls to its
separately checked System V integer subset.

The ELF writer maps headers and code read/execute. When data is present it
starts on a separate 4096-byte boundary with read/write permissions. The
stack is non-executable. RIP-relative references and absolute string pointers
use the same layout calculation as the writer. The compiler writes a sibling
temporary file and renames it after successful emission and permission setup.

Run `make native-backend-elf-check native-llvm-differential-check` for the ELF,
driver and parity suites. Run `make scg-preflight-check` for object integration.

### Native C linking and self-hosting

`--backend native-cc` uses the same x86-64 instruction emitter. The compiler
writes a relocatable ELF64 object directly. GCC links `build/zinc-core.o`, the
application object, system C startup code and libc.
This path requires Linux x86-64, GCC, GNU binutils and glibc development
files. Set `ZINC_CC` to select a compatible GCC executable. The regular
`--backend native` still emits standalone ELF directly.

For a single source file, `--backend native-object` stops before GCC. The
output defaults to a `.o` file and contains a complete program with one
exported entry point, `main`. Zinc resolves internal calls and emits ELF
RELA entries for external calls, RIP-relative data references and pointers
in global initializers. Library declarations and runtime dependencies must
be supplied at the manual link step. For example,

```sh
bin/zinc examples/calculator.zn --backend native-object -o build/calc.o
readelf -SWrs build/calc.o
gcc -no-pie build/calc.o build/zinc-core.o -lm -o build/calc
```

The x86-64 emitter keeps single-use integer arithmetic and comparison
results in EAX when the next instruction consumes that operand first.
It moves overlapping live values into R10D and R11D across sequences of
integer arithmetic and comparisons. It spills when the pool is full or
before operations that can clobber these registers.
The per-function mention counts include the definition, phi inputs and
every use. Counters saturate at three, so a collision can only cause an
extra spill. Calls and label boundaries fall back to stack slots.

The native emitter passes scalar arguments directly in registers and saves
overflow arguments for aligned stack calls. Standalone inline operations
can reserve scratch slots for inputs they reuse. The emitter uses short
stack displacements and signed 8-bit immediates when they fit. Checked
`bytes.at`, `bytes.set` and `bytes.len` share the same inline machine code
across standalone and linked builds.

The linked mode adds C calls, float formatting and remainder, directory
listing, lexical path operations and process spawning, waiting and execution.
Allocation, reallocation and owned strings use the C heap. Environment values
are borrowed. Programs using `net.call` also link the optional network runtime
and need libcurl, OpenSSL and pthreads. Use `link 'm'` for a system library
or repeat `--link-arg` for object files and other linker inputs. Use absolute
object paths when calling the launcher outside the repository. Explicit link
arguments disable package cache reuse.

Declared C functions use System V AMD64 scalar calling conventions with
independent general-purpose and XMM register assignments and aligned stack
arguments. A Zinc integer passed as C `long` is sign-extended and a returned
`long` is narrowed to 32 bits. C structs and arrays must be passed by pointer.
Variadic declarations and callback exports are outside this ABI. The normal
Zinc-to-Zinc calling convention remains private. Decimal literal precision
limits are shared with standalone mode.

`make native-selfhost` consumes `ZINC_NATIVE_SEED` (default `build/zincc`),
concatenates the compiler manifest and builds three generations with
`ZINC_BACKEND=native-cc` and Clang disabled. It compares the final two
executables, then checks the driver, an external C call and a standalone
calculator before publishing `build/zincc-native` and `build/zinc-driver-native`.
The default bootstrap binaries and trusted seed are left in place.
`ZINC_NATIVE_HOST=1` selects those native tools in both launchers.
Select the output backend separately with `--backend native-cc` or
`--backend native`. The default output backend is still LLVM.

Run `make native-cc-check` for C linking and rollback, optionally with
`ZINC_TEST_NET=1` to check the network runtime locally. Run
`NATIVE_BACKEND=native-cc make native-llvm-differential-check` to compare
the linked mode with LLVM.

### Native runtime written in Zinc

`make compiler` compiles [runtime/core.zn](../runtime/core.zn) into
`build/zinc-core.o` with the internal `native-runtime` target. This is an
ELF library object with no main. The writer exports the `zn_` functions and
keeps helpers local. Its calling convention is specific to the runtime.

The core implements all 39 exports in Zinc. The exported `zn_float_str`
accepts a binary64 value in XMM0. The other exports take integers and
pointers. A byte buffer starts with an eight-byte little-endian length
followed by its binary payload. Bounded copies, comparisons and byte access
use private compiler intrinsics.

The runtime calls Linux x86-64 directly for file I/O, directory listing,
current directory lookup, line input, waiting for children and exiting
after a failed exec. Read and write loops retry EINTR and handle short
transfers. File reads require a seekable source whose length fits a Zinc
integer. Text reads also reserve a byte for the terminator. Directory
listing validates each `getdents64` record and grows a single output buffer.
The kernel working-directory lookup has a 4096-byte limit including NUL.
Line input reads from descriptor 0, so avoid mixing it with buffered C
input on the same descriptor.

The eight remaining core imports are `calloc`, `reallocarray`, `free`,
`strlen`, `getenv`, `fork`, `execvp` and `snprintf`. The compiler and
individual programs may import other symbols themselves. The standalone
backend uses its own syscall-based runtime.

`make native-runtime` copies the core object to `build/zinc-native.o` for
`native-ld`. The internal `native-runtime-shared` target directly emits
`build/libzinc-native.so` from the same Zinc source. No C compilation or
external linking is needed for either artifact with a compatible Zinc
compiler. Rebuild both with a working native compiler using

```sh
make native-runtime native-shared-runtime ZINC_RUNTIME_COMPILER=build/zincc-dynamic
```

A dynamic compiler needs its existing library to start. To regenerate a
missing library, use a compiler with the runtime linked in, such as the
`native-ld` build of `build/zincc-native`. Run `sh tests/native_runtime.sh`
to check exports, allowed imports, ELF permissions, relocation of global
pointers, publication rollback and the C ABI for both formats.

### Direct linking with GNU ld

`--backend native-ld` emits the same ELF object as `native-object` and
passes it directly to GNU ld. It links a prebuilt runtime, glibc startup
objects, libc and libm. The resulting non-PIE executable requests immediate
symbol binding, RELRO and a non-executable stack. The target is Linux x86-64
with the glibc loader at `/lib64/ld-linux-x86-64.so.2`. Set `ZINC_LD` to
override `ld` or `ZINC_CRT_DIR` to select a directory containing
`crt1.o`, `crti.o` and `crtn.o`. Use raw linker inputs with `--link-arg`.
GCC driver flags and C source files require `native-cc`.

Run `make native-runtime` to build `build/zinc-native.o`. For networking,
`make native-network-runtime` also builds `build/zinc-net.o`. Only the optional
network object uses `ZINC_CC` (default GCC). Repeat preparation after changes
to the corresponding sources.
The compiler never rebuilds these objects implicitly. Package cache keys
include the runtime objects and linker configuration.

With a current compiler in `build/zincc`, run `make native-selfhost-ld`.
Subsequent rebuilds can start directly from the native binary:

```sh
make native-selfhost-ld ZINC_NATIVE_SEED=build/zincc-native
ZINC_NATIVE_HOST=1 sh tests/native_ld.sh
NATIVE_BACKEND=native-ld make native-llvm-differential-check
```

The bootstrap disables both C compiler drivers and checks for byte-identical
stage 2 and stage 3 compilers. The differential suite separately requires
Clang for its reference builds. Set `ZINC_TEST_NET=1` for the optional local
network capability test.

### Built-in dynamic linker

`--backend native-dynamic` consumes the emitter's in-memory relocations
and writes a fixed-address Linux x86-64 ELF executable. It does not parse
third-party objects or archives. The startup stub passes main, argc, argv
and the loader finalizer to glibc. Calls to imported functions use
RIP-relative jump stubs. The glibc loader resolves one GLOB_DAT relocation
per imported function at startup and protects the dynamic table and GOT
with GNU RELRO. Mutable Zinc data begins on a separate page.

The same writer emits the runtime as an ELF shared object with base-relative
addresses, a SysV hash table for the exported functions and a single
`DT_NEEDED` entry for libc. Global data pointers use `R_X86_64_RELATIVE`.
The runtime has no entry point or interpreter. Its section headers allow
standard C linkers and tools such as `nm -D` to consume it.

The executable requires `/lib64/ld-linux-x86-64.so.2`, libc, libm and the
absolute path to `build/libzinc-native.so` in the build checkout. Run
`make native-shared-runtime` after changing the runtime. Keep the library
and its containing directories trusted. Moving the checkout, cleaning
the build folder or replacing the shared runtime affects existing binaries.
For deployment with the runtime compiled into the application, use
`native-ld` or `native-cc`.

The experimental linker accepts the compiler's libc imports and a small
set of common C calls (see `native_cc_symbol` in `link.zn`). Network calls,
library declarations and extra linker arguments require another backend.
The compiler uses the system chmod helper to publish executables.

`make native-selfhost-dynamic` builds three compiler generations with
`ZINC_CC`, `CLANG` and `ZINC_LD` disabled. It compares the final two
compilers and requires stage 3 to reproduce the prepared shared runtime
byte for byte. The default seed is
`build/zincc`. Select the new compiler and driver using
`ZINC_NATIVE_HOST=dynamic`. Select the output backend separately.
The resulting tools are independent of the existing native-ld pair.

```sh
make native-selfhost-dynamic ZINC_NATIVE_SEED=build/zincc-dynamic
ZINC_NATIVE_HOST=dynamic sh tests/native_dynamic.sh
NATIVE_BACKEND=native-dynamic make native-llvm-differential-check
```

## Middle-end validation and optimization

Function bodies pass through a target-neutral, verified middle-end before any
backend lowering:

```text
parsed + typed function
        |
        v
raw Zinc IR
        |
        v
IR validator
        |
        v
constant/alias optimizer
        |
        v
IR validator
        |
        v
DCE/indexed cleanup
        |
        v
IR validator
        |
        v
CFG reachability + unreachable-block pruning
        |
        v
IR validator
        |
        v
selected backend
```

`ir_run_optimization_pipeline` is the central pass manager. Every transform is
verified before the next pass consumes its output, so malformed target-neutral
IR fails at the pass boundary instead of surfacing later as backend-specific
LLVM damage.

The validator checks the internal record shape, opcode set, SSA temporary
use/definition ordering, branch targets, phi predecessors, call payloads, and
basic-block termination. A validation failure is a compiler-internal error and
prevents backend lowering.

The optimizer is intentionally conservative and target-neutral. Its current
passes include:

- integer/boolean constant propagation and folding
- simplification of constant conditional branches
- immediate store-to-load forwarding for the same local address
- dead-value elimination for pure IR operations only
- indexed dead-value cleanup
- CFG reachability from the implicit `entry` block
- removal of unreachable basic blocks regardless of generated label spelling
- pruning of phi incoming edges whose predecessor blocks were removed

Side-effecting operations (`call`, `store`, allocation, free, printing, and
control-flow terminators) are never removed by dead-value elimination. Whole
blocks containing side effects may still disappear when CFG analysis proves the
block unreachable. Backend-specific peepholes remain the backend's
responsibility; language semantics and middle-end transforms must not depend on
LLVM spelling.

## CFG analysis

`compiler/src/ir/cfg.zn` treats the records before the first explicit label
as the implicit `entry` block. Reachability propagates through `branch` and
`cbranch` successors and conservatively supports block fallthrough. The analysis
repeats for at most the number of blocks, which is sufficient to reach a fixed
point even when a reachable back-edge discovers an earlier label on a later
scan.

The pruning pass emits only reachable blocks. Reachable phi records are rebuilt
with incoming pairs from reachable predecessors, preventing stale predecessor
labels from surviving after block removal. The IR validator runs immediately
after this transform.

This replaces label-name-based cleanup as the correctness mechanism: an
ordinary `if.else` block made unreachable by constant branch folding is removed
just like a compiler-generated `dead.*` block.

## Indexed IR storage

Optimizer v2 keeps each function in one compact serialized arena and builds a
small integer record-start index for repeated middle-end access. This avoids
materializing per-record heap strings or rescanning the entire function for
every pass. Dead-value analysis now runs backward over the index and emits the
kept records in one forward pass.

The shared string-table helpers also avoid allocating temporary key/value
slices for every `map_get` probe; only a matched value is materialized. This is
important because symbol tables, validator state, optimizer alias maps, and CFG
reachability all use the same compact map representation.

On the self-host compiler workload used during this migration, peak memory fell
from roughly 631 MB to about 52 MB while preserving the fixed point. The number
is environment-specific and is documented as a development measurement rather
than a language guarantee.
