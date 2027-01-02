<#
.SYNOPSIS
Links Zinc-generated LLVM IR into a native Windows executable.
.DESCRIPTION
Requires a Windows Clang toolchain with its linker and C runtime installed.
This is the linking stage of the Windows port; producing the LLVM IR still
requires a Zinc compiler capable of running on the host.
#>
param(
    [Parameter(Mandatory = $true)][string]$InputIR,
    [Parameter(Mandatory = $true)][string]$Output,
    [string]$Clang = 'clang',
    [ValidateSet('-O0', '-O1', '-O2', '-O3')][string]$Optimization = '-O2',
    [switch]$Native,
    [switch]$Network,
    [string]$LinkArgsFile = '',
    [string]$ExtraArgsFile = ''
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$inputPath = (Resolve-Path -LiteralPath $InputIR).Path
$outputPath = [System.IO.Path]::GetFullPath($Output)
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('zinc-link-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
try {
    # Use UTF-8 for argv, environment variables and narrow Win32/CRT file paths.
    # Build a COFF resource with the same toolchain as the native linker.
    $clangPath = (Get-Command $Clang -CommandType Application | Select-Object -First 1).Source
    $windres = Join-Path (Split-Path -Parent $clangPath) 'llvm-windres.exe'
    if (!(Test-Path -LiteralPath $windres -PathType Leaf)) {
        throw "Missing $windres. Install the MSYS2 CLANG64 llvm-tools package."
    }
    $rc = Join-Path $scratch 'zinc.rc'
    $resource = Join-Path $scratch 'zinc.res.o'
    [IO.File]::WriteAllText($rc, '1 24 "zinc_windows.manifest"' + "`n")
    & $windres -I (Join-Path $root 'runtime') -J rc -O coff -i $rc -o $resource
    if ($LASTEXITCODE) { throw 'Could not compile the Windows UTF-8 manifest.' }
    # The shared IR declares 64-bit file offsets. Windows long is 32-bit;
    # use the CRT's explicit 64-bit functions rather than ftell/fseek.
    foreach ($name in @('zinc_runtime.ll', 'zinc_fs.ll')) {
        $source = [System.IO.File]::ReadAllText((Join-Path $root "runtime/$name"))
        $source = $source.Replace('@fseek(', '@_fseeki64(').Replace('@ftell(', '@_ftelli64(')
        if ($name -eq 'zinc_fs.ll') {
            $source = $source.Replace('define i32 @fs.exists(', 'define i32 @zinc_fs_exists_legacy(')
            $source = $source.Replace('define i32 @fs.rename(', 'define i32 @zinc_fs_rename_legacy(')
        }
        [System.IO.File]::WriteAllText((Join-Path $scratch $name), $source)
    }
    $arguments = @(
        '-Wno-override-module', $Optimization, $inputPath, $resource,
        (Join-Path $scratch 'zinc_runtime.ll'),
        (Join-Path $root 'runtime/zinc_bytes.ll'),
        (Join-Path $scratch 'zinc_fs.ll'),
        (Join-Path $root 'runtime/zinc_fs_windows.c'),
        (Join-Path $root 'runtime/zinc_path.ll'),
        (Join-Path $root 'runtime/zinc_process_windows.c')
    )
    if ($Native) { $arguments += '-march=native' }
    if ($Network) {
        $arguments += @((Join-Path $root 'runtime/zinc_net.c'), '-lcurl', '-lcrypto', '-lwinpthread', '-lws2_32', '-lbcrypt')
    }
    if ($LinkArgsFile) {
        foreach ($linkArgument in [System.IO.File]::ReadAllLines((Resolve-Path -LiteralPath $LinkArgsFile).Path)) {
            if ($linkArgument -notmatch '^-l[A-Za-z0-9_+.-]+$') { throw 'Invalid library argument in linker input.' }
            switch -CaseSensitive ($linkArgument) {
                '-lGL' { $arguments += @((Join-Path $root 'runtime/zinc_gl_windows.c'), '-lopengl32') }
                '-lGLU' { $arguments += '-lglu32' }
                '-lzinc_thread' { $arguments += @((Join-Path $root 'runtime/zinc_thread.c'), '-lwinpthread') }
                '-lzinc_udp' { $arguments += @((Join-Path $root 'runtime/zinc_udp.c'), '-lws2_32') }
                default { $arguments += $linkArgument }
            }
        }
    }
    if ($ExtraArgsFile) {
        foreach ($linkArgument in [System.IO.File]::ReadAllLines((Resolve-Path -LiteralPath $ExtraArgsFile).Path)) {
            if ([string]::IsNullOrEmpty($linkArgument)) { throw 'Empty extra linker argument.' }
            $arguments += $linkArgument
        }
    }
    $arguments += @('-o', $outputPath)
    $invokeDirectory = $env:ZINC_INVOKE_CWD
    if ($invokeDirectory) { Push-Location -LiteralPath $invokeDirectory }
    try {
        & $clangPath @arguments
        if ($LASTEXITCODE -ne 0) { throw "Clang failed with exit code $LASTEXITCODE" }
    } finally {
        if ($invokeDirectory) { Pop-Location }
    }
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
