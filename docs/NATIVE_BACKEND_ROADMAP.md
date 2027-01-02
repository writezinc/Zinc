Zinc Native Backend Roadmap
===========================

Current status
--------------

The experimental Linux x86-64 backend emits standalone ELF executables.
Use bin/zinc SOURCE.zn --backend native -o OUTPUT after make compiler.
Use --backend native-cc for C linking or native-dynamic for self-hosting
with a Zinc-built shared runtime and the Linux glibc loader.
LLVM remains the default and builds the initial compiler from the old seed.
See docs/ARCHITECTURE.md
for the supported language and runtime operations and docs/SCG.md for the
separate mixed-object ABI.

Windows x64
-----------

Use --backend native-windows for direct PE32+ console builds. The Linux
and Windows hosts share the same writer. See docs/NATIVE_WINDOWS.md for
the supported subset and build commands.

The Zinc runtime supports text and binary files, directory iteration,
lexical paths, environment lookup, child processes and exit status.

1. Add streaming file copies and support Windows extended-length paths.
2. Extend Unicode support to environment values and console streams.
   Add stack probing and unwind tables.
3. Add base relocations and ASLR, COFF objects and aggregate DLL calls.
4. Run native-selfhost-windows and the PowerShell native bootstrap in CI.

Implemented on Linux
--------------------

- Direct machine code, forward and backward relocation, page-separated RX
  code and RW data, non-executable stack and atomic executable publication.
- Per-function stack frames, register and stack arguments, recursion,
  argc/argv, scalar and aggregate returns, and phi copies on control-flow edges.
- Signed integer and bit operations, boolean and character storage, basic
  binary64 arithmetic and casts, and nested arrays and structs with globals.
- Checked allocation and reallocation, strings, bytes, integer formatting,
  interpolation, line input and output, and environment lookup.
- Regular-file reads and writes, copy, existence checks, removal, rename
  and basic working-directory operations.
- Native-cc links through GCC with System V scalar C calls, directory
  enumeration, path and process helpers, float formatting and remainder,
  and optional networking. The compiler and CLI build on this path.
- Direct ELF64 object generation for native-cc and native-object.
- Direct GNU ld linking with a precompiled Zinc runtime. Repeat native
  builds and self-hosting run without invoking GCC or Clang.
- Built-in ELF dynamic linker for executables and the shared runtime.
- All 39 core exports in Zinc. Linux syscalls for files, directories,
  line input, child waits and exit after a failed exec.
- Direct register argument passing, compact stack and integer instruction
  encodings, inline checked byte operations and indexed module scans.
- Independent three-stage native bootstrap with binary equality checks
  for the compiler and the shared runtime.

Next work
---------

1. Reduce the eight remaining core libc imports while preserving C heap
   compatibility, PATH search, string performance and float rounding.
2. Extend decimal conversion beyond the current 15-digit limit and check
   floating-point rounding and exception boundaries against LLVM.
3. Reduce per-allocation overhead in standalone mode and share more of the
   runtime tests between both modes.
4. Add position-independent executables and a tested export ABI for callbacks.
5. Establish a reviewed native seed and reproducibility checks across clean
   machines before considering a change to the default bootstrap.

Verification
------------

make compiler
make native-selfhost native-cc-check
make native-shared-runtime
make native-selfhost-dynamic
ZINC_NATIVE_HOST=dynamic sh tests/native_dynamic.sh
make native-runtime
make native-selfhost-ld
ZINC_NATIVE_HOST=1 sh tests/native_ld.sh
NATIVE_BACKEND=native-cc make native-llvm-differential-check
make native-backend-elf-check native-llvm-differential-check
make backend-boundary-check ir-middle-end-check scg-preflight-check
make test
git diff --check
