<# Build a Windows compiler from a separately trusted Windows seed. #>
param(
    [string]$Seed = (Join-Path (Split-Path -Parent $PSScriptRoot) 'bootstrap/seed/zinc-windows-x86_64.exe'),
    [string]$Clang = 'clang',
    [switch]$Native,
    [switch]$Rebuild
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (!$Native -and $Clang -eq 'clang') {
    $clangBin = & (Join-Path $PSScriptRoot 'windows-clang.ps1')
    if ($clangBin) { $Clang = Join-Path $clangBin 'clang.exe' }
}
if (!$Native -and !(Get-Command $Clang -CommandType Application -ErrorAction SilentlyContinue)) {
    throw 'Install MSYS2 CLANG64 Clang and LLD, or supply -Clang with the full path to clang.exe.'
}
$seedPath = (Resolve-Path -LiteralPath $Seed).Path
$build = Join-Path $root 'build'
$lock = Join-Path $build '.bootstrap-lock'
$stage = Join-Path $build ('windows-bootstrap-' + [guid]::NewGuid().ToString('N'))
$compiler = Join-Path $build 'zincc.exe'
$driver = Join-Path $build 'zinc-driver.exe'
if ($Native) {
    $compiler = Join-Path $build 'zincc-native.exe'
    $driver = Join-Path $build 'zinc-driver-native.exe'
}
$linker = Join-Path $PSScriptRoot 'link-windows.ps1'
New-Item -ItemType Directory -Path $build -Force | Out-Null
if (!$Rebuild -and ((Test-Path -LiteralPath $compiler) -or (Test-Path -LiteralPath $driver))) {
    throw 'Windows compiler or driver already exists. Use -Rebuild to replace it after verification.'
}
try { New-Item -ItemType Directory -Path $lock -ErrorAction Stop | Out-Null }
catch { throw 'Cannot acquire build/.bootstrap-lock. Check for an active or interrupted bootstrap.' }
try {
    New-Item -ItemType Directory -Path $stage | Out-Null
    $parts = foreach ($line in [System.IO.File]::ReadAllLines((Join-Path $root 'compiler/sources.list'))) {
        $item = $line.Trim()
        if ($item -and !$item.StartsWith('#')) { [System.IO.File]::ReadAllText((Join-Path $root $item)) }
    }
    $source = Join-Path $stage 'zincc.zn'
    [System.IO.File]::WriteAllText($source, (($parts -join "`n") + "`n"), [System.Text.UTF8Encoding]::new($false))
    function Invoke-ZincStep([string]$program, [string]$inputFile, [string]$outputFile) {
        if ($Native) { & $program --native-windows $inputFile $outputFile }
        else { & $program $inputFile $outputFile }
        if ($LASTEXITCODE -ne 0) { throw "Compiler step failed with exit code $LASTEXITCODE" }
    }
    function Link-ZincStep([string]$ir, [string]$exe) {
        & $linker -InputIR $ir -Output $exe -Clang $Clang
        if ($LASTEXITCODE -ne 0) { throw "Link step failed with exit code $LASTEXITCODE" }
    }
    $oldRoot = $env:ZINC_ROOT
    Push-Location $root
    try {
        $env:ZINC_ROOT = $root
        $previous = $seedPath
        $extension = if ($Native) { 'exe' } else { 'll' }
        $stages = if ($Native) { 3 } else { 4 }
        for ($index = 1; $index -le $stages; $index++) {
            Write-Host "Building Windows compiler (stage $index of $stages)..."
            $output = Join-Path $stage "stage$index.$extension"
            Invoke-ZincStep $previous $source $output
            if ($index -ge 3) {
                $prior = Join-Path $stage ("stage" + ($index - 1) + ".$extension")
                $currentBytes = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($output))
                $previousBytes = [Convert]::ToBase64String([System.IO.File]::ReadAllBytes($prior))
                if (![StringComparer]::Ordinal.Equals($currentBytes, $previousBytes)) {
                    throw "Self-host verification failed at stage $index."
                }
            }
            if ($Native) { $previous = $output }
            elseif ($index -lt $stages) {
                $previous = Join-Path $stage "stage$index.exe"
                Link-ZincStep $output $previous
            }
        }
        $driverSource = Join-Path $root 'tools/zinc_driver.zn'
        $driverExe = Join-Path $stage 'driver.exe'
        if ($Native) {
            Invoke-ZincStep $previous $driverSource $driverExe
            & $driverExe --help | Out-Null
            if ($LASTEXITCODE -ne 0) { throw 'Native driver failed to start.' }
            $check = Join-Path $stage 'runtime check.exe'
            Invoke-ZincStep $previous (Join-Path $root 'tests/windows/native_surfaces.zn') $check
            & $check (Join-Path $stage 'directory with spaces')
            if ($LASTEXITCODE -ne 0) { throw "Native runtime check failed with code $LASTEXITCODE" }
        } else {
            $driverIR = Join-Path $stage 'driver.ll'
            Invoke-ZincStep $previous $driverSource $driverIR
            Link-ZincStep $driverIR $driverExe
        }
        # Keep the current pair usable until all stages and the driver succeed.
        function Publish-ZincTool([string]$candidate, [string]$destination) {
            if ($Rebuild -and [IO.File]::Exists($destination)) {
                [IO.File]::Replace($candidate, $destination, "$destination.previous")
            } else {
                [IO.File]::Move($candidate, $destination)
            }
        }
        $replacing = $Rebuild -and [IO.File]::Exists($compiler)
        Publish-ZincTool $previous $compiler
        try { Publish-ZincTool $driverExe $driver }
        catch {
            if ($replacing) { [IO.File]::Replace("$compiler.previous", $compiler, (Join-Path $stage 'discard.exe')) }
            else { Remove-Item -LiteralPath $compiler -Force }
            throw
        }
        if ($Native) { Write-Host 'Windows native compiler and driver built. Stage 2 and 3 executables match.' }
        else { Write-Host 'Windows compiler and driver built. Stage 2, 3, and 4 IR match.' }
    } finally {
        $env:ZINC_ROOT = $oldRoot
        Pop-Location
    }
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $lock -Force -ErrorAction SilentlyContinue
}
