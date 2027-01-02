$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$launcher = Join-Path $root 'bin/zinc.ps1'
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('zinc linker check ' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    [IO.File]::WriteAllText((Join-Path $scratch 'value.c'), 'int zinc_custom_value(void) { return 42; }')
    [IO.File]::WriteAllText((Join-Path $scratch 'main.zn'), "extern fn zinc_custom_value [] int`nfn main [] int [ if [zinc_custom_value [] ne 42] [ = 1 ] = 0 ]`n")
    [IO.File]::WriteAllText((Join-Path $scratch 'zinc.toml'), "[package]`nname = `"linkcheck`"`nversion = `"0.1.0`"`nentry = `"main.zn`"`n")
    & clang -c (Join-Path $scratch 'value.c') -o (Join-Path $scratch 'value object.o')
    if ($LASTEXITCODE -ne 0) { throw 'Could not build test object.' }
    Push-Location $scratch
    try {
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher main.zn --link-arg 'value object.o' --link-arg '-Wl,--subsystem,console' -o test.exe
        if ($LASTEXITCODE -ne 0) { throw 'Single-file build with linker arguments failed.' }
        & .\test.exe
        if ($LASTEXITCODE -ne 0) { throw 'Single-file executable returned the wrong result.' }
        foreach ($iteration in 1..2) {
            $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build --link-arg 'value object.o' --link-arg '-Wl,--subsystem,console'
            if ($LASTEXITCODE -ne 0 -or ($output -match 'build cache hit')) { throw 'Package linker arguments failed or reused an unsafe cache.' }
        }
        & .\build\linkcheck.exe
        if ($LASTEXITCODE -ne 0) { throw 'Package executable returned the wrong result.' }
        if (Test-Path -LiteralPath '.\build\linkcheck.exe.zn-cache') { throw 'A reusable cache was written for arbitrary linker arguments.' }
        [IO.File]::WriteAllText((Join-Path $scratch 'main.zn'), "fn main [] int [ = 0 ]`n")
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build | Out-Null
        if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath '.\build\linkcheck.exe.zn-cache')) { throw 'Ordinary build did not create cache metadata.' }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build --link-arg '-Wl,--subsystem,console' | Out-Null
        if ($LASTEXITCODE -ne 0 -or (Test-Path -LiteralPath '.\build\linkcheck.exe.zn-cache')) { throw 'Linker arguments did not invalidate the previous cache.' }
        $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build
        if ($LASTEXITCODE -ne 0 -or ($output -match 'build cache hit')) { throw 'Unflagged build reused an executable built with linker arguments.' }
        & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher main.zn --link-arg '-Wl,--subsystem,console' --emit-llvm unused.ll | Out-Null
        if ($LASTEXITCODE -eq 0) { throw 'Linker arguments were silently ignored with --emit-llvm.' }
        Write-Output 'Windows linker argument checks passed'
    } finally { Pop-Location }
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
