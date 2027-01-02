# Selective Code Generation (SCG)

SCG compiles one program with two code generators. LLVM gets the functions
where its optimizer pays off, and Zinc's native x86-64 backend emits the rest.
The aim is LLVM's run time for less build time. It is experimental and
supports Linux x86-64.

```sh
zinc app.zn --backend scg -o app
```

## Which backend to use

| Option | Generator | Use |
| --- | --- | --- |
| none | LLVM | Default |
| `--backend auto` | Native, or LLVM when native cannot build the program | Quick builds while developing |
| `--backend auto --release` | LLVM at `-O3` | Release builds |
| `--backend scg` | Both | Faster builds with optimized hot code |

`auto` runs `native-cc` first. If the native backend rejects the program or
cannot link it, the driver builds with LLVM instead. Source errors are reported
once and do not trigger the fallback. `-O3` and `--release` go straight to LLVM.
`auto` is not available on Windows yet.

## How functions are assigned

`compiler/src/backend/scg/module.zn` builds a call graph from the optimized IR
and fixes every owner before it generates any code. No function is compiled
twice.

1. Functions that `main` cannot reach are dropped.
2. LLVM gets each function with a loop, and each function that calls itself.
3. LLVM also gets small functions (at most 40 IR records) that are called from
   inside a loop, so that it can inline them. This repeats for their callees.
4. A float literal with more than 15 digits needs LLVM, because the native
   backend converts only shorter ones exactly.
5. Floats and structs use different calling conventions in the two backends.
   A function with either in its signature joins LLVM if any caller or callee
   on the other side of such a call is there.
6. The native backend owns everything else.

With `-O0`, steps 2 and 3 are skipped, so almost everything is native.

Set `ZINC_SCG_TRACE=1` to print the owner of each function and the reason.

```
SCG owner loop_sum: llvm (loop)
SCG owner native_back: native
SCG plan: native 13, llvm 7, unused 0
```

## What the two sides share

- **Calls:** the System V AMD64 ABI for integers, booleans and pointers. LLVM
  marks booleans `zeroext`, and native callers extend a returned boolean.
- **Data:** LLVM defines all globals, and native code refers to them by symbol.
  Struct layout, `char` width and the `bytes` header are the same in both.
- **Runtime:** in a mixed program, native code calls the LLVM runtime for
  allocation, printing, input, files and processes. One stdout buffer and one
  stdin buffer keep output in order.
- **Symbols:** the native object exports only the functions that LLVM calls.

`tests/scg_boundary.zn` covers these rules, and `tests/scg_module.sh` compares
its output across all backends.

## Build outputs

`tools/scg_build.py` runs the compiler once with `ZINC_SCG_MODULE_DIR` set and
then links. There are three outcomes:

- A small integer program becomes a static ELF. No linker runs.
- A program without LLVM functions becomes one native object, linked with the
  Zinc runtime by GCC. Clang does not run.
- A mixed program becomes one LLVM module and one native object, linked by
  Clang.

The LLVM runtime is compiled once and cached in `build/scg-runtime-*.o`. The
cache name depends on the runtime sources and the Clang binary.

## Older per-function objects

`--scg-batch-size` and `scg_build.py --batch-objects` still use the first
prototype, described below. It accepts only a small integer subset for native
code and writes separate objects. It stays for the object writer tests and for
comparison.

With a batch option, `tools/scg_build.py` selects
the conservative scalar subset in `compiler/src/backend/scg/capability.zn` for native objects and emits the other
functions together in one LLVM module. It invokes Zinc once, links the outputs
in a private temporary directory, and replaces OUTPUT only after a successful
link. This Linux x86-64 prototype supports ordinary source files and package
build/run entries, including local and installed Zinc module dependencies,
source `link` libraries and the optional native network runtime in mixed builds.
A module with no data declarations where
every function passes the scalar preflight and every call targets an eligible
function in that module uses the direct native ELF path, with no Clang/LLVM
invocation or link step. Other modules use the mixed path with LLVM-owned entry.
A native candidate can call LLVM-owned code and vice versa only through
the currently supported integer function ABI. This remains an experimental path;
a stable backend contract remains future work.

