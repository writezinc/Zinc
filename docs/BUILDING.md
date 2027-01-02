# Building Zinc

## Requirements

Building requires GNU Make 4.3 or newer, Clang/LLVM 15 or newer, and a trusted compiler seed at `bootstrap/seed/zinc-linux-x86_64`. Set `ZINC_SEED` to use a different seed. `make test` and `zinc run` also need Bubblewrap (`bwrap`), which `zinc run` uses as a sandbox. Ubuntu 23.10 and later block the sandbox by default. If you see `bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted`, allow it until the next restart with:

```sh
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
```

This lifts an Ubuntu security restriction for all programs on the machine.

```sh
make compiler
./bin/zinc examples/hello.zn -o hello
./hello
```

Where Clang can optimize at link time, `make` builds the compiler and driver
that way. `ZINC_HOST_FLAGS` overrides the extra flag, and `ZINC_HOST_FLAGS=`
turns it off.

### Direct Windows x64 backend

Build a Windows console executable with a current Zinc compiler on Linux
or Windows. The experimental PE writer uses the Windows system CRT.

```sh
bin/zinc examples/calculator.zn --backend native-windows -o build/calc.exe
```

Use `make native-selfhost-windows` on Linux with Wine to build and
compare successive Windows native compiler generations. On Windows,
`tools/bootstrap-windows.ps1 -Native -Seed .\build\zincc.exe` needs a
current PE-capable seed. See [Windows setup, examples and limitations](NATIVE_WINDOWS.md).

### Quick builds

