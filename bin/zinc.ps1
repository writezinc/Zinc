<# Native Windows launcher for Zinc packages and source files. #>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$driver = Join-Path $root 'build/zinc-driver.exe'
if ($env:ZINC_NATIVE_HOST -eq '1') {
    $driver = Join-Path $root 'build/zinc-driver-native.exe'
    if (!(Test-Path -LiteralPath $driver -PathType Leaf)) {
        throw 'Native Windows driver missing. Build with tools/bootstrap-windows.ps1 -Native and a PE-capable seed.'
    }
}
if (!(Test-Path -LiteralPath $driver -PathType Leaf)) {
    throw 'Windows driver is missing. Bootstrap with tools/bootstrap-windows.ps1 and a trusted Windows seed.'
}
$forward = @($args)
$format = $forward.Count -gt 0 -and $forward[0] -eq 'fmt'
if (!$format -and $forward.Count -gt 0 -and $forward[0] -notin @('help','-h','--help','version','--version','check','install','build','run','init','add','remove','tree','clean')) {
    # The compiler resolves relative imports by splitting the entry path on '/'.
    $forward[0] = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($forward[0]).Replace('\','/')
    $hasOutput = $false
    $isWasi = $false
    for ($i = 1; $i -lt $forward.Count; $i++) {
        if ($forward[$i] -eq '--wasi') { $isWasi = $true }
        if ($forward[$i] -in @('-o','--emit-llvm','--emit-wasm-object','--depfile') -and $i + 1 -lt $forward.Count) {
            if ($forward[$i] -ne '--depfile') { $hasOutput = $true }
            $i++
            $forward[$i] = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($forward[$i])
        } elseif ($forward[$i] -in @('--link-arg','--backend','--scg-batch-size','--borrow') -and $i + 1 -lt $forward.Count) {
            $i++
        }
    }
    if (!$hasOutput) {
        $extension = if ($isWasi) { '.wasm' } else { '.exe' }
        $defaultName = [System.IO.Path]::GetFileNameWithoutExtension($forward[0]) + $extension
        $forward += @('-o', (Join-Path (Get-Location).ProviderPath $defaultName))
    }
}
$oldRoot = $env:ZINC_ROOT
$oldInvokeCwd = $env:ZINC_INVOKE_CWD
$oldPath = $env:PATH
try {
    if (!$env:CLANG) {
        $clangBin = & (Join-Path $root 'tools/windows-clang.ps1')
        if ($clangBin) { $env:PATH = "$clangBin;$oldPath" }
    }
    $env:ZINC_ROOT = $root
    $env:ZINC_INVOKE_CWD = (Get-Location).ProviderPath
    Push-Location -LiteralPath $root
    try {
        if ($format) {
            # Reuse package caching without mixing build messages into --stdout.
            $formatter = Join-Path $root 'build/zinc-fmt.exe'
            $log = & $driver build (Join-Path $root 'packages/zinc-fmt') --locked --offline -o $formatter
            $status = $LASTEXITCODE
            if ($status) { foreach ($line in $log) { [Console]::Error.WriteLine($line) } }
        } else {
            & $driver @forward
            $status = $LASTEXITCODE
        }
    }
    finally { Pop-Location }
    if ($format -and !$status) {
        $files = @($forward | Select-Object -Skip 1)
        & $formatter @files
        $status = $LASTEXITCODE
    }
} finally {
    $env:PATH = $oldPath
    $env:ZINC_ROOT = $oldRoot
    $env:ZINC_INVOKE_CWD = $oldInvokeCwd
}
exit $status