For mixed builds, `python3 tools/scg_build.py SOURCE -o OUTPUT --batch-objects 128`
enables experimental bounded relocatable linking. Groups of at most 128 native
objects are merged sequentially before the final link; native functions are
not recompiled. This reduces the number of inputs to the final linker, but the
compiler still writes one object per function and additional link invocations
can increase build time. Batch sizes from 2 through 512 are accepted. Batching
is disabled by default and is not yet exposed through the Zinc package CLI.
Native-only direct ELF builds skip the linker even when the flag is supplied.

`python3 tools/scg_build.py SOURCE -o OUTPUT --native-batch 64` instead asks the
compiler to emit up to 64 native functions directly into each relocatable ELF
object, including defined symbols and call relocations. This avoids creating a
separate file per function and requires no additional partial-link process.
Batch size is bounded to 2–64, batching is opt-in, and it cannot be combined
with `--batch-objects`. The Zinc CLI exposes the same option for source and
package builds, for example `zinc build PROJECT --backend scg --scg-batch-size 64`
or `zinc SOURCE.zn --backend scg --scg-batch-size 64`. Package cache keys include
the batch size. Direct native-only builds still use the standalone ELF path;
LLVM-only builds create no native object batch.

`python3 tools/scg_benchmark.py --zincc build/zincc --runs 5` compares end-to-end
LLVM builds with native-only and mixed SCG builds on generated scalar fixtures.
It reports median wall time and median peak RSS among compiler/linker child
processes. The fixtures check that each executable returns the same status;
they are microbenchmarks and do not establish performance on real projects.
Use `make scg-benchmark` after building the compiler. Results depend on the
host, toolchain and run count; compare them on the same machine.

`compiler/src/backend/native/x86_64/object.zn` provides an independent ELF64
`ET_REL` writer for one x86-64 function symbol and up to 256 external
`R_X86_64_PLT32` call relocations. Repeated callees share one undefined symbol.
`sh tests/scg_object.sh` checks the object
with `readelf`, links it with C and another generated object, and executes the
result. This writer accepts machine-code bytes from its caller; it is not yet
the general object path. An experimental `ZINC_SCG_OBJECT=function_name`
compiler invocation instead selects one eligible integer
function, lowers it with the native backend, and atomically writes an object
at the requested output path. The function may accept up to six `int` arguments
through the Linux x86-64 System V register ABI and must pass the conservative
preflight. Up to 32 calls to other scalar functions are supported using
`R_X86_64_PLT32` relocations; integer locals are restricted to stores before
loads. A restricted two-return conditional supports signed integer comparisons;
loops, joins and phi nodes remain unsupported. `main`, recursive calls, other
parameter types, pointers and globals remain outside this prototype.
`tests/scg_native_ir_object.sh` and `tests/scg_native_call.sh` exercise C and
LLVM callers and callees, all six argument registers, signed inputs and stack
alignment. `tests/scg_native_branch.sh` covers all six comparisons and signed
boundary values. This is a single-function object probe,
not a mixed compilation mode. General symbols, data,
shared ABI and runtime integration remain open.
The conservative SCG classifier still rejects negative immediates.
The standalone native emitter accepts signed constants. Run `bin/zinc tests/scg_capability.zn -o /tmp/scg-capability`
and then `/tmp/scg-capability` to exercise it. After rebuilding the compiler,
`make scg-preflight-check` also checks classification against real optimized
IR and verifies that enabling the trace leaves LLVM, native and Wasm outputs
unchanged. It also compares deferred LLVM execution with the existing path and
checks failure handling. The trace is diagnostic text on stdout and is intended
for local compiler investigation, not a stable machine-readable interface.

## Open work

- `auto` and SCG on Windows
- Floats and structs across the backend boundary
- Selection from profile data instead of loop structure
- An SCG build script written in Zinc instead of Python

## Acceptance

Tests must prove that native-only SCG succeeds without LLVM installed or
invoked, mixed programs execute calls in both directions and share data safely,
and LLVM-only programs use the LLVM path. Compare outputs and exit status with
the existing backends for control flow, integer widths, pointers, strings,
globals, errors and supported runtime calls. Test malformed and unsupported IR,
missing tools, linker failures, output preservation, and ownership accounting
that records exactly one generator per unit. Inspect generated ELF symbols and
relocations and test cross-backend ABI boundaries independently. Measure clean
and incremental compile time, peak memory, object counts and link time against
native-only and LLVM-only builds on representative workloads; do not claim a
performance win from architecture alone.
