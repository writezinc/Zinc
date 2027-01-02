$GitArgs = @($args)
$ErrorActionPreference = 'Stop'
foreach ($name in @('GIT_CONFIG_COUNT','GIT_CONFIG_PARAMETERS','GIT_SSH','GIT_ASKPASS','SSH_ASKPASS','GIT_EXEC_PATH')) {
    [Environment]::SetEnvironmentVariable($name, $null, 'Process')
}
$env:GIT_CONFIG_GLOBAL = 'NUL'
$env:GIT_CONFIG_SYSTEM = 'NUL'
$env:GIT_CONFIG_NOSYSTEM = '1'
$env:GIT_TERMINAL_PROMPT = '0'
$env:GIT_SSH_COMMAND = 'ssh -F NUL'
$prefix = @()
if ($env:ZINC_GITHUB_AUTH -eq '1') {
    $prefix = @('-c', 'credential.https://github.com.helper=!gh auth git-credential')
}
$git = Get-Command git.exe -ErrorAction SilentlyContinue
if ($git) { $gitPath = $git.Source }
else {
    $gitPath = Join-Path $env:ProgramFiles 'Git\cmd\git.exe'
    if (!(Test-Path -LiteralPath $gitPath -PathType Leaf)) { throw 'Git for Windows was not found.' }
}
& $gitPath @prefix @GitArgs
exit $LASTEXITCODE
