# Zinc performance profiles

By default, Zinc emits LLVM IR and uses Clang/LLVM for the final native binary; small release programs go through GCC instead (see below). The public driver keeps `-O2` as the portable default and exposes stronger backend profiles explicitly.

## Driver profiles

Portable baseline:

```sh
./bin/zinc app.zn -O2 -o app
```

Portable release build:

```sh
./bin/zinc app.zn --release -o app
```

`--release` currently maps to `-O3`.

### Release builds through GCC

Where `gcc` on `PATH` is GCC, a release program of up to 24,000 bytes of Zinc
source, imports included (roughly 600 lines), is written as C and compiled by
GCC. That starts and finishes sooner than Clang does. The runtime is still
compiled by Clang, once, so Clang is needed as well.

The C keeps the meaning of the LLVM output: wrapping integers, no strict
aliasing, no fused multiply-add. A function that only computes from its
arguments and calls itself two or three times, like the usual recursive
Fibonacci, is written into itself twice, so that GCC sees the same call more
than once and makes it once. The recursive Fibonacci benchmark then runs in a
thousandth of a second instead of thirteen, because it makes a few thousand
calls instead of thirty million; the calls themselves are no faster.

String work is written to suit GCC: comparing with a literal is written out
byte by byte, concatenating with one does not measure it again, and the
functions behind `temp` blocks and `bytes` indexing are copied into the C. A
program that spends its time building strings can still run a few percent slower
than through Clang. A build uses Clang instead when:

- the program is larger than the limit, where GCC takes longer than Clang;
- `ZINC_RELEASE_BACKEND=clang` or `CLANG` is set;
- `gcc` is missing, is really Clang, or cannot build the program;
- `--link-arg` is given, or the program uses the network runtime;
- the target is Windows or WASI.

`ZINC_RELEASE_BACKEND=gcc` uses GCC for a program of any size. The limit comes
from measurements with GCC 13.3 and Clang 18 on x86-64 Linux; this path has not
been tried on other systems.

### Release builds through Clang

At `-O3`, small runtime functions such as `str.len`, `str.at`, `str.starts`,
`bytes.at` and `free` are offered to the optimizer, which may inline them into
the program, as is `int.str` where it is called inside a loop. Everything else,
`str.concat` included, is called in the compiled runtime, so a build only pays
for what is worth inlining. With
`--link-arg`, or for a program using the network runtime, the program and the
runtime are optimized together at link time instead, which takes longer to
build. A Clang that can do neither still builds release programs. `-O0` to
`-O2` do not use this.

The driver compiles the runtime once per Clang command and keeps the result
under `build/runtime-cache`. A changed runtime file is compiled again, and
`make clean` removes the cache. With `--native`, objects are kept for each CPU,
told apart by `/proc/cpuinfo`; where that cannot be read, they are not cached.

A release build also asks Clang once for the command it links with, then runs
the linker itself, preferring `gold`. If that fails, it links through Clang
again and asks anew next time. Remove the cache after changing the C toolchain,
or installing GCC where a build has already looked for it.

A build that ends in Clang (`-O1` and up) skips Zinc's own IR optimizer, because
Clang repeats its work. `zincc`, `--emit-llvm`, `-O0` and the other backends
still run it.

### Large programs

Clang compiles one module on one core, and some of its passes slow down much
faster than a module grows. When a build ends in Clang and the IR is over
120,000 bytes, the driver does two things before handing it over.

It splits the IR into several modules, one for each 120,000 bytes and no more
than there are processors, and compiles them at the same time. Functions are
ordered so that a caller sits with what it calls, and a small function called
from another module is copied there for Clang to inline. In the programs
measured, the result ran as fast as one compiled whole.

Where nothing else is linked that could call into the program, it also marks
internal every function that no other module refers to. Clang then drops a
function once it has inlined every call. Without this it compiles each one
again on its own. `--link-arg` and `link` keep every function visible.

The part compiles also turn off Clang's x86 domain reassignment pass, which
took about a fifth of the time on the largest generated program and made no
difference that could be measured when it ran.

`ZINC_PARTS=N` asks for N modules whatever the size, and `ZINC_PARTS=0`
compiles the IR as the compiler wrote it. `-O0` builds and link-time
optimization are never split. Each module is a separate Clang process, so a
split build needs more memory.

### Quick builds

```sh
./bin/zinc app.zn --quick -o app
```

A quick build trades speed of the program for speed of the build. Instead of
Clang, the IR goes through `opt` with three cheap passes (`sroa`, one round of
`instcombine`, `simplifycfg`) and then through `llc` at `-O0`, but with the
instruction selector and register allocator of an optimizing build. Nothing is
inlined across functions and loops are not transformed. Large programs are
compiled in parts, as above, and the runtime is the optimized one.

It also skips the compiler's check of its own IR. That check finds mistakes in
the compiler, not in your program, and `opt` verifies the IR anyway. Errors in
your program are reported as in any other build.

On one 4-core x86-64 Linux machine with LLVM 18 and Go 1.27, on generated
programs of 25 to 2000 functions (median of 7 builds, milliseconds):

