# Windows sandbox investigation

`zinc run` remains disabled on Windows. The Linux runner provides a read-only
project tree, no network, bounded temporary storage, and resource limits. A
candidate Windows backend must preserve those protections before it is enabled.

On 2026-12-17, the Microsoft MXC 1.2.0 Windows `processcontainer` executor was
evaluated on Windows build 26300.10251. The tested `wxc-exec.exe` was signed by
Microsoft and had SHA-256
`9c2b91cee2a44e11b0b34a625effdbdfc241352385f720f2b309309289425f81`.
MXC's least-privilege AppContainer policy was unavailable on this host.

The direct read-only project policy passed simple checks but failed when the
test project and an outside file granted access to `ALL APPLICATION PACKAGES`:
the sandbox could read the outside file and write to the project. An explicit
deny on host drive roots plus a private snapshot with a protected ACL passed
the tested project-read, outside-read, project-write, and loopback probes.
These fixture-only tests do not implement or validate a general project
snapshot, safe handling of reparse points, or every possible Windows path.

A test job object enforced a 192 MiB memory limit, and the executor enforced a
one-second wall timeout. The candidate nevertheless opened 300 simultaneous
file handles; it did not enforce the Linux runner's 256-open-file limit. The
candidate also does not provide the Linux runner's bounded writable temporary
filesystem. Neither the diagnostic job wrapper nor the snapshot fixture is a
production sandbox.

To repeat the probes with an independently obtained `wxc-exec.exe`, Clang on
PATH, and PowerShell:

```powershell
# This direct-policy probe should fail if the ACL escape is present.
powershell -NoProfile -ExecutionPolicy Bypass -File tests/windows/mxc-sandbox-probe.ps1 -Executor C:/path/to/wxc-exec.exe

# This tests the private fixture snapshot and then the resource limits.
# It currently fails at the open-file limit on the tested host.
powershell -NoProfile -ExecutionPolicy Bypass -File tests/windows/mxc-sandbox-probe.ps1 -Executor C:/path/to/wxc-exec.exe -Snapshot -Limits

# Check whether this host can enforce MXC's least-privilege policy.
powershell -NoProfile -ExecutionPolicy Bypass -File tests/windows/mxc-sandbox-probe.ps1 -Executor C:/path/to/wxc-exec.exe -LeastPrivilege
```

The diagnostic scripts create disposable fixtures and do not change the Zinc
runner or install MXC. MXC is a separate dependency; consult its own licensing,
platform-support and telemetry documentation before adopting it.
