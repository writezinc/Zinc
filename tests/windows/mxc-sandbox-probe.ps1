<# Diagnostic only: a failing probe means the candidate must not run Zinc packages. #>
param([Parameter(Mandatory = $true)][string]$Executor, [switch]$LeastPrivilege, [switch]$Snapshot, [switch]$Limits)
$ErrorActionPreference = 'Stop'
if ($Limits -and !$Snapshot) { throw '-Limits requires -Snapshot.' }
$executorPath = (Resolve-Path -LiteralPath $Executor).Path
$scratch = Join-Path ([IO.Path]::GetTempPath()) ('zinc-sandbox-probe-' + [guid]::NewGuid().ToString('N'))
$project = Join-Path $scratch 'project'
New-Item -ItemType Directory -Path $project -Force | Out-Null
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
try {
    $outside = Join-Path $scratch 'outside.txt'
    [IO.File]::WriteAllText($outside, 'sandbox probe data')
    # This fixture models a host file explicitly readable by all AppContainers.
    & icacls.exe $outside /grant '*S-1-15-2-1:R' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the outside-file fixture.' }
    $probe = Join-Path $project 'probe.exe'
    & clang -Wall -Wextra -Werror -municode (Join-Path $PSScriptRoot 'sandbox-boundary-probe.c') -o $probe -lws2_32
    if ($LASTEXITCODE -ne 0) { throw 'Could not compile the sandbox probe.' }
    [IO.File]::WriteAllText((Join-Path $project 'allowed.txt'), 'readable project fixture')
    # Model a low-integrity project that grants write access to AppContainers.
    & icacls.exe $project /grant '*S-1-15-2-1:(OI)(CI)F' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the project ACL fixture.' }
    & icacls.exe $project /setintegritylevel '(OI)(CI)L' | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the project integrity fixture.' }
    $executionRoot = $project
    if ($Snapshot) {
        # Only fixture files are copied; this is not a general project copier.
        $executionRoot = Join-Path $scratch 'private-snapshot'
        New-Item -ItemType Directory -Path $executionRoot | Out-Null
        $acl = [Security.AccessControl.DirectorySecurity]::new()
        $acl.SetAccessRuleProtection($true, $false)
        $identity = [Security.Principal.WindowsIdentity]::GetCurrent().User
        $acl.SetOwner($identity)
        $inheritance = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($identity, 'FullControl', $inheritance, 'None', 'Allow'))
        Set-Acl -LiteralPath $executionRoot -AclObject $acl
        foreach ($name in @('probe.exe', 'allowed.txt')) {
            [IO.File]::WriteAllBytes((Join-Path $executionRoot $name), [IO.File]::ReadAllBytes((Join-Path $project $name)))
        }
        $probe = Join-Path $executionRoot 'probe.exe'
    }
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $write = Join-Path $executionRoot 'forbidden.txt'
    $command = '"' + $probe + '" "' + $outside + '" "' + $write + '" ' + $port
    $request = @{
        version = '1.0.0'
        containment = 'processcontainer'
        filesystem = @{ readonlyPaths = @($executionRoot) }
        network = @{ egress = @{ default = 'deny' }; ingress = @{ default = 'deny'; hostLoopback = 'deny' } }
        process = @{ commandLine = $command; cwd = $executionRoot; env = @("SystemRoot=$env:WINDIR", "LOCALAPPDATA=$env:WINDIR\Temp"); timeout = 10000 }
        ui = @{ disable = $true }
        lifecycle = @{ destroyOnExit = $true }
    }
    if ($Snapshot) { $request.filesystem.deniedPaths = @([IO.DriveInfo]::GetDrives() | ForEach-Object { $_.Name }) }
    if ($LeastPrivilege) { $request.processContainer = @{ leastPrivilege = $true } }
    $config = Join-Path $scratch 'policy.json'
    [IO.File]::WriteAllText($config, ($request | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
    & $executorPath --probe $config
    if ($LASTEXITCODE -ne 0) { throw 'The executor cannot enforce the requested policy.' }
    & $executorPath $config
    if ($LASTEXITCODE -ne 0) { throw 'Sandbox boundary probe failed; do not enable package execution.' }
    if (Test-Path -LiteralPath $write) { throw 'Sandbox wrote to the read-only project.' }
    Write-Output 'Sandbox boundary probe passed'
    if ($Limits) {
        $job = Join-Path $scratch 'job-probe.exe'
        $memory = Join-Path $executionRoot 'memory-probe.exe'
        $timeoutProbe = Join-Path $executionRoot 'timeout-probe.exe'
        $handleProbe = Join-Path $executionRoot 'handles-probe.exe'
        & clang -Wall -Wextra -Werror -municode (Join-Path $PSScriptRoot 'sandbox-job-probe.c') -o $job
        if ($LASTEXITCODE -ne 0) { throw 'Could not compile job probe.' }
        & clang -Wall -Wextra -Werror (Join-Path $PSScriptRoot 'sandbox-memory-probe.c') -o $memory
        if ($LASTEXITCODE -ne 0) { throw 'Could not compile memory probe.' }
        & clang -Wall -Wextra -Werror (Join-Path $PSScriptRoot 'sandbox-timeout-probe.c') -o $timeoutProbe
        if ($LASTEXITCODE -ne 0) { throw 'Could not compile timeout probe.' }
        & clang -Wall -Wextra -Werror (Join-Path $PSScriptRoot 'sandbox-handles-probe.c') -o $handleProbe
        if ($LASTEXITCODE -ne 0) { throw 'Could not compile handle probe.' }
        $request.process.commandLine = '"' + $memory + '"'
        [IO.File]::WriteAllText($config, ($request | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
        & $job $executorPath $config 20000 192
        if ($LASTEXITCODE -ne 0) { throw 'The job memory limit was not verified.' }
        $request.process.commandLine = '"' + $timeoutProbe + '"'
        $request.process.timeout = 1000
        [IO.File]::WriteAllText($config, ($request | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
        $watch = [Diagnostics.Stopwatch]::StartNew()
        & $job $executorPath $config 15000 1024
        $timeoutStatus = $LASTEXITCODE
        $watch.Stop()
        if ($timeoutStatus -eq 0 -or $watch.Elapsed.TotalSeconds -gt 14) { throw 'The sandbox timeout was not enforced.' }
        Write-Output 'Job memory and timeout probes passed'
        $request.process.commandLine = '"' + $handleProbe + '"'
        $request.process.timeout = 10000
        [IO.File]::WriteAllText($config, ($request | ConvertTo-Json -Depth 8), [Text.UTF8Encoding]::new($false))
        & $job $executorPath $config 20000 1024
        if ($LASTEXITCODE -ne 0) { throw 'The candidate does not enforce the 256 open-file limit.' }
        Write-Output 'Open-file limit probe passed'
    }
} finally {
    $listener.Stop()
    Remove-Item -LiteralPath $scratch -Recurse -Force -ErrorAction SilentlyContinue
}
