$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$launcher = Join-Path $root 'bin/zinc.ps1'
$scratch = Join-Path ([System.IO.Path]::GetTempPath()) ('zinc-package-check-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $scratch | Out-Null
function Invoke-Zinc([string[]]$Arguments) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher @Arguments
    if ($LASTEXITCODE -ne 0) { throw "Zinc command failed: $($Arguments -join ' ')" }
}
try {
    foreach ($name in @('build-app', 'build-math', 'build-leaf')) {
        Copy-Item -LiteralPath (Join-Path $root "tests/packages/$name") -Destination $scratch -Recurse
    }
    $app = Join-Path $scratch 'build-app'
    Invoke-Zinc @('check', $app)
    $runOutput = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher run $app
    if ($LASTEXITCODE -eq 0 -or !($runOutput -match 'sandbox')) { throw 'Windows package run did not fail closed.' }
    Invoke-Zinc @('install', $app, '--offline')
    Invoke-Zinc @('build', $app, '--offline', '--locked')
    & (Join-Path $app 'build/build-app.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Built local-dependency program failed.' }
    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build $app --offline --locked
    if ($LASTEXITCODE -ne 0 -or !($output -match 'build cache hit')) { throw 'Package cache was not reused.' }
    [System.IO.File]::AppendAllText((Join-Path $scratch 'build-leaf/src/main.zn'), "`n# cache invalidation check`n")
    $output = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher build $app --offline --locked
    if ($LASTEXITCODE -ne 0 -or ($output -match 'build cache hit')) { throw 'Changed dependency did not trigger a rebuild.' }
    & (Join-Path $app 'build/build-app.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Rebuilt local-dependency program failed.' }
    Invoke-Zinc @('clean', $app)
    if (Test-Path -LiteralPath (Join-Path $app 'build/build-app.exe')) { throw 'Clean left the executable behind.' }

    $git = Get-Command git.exe -ErrorAction SilentlyContinue
    if ($git) { $gitPath = $git.Source } else { $gitPath = Join-Path $env:ProgramFiles 'Git/cmd/git.exe' }
    $dep = Join-Path $scratch 'git-dependency'
    $consumer = Join-Path $scratch 'git-consumer'
    New-Item -ItemType Directory -Path (Join-Path $dep 'src'), (Join-Path $consumer 'src') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dep 'zinc.toml'), "[package]`nname = `"helper`"`nversion = `"0.1.0`"`nkind = `"library`"`nentry = `"src/main.zn`"`n")
    [System.IO.File]::WriteAllText((Join-Path $dep 'src/main.zn'), "pub fn answer [] int [ = 42 ]`n")
    & $gitPath -C $dep init -q
    & $gitPath -C $dep -c core.autocrlf=false add zinc.toml src/main.zn
    & $gitPath -C $dep -c user.name=Test -c user.email=test@example.invalid commit -qm fixture
    & $gitPath -C $dep tag v0.1.0
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare local Git fixture.' }
    $url = 'file:///' + ($dep -replace '\\', '/')
    [System.IO.File]::WriteAllText((Join-Path $consumer 'zinc.toml'), "[package]`nname = `"git-app`"`nversion = `"0.1.0`"`nentry = `"src/main.zn`"`n[dependencies]`nhelper = { git = `"$url`", tag = `"v0.1.0`", version = `"^0.1.0`" }`n")
    [System.IO.File]::WriteAllText((Join-Path $consumer 'src/main.zn'), "use 'helper' as helper`nfn main [] int [ if [helper.answer [] ne 42] [ = 1 ] = 0 ]`n")
    Invoke-Zinc @('install', $consumer)
    Invoke-Zinc @('build', $consumer, '--locked', '--offline')
    & (Join-Path $consumer 'build/git-app.exe')
    if ($LASTEXITCODE -ne 0) { throw 'Built Git-dependency program failed.' }
    Invoke-Zinc @('remove', 'helper', $consumer)
    Invoke-Zinc @('add', 'helper', '--path', '../git-dependency', $consumer)
    Invoke-Zinc @('check', $consumer)
    Invoke-Zinc @('remove', 'helper', $consumer)
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $launcher add helper --path 'C:relative' $consumer 2>$null
    if ($LASTEXITCODE -eq 0) { throw 'A drive-relative dependency path was accepted.' }
    Write-Output 'Windows package checks passed'
} finally {
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
