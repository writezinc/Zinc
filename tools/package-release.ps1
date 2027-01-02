# Package a bootstrapped checkout as a Windows x86-64 release.
# usage: package-release.ps1 OUTPUT_DIR
param([Parameter(Mandatory = $true)][string]$Out)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$name = 'zinc-windows-x86_64'
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid())
New-Item -ItemType Directory "$work\$name\build" | Out-Null
git -C $root archive --format=tar -o "$work\source.tar" HEAD
if ($LASTEXITCODE) { throw 'git archive failed' }
tar -xf "$work\source.tar" -C "$work\$name"
if ($LASTEXITCODE) { throw 'tar failed' }
Copy-Item "$root\build\zinc-driver.exe", "$root\build\zincc.exe" "$work\$name\build"
Compress-Archive -Path "$work\$name" -DestinationPath "$Out\$name.zip" -Force
$hash = (Get-FileHash "$Out\$name.zip" -Algorithm SHA256).Hash.ToLower()
Set-Content -Path "$Out\$name.zip.sha256" -Value "$hash  $name.zip" -Encoding ascii
Remove-Item -Recurse -Force $work
