$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('zinc-windows-check-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    $directory = Join-Path $scratch 'directory with spaces'
    foreach ($backend in @('llvm', 'native-windows')) {
        $output = Join-Path $scratch "native check $backend.exe"
        $options = @()
        if ($backend -eq 'native-windows') { $options = @('--backend', $backend) }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'bin/zinc.ps1') (Join-Path $PSScriptRoot 'native_surfaces.zn') @options -o $output
        if ($LASTEXITCODE -ne 0) { throw "$backend compilation failed with code $LASTEXITCODE" }
        & $output $directory
        if ($LASTEXITCODE -ne 0) { throw "$backend runtime check failed with code $LASTEXITCODE" }
    }
    foreach ($name in @('native_paths','native_unicode','native_dll')) {
        $exe = Join-Path $scratch "$name.exe"
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'bin/zinc.ps1') (Join-Path $PSScriptRoot "$name.zn") --backend native-windows -o $exe
        if ($LASTEXITCODE -ne 0) { throw "Compiling $name failed." }
        Push-Location -LiteralPath $scratch
        try {
            & $exe
            if ($LASTEXITCODE -ne 0) { throw "$name failed with code $LASTEXITCODE" }
        } finally { Pop-Location }
    }
    # Build the argument from code points for Windows PowerShell 5.1.
    $unicode = ([string][char]0x417) + [char]0x44D + [char]0x441 + ' ' + [char]::ConvertFromUtf32(0x1F331)
    $exe = Join-Path $scratch 'argv.exe'
    if ($env:ZINC_NATIVE_HOST -eq '1') { $exe = Join-Path $scratch "$unicode.exe" }
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'bin/zinc.ps1') (Join-Path $PSScriptRoot 'native_argv.zn') --backend native-windows -o $exe
    if ($LASTEXITCODE -ne 0) { throw 'Compiling native_argv failed.' }
    & $exe $unicode
    if ($LASTEXITCODE -ne 0) { throw "Unicode argv check failed with code $LASTEXITCODE" }
    # Resolve imports from the input file even when invoked outside the checkout.
    New-Item -ItemType Directory -Path $directory | Out-Null
    [IO.File]::WriteAllText((Join-Path $scratch 'helper.zn'), 'pub fn answer [] int [ = 42 ]')
    [IO.File]::WriteAllText((Join-Path $directory 'main.zn'), @'
use '../helper.zn' as helper
fn main [] int [ if [helper.answer [] ne 42] [ = 1 ] = 0 ]
'@)
    Push-Location -LiteralPath $scratch
    try {
        & (Join-Path $root 'bin/zinc.cmd') 'directory with spaces\main.zn'
        if ($LASTEXITCODE -ne 0) { throw 'Compiling a relative import from a path with spaces failed.' }
        & (Join-Path $scratch 'main.exe')
        if ($LASTEXITCODE -ne 0) { throw 'The imported function returned the wrong value.' }
    } finally { Pop-Location }
    Write-Output 'Windows launcher and relative import checks passed'
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
