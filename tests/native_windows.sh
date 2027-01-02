#!/bin/sh
# Cross-compile from outside the repository and exercise the PE runtime.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
zinc=${ZINC:-"$root/bin/zinc"}
work=$(mktemp -d "${TMPDIR:-/tmp}/zinc-windows.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM
cd "$work"
export CLANG=/bin/false ZINC_CC=/bin/false ZINC_LD=/bin/false WINEDEBUG=${WINEDEBUG:--all}

"$zinc" "$root/examples/calculator.zn" --backend native-windows --depfile minimal.d -o 'calc app.exe'
if grep -F 'runtime/windows.zn' minimal.d; then exit 1; fi
objdump -p 'calc app.exe' >headers
grep -F 'PE32+' headers >/dev/null
grep -F 'DLL Name: msvcrt.dll' headers >/dev/null
if grep -F '_wspawnvp' headers; then exit 1; fi
grep -F '__wgetmainargs' headers >/dev/null
grep -F 'WideCharToMultiByte' headers >/dev/null
"$zinc" "$root/tests/windows/native_argv.zn" --backend native-windows -o 'Програм 🌱.exe'
wine 'Програм 🌱.exe' 'Зэс 🌱'
wine 'calc app.exe' -7 mul 6 >output
test "$(tr -d '\r' <output)" = '-7 mul 6 = -42'

"$zinc" "$root/tests/windows/native_surfaces.zn" --backend native-windows --depfile runtime.d -o 'runtime check.exe'
grep -F 'runtime/windows.zn' runtime.d >/dev/null
objdump -p "runtime check.exe" >headers
grep -Fi "DLL Name: kernel32.dll" headers >/dev/null
grep -F "MoveFileExW" headers >/dev/null
wine 'runtime check.exe' 'directory with spaces'

for name in native_paths native_dll native_unicode; do
    "$zinc" "$root/tests/windows/$name.zn" --backend native-windows -o "$name.exe"
    wine "$name.exe"
done
objdump -p native_dll.exe >headers
test "$(grep -c GetCurrentProcessId headers)" -eq 1

cat >bad.zn <<'EOF'
link 'example.dll'
extern fn foreign [long value] long
fn main [] int [ = foreign 5 ]
EOF
if "$zinc" bad.zn --backend native-windows -o bad.exe >error.log 2>&1; then exit 1; fi
grep -F 'Windows DLL calls do not support 64-bit integer types' error.log >/dev/null
test ! -e bad.exe

# Optional C fixture for the stack arguments of an independently built DLL.
if command -v x86_64-w64-mingw32-gcc >/dev/null; then
    x86_64-w64-mingw32-gcc -shared "$root/tests/windows/dll_arguments.c" -o zinc-test.dll
    "$zinc" "$root/tests/windows/dll_arguments.zn" --backend native-windows -o caller.exe
    wine caller.exe
fi

mkdir -p build/native-backend/native-fs-empty-dir
for example in control_flow register_chain payload_inference enum_generic match_alternatives recursion large_module pointer_memory values global_pointer \
               string_dynamic_slice string_scan bytes_conversion fs_write_bytes; do
    "$zinc" "$root/tests/core/native_$example.zn" --backend native-windows -o "$example.exe"
    status=0
    wine "$example.exe" || status=$?
    if [ "$status" -ne 42 ]; then
        echo "$example returned $status, expected 42" >&2
        exit 1
    fi
done
objdump -d register_chain.exe >registers
grep -E 'mov.*%eax,%r10d' registers >/dev/null
grep -E 'mov.*%eax,%r11d' registers >/dev/null
echo 'Windows PE headers, imports, dependencies and runtime checks passed.'
