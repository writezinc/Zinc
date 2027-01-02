$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('zinc-network-check-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    $source = Join-Path $scratch 'network.zn'
    $exe = Join-Path $scratch 'network.exe'
    $program = @'
use io
link 'm'
extern fn cos [float value] float
fn main [] int [
    if [cos 0.0 ne 1.0] [ = 1 ]
    str caps = net.call 'capabilities', '', '', '', ''
    if [not caps] [ = 2 ]
    io.print caps
    = 0
]
'@
    [System.IO.File]::WriteAllText($source, $program)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'bin/zinc.ps1') $source -o $exe
    if ($LASTEXITCODE -ne 0) { throw 'Network and custom-library compilation failed.' }
    & $exe
    if ($LASTEXITCODE -ne 0) { throw 'Network and custom-library executable failed.' }
    $dll = Join-Path $scratch 'network.dll'
    & clang -shared -O2 (Join-Path $root 'runtime/zinc_net.c') -o $dll -lcurl -lcrypto -lwinpthread -lws2_32 -lbcrypt
    if ($LASTEXITCODE -ne 0) { throw 'Network transport test library failed to link.' }
    & python (Join-Path $root 'tests/net_transport.py') $dll $scratch
    if ($LASTEXITCODE -ne 0) { throw 'Network transport tests failed.' }
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