| functions | default `-O2` | `--quick` | `go build` |
| ---: | ---: | ---: | ---: |
| 25 | 293 | 76 | 108 |
| 200 | 421 | 147 | 199 |
| 800 | 1608 | 482 | 519 |
| 2000 | 4045 | 1195 | 1265 |

The lead over Go depends on the processors. Held to one core, `--quick` was
ahead only on the smallest of the four and about level on the rest. The
programs it built ran 13 to 40% slower than Go's on a tight loop, recursive
calls and struct passing, and about as fast or faster on the others measured. Code
that leans on inlining or loop optimization can be much slower than a default
build: recursive Fibonacci went from 1 ms to 41 ms.

Small programs gain nothing: a default build of a few hundred lines already
takes tens of milliseconds.

`--quick` cannot be combined with `--backend`. For WASI, Windows and programs
that use the network runtime it is the same as `-O0`.

CPU-specific release build:

```sh
./bin/zinc app.zn --release --native -o app
```

`--native` adds `-march=native`. This lets the compiler use instruction-set features available on the build machine, but the resulting binary may not run on older or different CPUs.

Explicit `-O0`, `-O1`, `-O2`, and `-O3` are also accepted. The default remains `-O2` so ordinary builds keep the previous behavior.

Package builds and runs accept the same profiles:

```sh
./bin/zinc build ./project --release
./bin/zinc run ./project -O0 --offline --locked
```

Changing the optimization level or CPU setting invalidates the package build
cache. Repeating the same settings can reuse the executable; `--release` and
`-O3` use the same cache profile.

## Compile-time comparison

The runner measures the existing compiler without rebuilding it or deleting
build artifacts. It uses Python 3's high-resolution wall clock; GNU time is
not required. By default it compares hello and a generated 128-function
workload through both backends, performs a warm-up, and reports the median of
five measured trials:

```sh
make compiler
sh benchmarks/compile/run.sh
sh benchmarks/compile/run.sh --functions 512 --runs 7 --warmups 1
sh benchmarks/compile/run.sh --source tests/core/native_heavy_arithmetic.zn --profile release
```

On Linux x86-64 use `--backend all` to compare LLVM, standalone native
and the three linked backends. The runner rotates their order and checks
the same program behavior across all five. Select a single linked backend
with `--backend native-cc`, `--backend native-ld` or `--backend native-dynamic`.
The default `both` still compares LLVM and standalone native.

```sh
make compiler native-runtime native-shared-runtime
sh benchmarks/compile/run.sh --backend all --runs 5
sh benchmarks/compile/run.sh --backend native-dynamic --compiler build/zincc-dynamic \
    --source build/zincc.zn --timeout 120 --runs 3
```

Before the last command, run `make native-shared-runtime` and then `make native-selfhost-dynamic`. It measures
compilation of the assembled compiler source. Running the resulting compiler
without arguments only tests startup. Use the bootstrap for stage equality.

Each run gets a new directory under `build/bench/`. `results.json` records
compiler/runtime/source SHA-256 hashes, Git revision and dirty state, profile,
Clang version, individual trials, and medians. `samples.csv` contains the raw
measured timings; compiler/linker/program stdout and stderr are kept alongside
the generated binaries. `--build-dir` selects another output parent.

The LLVM compile measurement includes Zinc's IR emission and Clang's
optimization/linking time, reported separately as `emit` and `link`. The
direct native measurement includes ELF emission. The linked native modes
perform linking within the compiler invocation, so their `emit` time includes
linking and their separate `link` time is zero. Binary size excludes shared
libraries. The report records the hash of each selected backend's runtime.
The runner executes each resulting program and checks exit status, stdout,
and stderr against the other backend and repeated trials. Nonzero ordinary
exit values are valid; compiler failures, crashes, timeouts, and output
differences fail the run. Use deterministic source fixtures supported by both
backends. Program timing includes process startup and is not a substitute for
a sustained runtime workload.

`--profile baseline` uses LLVM `-O2`, `release` uses `-O3`, and `native` uses
`-O3 -march=native`. Here the backend label `native` means Zinc's direct
x86-64 ELF backend (`ZINC_BACKEND=native` on `zincc`); the source/package
`--native` flag means LLVM host-CPU tuning. The direct backend currently has
no equivalent optimization-profile switches, so runner profiles apply only
to LLVM. `--backend llvm` or `--backend native` measures one backend when a
fixture cannot run on both; its report records that cross-backend validation
was disabled. Each compiler, linker, and program invocation has a timeout,
adjustable with `--timeout`. A timed-out invocation's process group is stopped,
including its children, and partial output is retained for diagnosis.

These measurements compare Zinc's compilation paths. They do not include a
C baseline or establish a universal runtime speedup over another language.

## Next compiler-side performance work

Backend flags are only the first layer. Future gains should come from better IR and stronger semantic information, for example:

- fewer unnecessary temporaries before LLVM optimization,
- explicit aliasing guarantees where Zinc semantics can prove them,
- defined integer overflow semantics that allow safe optimization,
- better array and loop canonicalization for vectorization,
- runtime function attributes and cross-module optimization where toolchain support is reliable,
- profile-guided or target-specific optimization as optional modes.

The goal is C-class native performance without weakening benchmark fairness or silently changing program semantics.
