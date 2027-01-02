# Return the CLANG64 bin directory, without editing the user's environment.
param([string]$MsysRoot)
if ($MsysRoot) {
    return (Join-Path ([IO.Path]::GetFullPath($MsysRoot)) 'clang64\bin')
}
$clang = Get-Command clang.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($clang -and $clang.Source -match '\\clang64\\bin\\clang\.exe$') {
    return (Split-Path -Parent $clang.Source)
}
foreach ($dir in @("$env:LOCALAPPDATA\ZincToolchain\msys64", "$env:SystemDrive\msys64")) {
    if (Test-Path -LiteralPath "$dir\clang64\bin\clang.exe" -PathType Leaf) {
        return "$dir\clang64\bin"
    }
}
# A fresh MSYS2 installation may still need the compiler packages.
foreach ($dir in @("$env:LOCALAPPDATA\ZincToolchain\msys64", "$env:SystemDrive\msys64")) {
    if (Test-Path -LiteralPath "$dir\usr\bin\bash.exe" -PathType Leaf) {
        return "$dir\clang64\bin"
    }
}
