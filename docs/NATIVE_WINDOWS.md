# Direct Windows x64 backend

The experimental `native-windows` target produces a PE32+ console executable
from a Zinc source file or package. The compiler writes the Windows headers,
code, data and imports itself. A current compiler and driver are required.
The executable imports `msvcrt.dll`. File operations use wide Windows APIs
from the CRT and `kernel32.dll`. Additional DLLs can be imported by name.

## Cross-compile from Linux

```sh
make compiler
bin/zinc examples/calculator.zn --backend native-windows -o build/calc.exe
llvm-readobj --file-headers --coff-imports build/calc.exe
wine build/calc.exe -6 mul 7
bin/zinc tests/windows/native_surfaces.zn --backend native-windows -o "build/runtime check.exe"
wine "build/runtime check.exe" "build/test directory"
```

Run `make native-windows-check` on Linux with Wine and GNU objdump for
PE import, dependency, command-line and runtime regression checks.

Wine is optional. You can copy the executable to Windows and run it there.
For a package, use `bin/zinc build PROJECT --backend native-windows`.
An explicit `-o` path is used as supplied. Default outputs end in `.exe`.

## Build on Windows

Use the existing Windows bootstrap with the trusted Windows seed and
MSYS2 CLANG64. Run these commands in PowerShell from the checkout root.
Use `-Rebuild` on the bootstrap command when updating an existing installation.

```powershell
.\tools\bootstrap-windows.ps1
.\bin\zinc.ps1 examples\calculator.zn --backend native-windows -o build\calc.exe
.\build\calc.exe -6 mul 7
```

Run `tests/windows/native-check.ps1` to check the default and direct PE
backends with the same file, path and process operations. The test launches
a second copy of itself to verify argument quoting and child exit codes.

The calculator prints `-6 mul 7 = -42`. The default bootstrap requires LLVM.
Once the compiler is installed, emitting PE files needs no external linker.
Use the default LLVM backend for the broader Windows runtime and C linkage.

## Self-host the native compiler

On Linux with Wine, run `make native-selfhost-windows` from the checkout
after building a PE-capable compiler. To choose another Linux compiler,
set `ZINC_NATIVE_SEED` to its path. The Linux seed emits stage 1. Under
Wine, stage 1 builds stage 2 and stage 2 builds stage 3. The script compares
the last two executables byte for byte, builds the Windows driver and runs
the file and process checks through that driver. The output pair is
`build/zincc-native.exe` and `build/zinc-driver-native.exe`.

On Windows, start with a trusted compiler that already understands
`--native-windows`. This can be a current compiler from the default
bootstrap. An older Windows seed may need the default bootstrap first.
The native bootstrap builds PE executables directly without invoking
Clang or a separate linker. It leaves the default compiler and driver in place.

```powershell
.\tools\bootstrap-windows.ps1 -Native -Seed .\build\zincc.exe
$env:ZINC_NATIVE_HOST = '1'
.\bin\zinc.ps1 examples\calculator.zn --backend native-windows -o build\native-calc.exe
.\build\native-calc.exe 6 mul 7
Remove-Item Env:ZINC_NATIVE_HOST
```

Use `-Rebuild` to replace an existing native pair. The host selection
and output backend are independent. Keep `--backend native-windows` for
direct PE output. Rebuilding an existing executable uses Windows file replacement.
Close the running executable first if Windows has locked the file.

## Import a DLL

A `link` declaration selects the DLL for subsequent `extern fn` declarations
in that file. A second `link` switches libraries. Use a bare filename ending
in `.dll` and spell the exported name exactly. For example, compile
[the two-library test](../tests/windows/native_dll.zn) or try this program.

```zn
link 'kernel32.dll'
extern fn GetCurrentProcessId [] int

fn main [] int [
    int pid = GetCurrentProcessId []
    io.print pid
    = 0
]
```

The PE writer groups calls by library and shares one import address table
slot per symbol in that library. Only referenced symbols are imported.
The Windows loader must be able to find the matching x64 DLL at launch.
Place a custom DLL next to the executable. No import library is required.
Use fixed signatures with up to eight arguments. Zinc `float` corresponds
to C `double` (binary64). In the first four argument positions, a float
uses the XMM register for its position, even when mixed with integers
and pointers. Arguments five through eight use the stack. A floating-point
result comes back in XMM0. See [the mixed DLL fixture](../tests/windows/dll_arguments.zn).
C single-precision floats, 64-bit integers, aggregates and variadic signatures are
unsupported. The caller must match the actual DLL signature and ownership
rules. The compiler does not inspect or validate the DLL's exports.

## Supported operations and limits

- Entry points accept no arguments or `int argc, ptr str argv`. Startup
  uses `__wgetmainargs` and converts each UTF-16 argument to UTF-8 with
  `WideCharToMultiByte`. The argv array ends in a null pointer. Conversion
  or allocation failure terminates the process before main.
- Zinc functions use the existing x86-64 integer, floating point, aggregate,
  array, pointer, recursion and control flow lowering. Calls to the CRT
  reserve 32 bytes of shadow space and use Windows argument registers.
- Strings, integer formatting, byte buffers, heap allocation, reallocation,
  line input and printing are available. Line input reads up to 4095 bytes
  with CRT text mode newline conversion.
- The compiler includes [runtime/windows.zn](../runtime/windows.zn) when
  a program needs its helpers. The launcher sets `ZINC_ROOT` to the checkout.
  Set that variable manually when using the low-level compiler outside the
  checkout. The runtime source is only needed at compile time.
- Text and binary file reads and writes, file copying, existence checks,
  directory creation, listing, removal, rename, `fs.cwd` and `fs.chdir`
  are available. Reads and copies buffer the file in memory and reject sizes
  above 2,147,483,647 bytes. `fs.rename` uses
  `MOVEFILE_REPLACE_EXISTING` and returns zero on failure.
- Lexical path helpers include `join`, `normalize`, `basename`, `dirname`
  and `ext`. File and directory operations convert UTF-8 to UTF-16 and return
  UTF-8 from `fs.list` and `fs.cwd`. Invalid UTF-8 paths fail conversion.
  The native compiler creates temporary output files with wide CRT calls.
  Environment lookup still uses the narrow CRT.
  Normalization uses forward slashes and preserves the leading
  pair in a UNC path. Directory extraction keeps drive roots and UNC shares
  intact and distinguishes drive-relative `C:file` from `C:/file`.
- `process.env`, `process.exec`, `process.spawn` and `process.wait` use the CRT.
  Child processes launch through `_wspawnvp` with UTF-16 program names
  and arguments. Arguments are newline-separated and empty lines are skipped. Wait once
  per positive spawn token. A failed spawn or invalid token returns -1.
- Float formatting, networking and static library linking remain
  unsupported. Use `build` and launch the executable directly.
- Images use a fixed base of 0x400000, separate RX and RW sections, NX
  compatibility and an 8 MiB stack. ASLR, unwind metadata, stack probing,
  a UTF-8 manifest, GUI resources and COFF object output remain future work.
