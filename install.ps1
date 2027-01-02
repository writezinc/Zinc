# Install the latest Zinc release for Windows x86-64 into %LOCALAPPDATA%\Zinc.
#
#   irm https://raw.githubusercontent.com/writezinc/Zinc/main/install.ps1 | iex
#
# $env:ZINC_VERSION = 'v0.1.0' picks a release and $env:ZINC_HOME changes where
# it goes. Run it again to update.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    $zincHome = if ($env:ZINC_HOME) { $env:ZINC_HOME } else { Join-Path $env:LOCALAPPDATA 'Zinc' }
    $name = 'zinc-windows-x86_64'
    $releases = 'https://github.com/writezinc/Zinc/releases'
    $url = if ($env:ZINC_DOWNLOAD_URL) { $env:ZINC_DOWNLOAD_URL }
        elseif ($env:ZINC_VERSION) { "$releases/download/$($env:ZINC_VERSION)" }
        else { "$releases/latest/download" }
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid())
    New-Item -ItemType Directory $work | Out-Null
    try {
        Write-Host 'Downloading Zinc...'
        foreach ($file in "$name.zip", "$name.zip.sha256") {
            # A local folder can stand in for the download address.
            if (Test-Path -LiteralPath $url) { Copy-Item (Join-Path $url $file) $work }
            else { Invoke-WebRequest -UseBasicParsing -Uri "$url/$file" -OutFile (Join-Path $work $file) }
        }
        $expected = ((Get-Content "$work\$name.zip.sha256") -split ' ')[0]
        if ((Get-FileHash "$work\$name.zip" -Algorithm SHA256).Hash -ne $expected) { throw 'checksum does not match' }
        Expand-Archive "$work\$name.zip" -DestinationPath $work
        New-Item -ItemType Directory -Force $zincHome | Out-Null
        $toolchain = Join-Path $zincHome 'toolchain'
        if (Test-Path $toolchain) { Remove-Item -Recurse -Force $toolchain }
        Move-Item "$work\$name" $toolchain
    } finally {
        Remove-Item -Recurse -Force $work -ErrorAction SilentlyContinue
    }

    $bin = Join-Path $toolchain 'bin'
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (($userPath -split ';') -notcontains $bin) {
        [Environment]::SetEnvironmentVariable('Path', (@($userPath, $bin) | Where-Object { $_ }) -join ';', 'User')
        Write-Host "Added $bin to your PATH. Open a new terminal to use it."
    }
    Write-Host "Zinc is installed in $toolchain"
    $clang = & (Join-Path $toolchain 'tools\windows-clang.ps1')
    if (!$clang -or !(Test-Path (Join-Path $clang 'clang.exe'))) {
        Write-Host 'Zinc needs Clang from MSYS2 (https://www.msys2.org). After installing MSYS2, run in its terminal:'
        Write-Host '  pacman -S mingw-w64-clang-x86_64-clang mingw-w64-clang-x86_64-lld'
    }
}