`--quick` is for the edit and run loop: it builds large programs about three
times faster than the default, and the programs run slower. See
[Quick builds](PERFORMANCE.md#quick-builds) for what it does and what it costs.

```sh
bin/zinc examples/calculator.zn --quick -o build/calculator
```

It uses the `opt` and `llc` that come with Clang (the `llvm` package on Debian
and Ubuntu). Without them it builds with `clang -O0`, and programs run slower
still.

On Linux x86-64, `--backend auto` also builds with the native backend and falls
back to LLVM when needed. Add `--release` for an optimized LLVM build.
`--backend scg` splits one program between both. See [SCG](SCG.md).

```sh
bin/zinc examples/calculator.zn --backend auto -o build/calculator
```

### Direct Linux x86-64 backend

After bootstrapping, try the experimental standalone backend with the calculator.

```sh
./bin/zinc examples/calculator.zn --backend native -o build/calculator
./build/calculator -6 mul 7
# -6 mul 7 = -42
```

`--backend native` emits a Linux x86-64 ELF directly without invoking Clang.
It also works with `zinc build` and `zinc run`. Unsupported features produce a
compiler error. LLVM remains the default, and `--native` still tunes LLVM for
the host CPU. See [native support and limits](ARCHITECTURE.md#native-x86-64-backend).

Use `--backend native-object -o program.o` to emit a Linux x86-64 ELF object
for manual linking. This step requires no external assembler or compiler.
See [object linking examples](ARCHITECTURE.md#native-c-linking-and-self-hosting).

### Native self-hosting with GCC

On Linux x86-64, a Zinc compiler that supports `native-cc` can rebuild Zinc
without invoking LLVM or Clang. The first setup from the checked-in seed still
uses `make compiler`. With a compatible compiler already built, run

```sh
make native-selfhost
ZINC_NATIVE_HOST=1 bin/zinc examples/calculator.zn --backend native-cc -o build/calc
build/calc 6 mul 7
```

The target checks that stages 2 and 3 are byte-identical and builds a separate
driver and compiler. To repeat the bootstrap with the native compiler itself,
run `make native-selfhost ZINC_NATIVE_SEED=build/zincc-native`. See the
[linked runtime and bootstrap notes](ARCHITECTURE.md#native-c-linking-and-self-hosting)
for the toolchain, C ABI and limitations.

### Native runtime in Zinc

[The Zinc runtime core](../runtime/core.zn) implements all 39 core functions
for the linked Linux x86-64 backends. Zinc emits both the object file and
the shared library directly. File I/O, directory enumeration, line input
and child waits use Linux system calls. Eight libc imports remain for
allocation, string length, environment lookup, process launch and float
formatting. See the [runtime build and ABI](ARCHITECTURE.md#native-runtime-written-in-zinc).

### Repeat native builds without GCC or Clang

Linux x86-64 users with glibc can prepare the Zinc runtime once and link
Zinc-generated objects directly with GNU ld. Start with an up-to-date
compiler that understands `native-ld`.

```sh
make native-runtime
make native-selfhost-ld
ZINC_NATIVE_HOST=1 bin/zinc examples/calculator.zn --backend native-ld -o build/calc
build/calc 6 mul 7
```

Run `make native-network-runtime` for programs that call `net.call`.
Repeat preparation after runtime changes. Neither self-host target replaces
the checked-in bootstrap seed. See the [linker requirements](ARCHITECTURE.md#direct-linking-with-gnu-ld).

### Built-in dynamic linker

On Linux x86-64 with glibc, Zinc can build its own compiler and driver
without calling a C compiler, assembler or external linker during the
bootstrap. Start with an up-to-date `build/zincc`. The initial build from
the checked-in seed still needs LLVM. Once available, the native compiler
can rebuild the shared runtime directly from Zinc.

```sh
make native-shared-runtime
make native-selfhost-dynamic
ZINC_NATIVE_HOST=dynamic bin/zinc examples/calculator.zn --backend native-dynamic -o build/calc
build/calc 6 mul 7
```

The bootstrap compares stages 2 and 3, then checks that stage 3 reproduces
the shared runtime byte for byte. These executables load
`build/libzinc-native.so` by absolute path. Rebuild
after moving the checkout. See [dynamic linking limits](ARCHITECTURE.md#built-in-dynamic-linker).

### Windows

The native x86-64 build uses MSYS2 CLANG64 Clang, LLD, headers and CRT.
The launcher looks for CLANG64 on PATH, in `%LOCALAPPDATA%\ZincToolchain\msys64`
and in `C:\msys64`. It leaves the system PATH unchanged.
From a fresh checkout, run these commands in PowerShell or Command Prompt.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\bootstrap-windows.ps1
.\bin\zinc.cmd examples\calculator.zn -o build\calculator.exe
.\build\calculator.exe 3 add 4
```

After pulling compiler or driver changes, pass -Rebuild to the bootstrap command.
It verifies that stages 2 through 4 produce identical IR before replacing either
tool and keeps the last binaries with a .previous suffix. Use -Seed to supply a
different trusted Windows seed. The bootstrap refuses to overwrite an existing
compiler or driver by default.

The Windows linker maps GL and GLU to opengl32 and glu32. It loads the extra
OpenGL entry points used by the compatibility renderer from the current WGL
context. The optional zinc_udp runtime provides nonblocking IPv4 datagrams.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\windows\native-check.ps1
```

The Windows seed's transition and verification are documented in
[`bootstrap/seed/WINDOWS-TRANSITION.md`](../bootstrap/seed/WINDOWS-TRANSITION.md).
The launcher supports single-file compilation and package initialization,
checking, installation, dependency management, tree inspection, building and
cleaning. `zinc run` is unavailable on Windows until a sandbox with comparable
isolation is implemented. The SCG backend and formatter are also unavailable.

Source `link` declarations are passed to Clang on Windows. Programs using the
network runtime also require MSYS2 CLANG64 libcurl and OpenSSL development
packages and their runtime DLLs. The same CLANG64 `bin` directory must be on
PATH when running those programs. To verify package, native runtime, network,
and custom-library support, run the scripts under `tests/windows/`; the network
test also requires CLANG64 Python and the OpenSSL executable.

Use `--link-arg ARG` once for each extra argument to Clang, for example:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File bin/zinc.ps1 app.zn --link-arg '-Wl,--subsystem,console' -o app.exe
```

Each argument is passed as one token without shell parsing. On Windows,
relative linker input paths are resolved from the caller's directory. Arguments
cannot be empty or contain line breaks, and are not supported with `--wasi`,
`--emit-llvm`, `--emit-wasm-object`, or the SCG backend.

To prepare a Windows transition compiler, run the following on Linux in this
checkout, then transfer the IR to Windows:

```sh
sh tools/emit-windows-bootstrap-ir.sh windows-transition.ll
```

The script checks the seed hash against the documented transition and prints
hashes for the seed, assembled source, and IR. On Windows, link that IR with
`tools/link-windows.ps1`, then pass the resulting executable to
`tools/bootstrap-windows.ps1 -Seed`. Treat it as a transition candidate until
the Windows self-host checks and a separate review of provenance have passed.
