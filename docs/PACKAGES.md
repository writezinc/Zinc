# Packages

Zinc source imports and Zinc packages solve different problems. A source
import (`use './math.zn'`) connects files that are already in a project. A
package is a named project with a version and dependencies; `zinc install`
resolves local paths and can fetch tagged Git repositories.

## First manifest format

The project manifest is `zinc.toml` at the package root. Keep the first format
small and explicit:

```toml
[package]
name = "hello"
version = "0.1.0"
entry = "src/main.zn"

[dependencies]
math = { git = "https://github.com/example/math", tag = "v1.2.0", version = "^1.2.0" }
# For a local dependency, use instead:
# math = { path = "../math", version = "^1.2.0" }
```

Package names are lowercase ASCII letters, digits, and hyphens, beginning with
a letter. Versions use `major.minor.patch`. `entry` is relative to the
manifest. Dependencies can be local paths or tagged Git repositories. Git URLs
accept HTTPS, SSH, SCP-style SSH (`git@host:path`), and local `file://` sources;
custom remote-helper protocols are disabled. Git dependencies require a `tag`
such as `v1.2.0`; they are checked out under
`.zinc/packages` by `zinc install`. An optional `version` accepts an exact
`major.minor.patch`, caret (`^`) or tilde (`~`) requirement and is checked
against the package manifest. The lockfile records the source, tag, resolved
package version, and Git commit. Git tags should be treated as immutable.

## Bundled packages

The packages in this repository's `packages/` folder ship with Zinc. Add one by
name, with no path:

```sh
zinc add zinc-math
zinc install
```

This writes `zinc-math = { path = "zinc:zinc-math", version = "^0.1.0" }`.
`zinc:NAME` always means the package in the `packages/` folder of the Zinc that
is running, so the manifest and lockfile work on any machine. The name after
`zinc:` must match the dependency name.

## Commands and resolution

`zinc init [project-directory] [name]` creates a binary package with
`src/main.zn`. `zinc init --lib [project-directory] [name]` creates a library
package with `kind = "library"` and a public `src/lib.zn` entry. If no directory
is given, either form initializes the current directory; otherwise the directory
basename becomes the default package name. Init refuses to overwrite an existing
manifest or selected entry source. Library packages can be imported as
dependencies but cannot be built directly as executables. Init also creates a
`.gitignore` for `/build/` and `/.zinc/` when none exists; an existing ignore
file is left unchanged.

`zinc check [project-directory]` reads `zinc.toml`, checks
the package name, version, entry file, and dependency graph. It reports missing
manifests or installs, dependency-name and version mismatches, cycles, and the
same package name resolving to different local roots. With no directory
argument it checks the current directory. It does not download dependencies or
compile dependency code.

`zinc check --locked [project-directory]` additionally requires an existing
lockfile and verifies it against the installed dependency graph. It is
read-only and does not fetch missing Git dependencies; use `zinc install
--locked` when dependencies may need to be installed first.
`--offline` is also accepted by `check` to make that intent explicit.

`zinc install [project-directory]` fetches missing tagged Git dependencies,
validates the complete graph, and writes a deterministic `zinc.lock`. Local
path entries record their manifest-relative path; Git entries record the URL,
tag, and resolved commit. Git dependency operations ignore global/system Git
configuration and disable checkout hooks and filters, avoiding configured
commands running as part of install. SSH agent authentication remains
available; per-host SSH config and configured Git credential helpers are ignored. The
lockfile is replaced only after validation succeeds. Install does not build
the project.

For private GitHub HTTPS dependencies, install the GitHub CLI and sign in with
`gh auth login --hostname github.com`. Then run `ZINC_GITHUB_AUTH=1 zinc install`.
This enables the GitHub CLI credential helper for `https://github.com` for that
invocation. The signed-in account needs read access to each private dependency.

`zinc install --locked [project-directory]` requires an existing `zinc.lock`
and verifies that it exactly matches the manifest and resolved dependency graph.
It fails without rewriting the lockfile if the lock is missing or stale, making
it suitable for CI and reproducible builds.

`zinc install --offline [project-directory]` validates only local dependencies
and Git checkouts already installed under `.zinc/packages`, then writes the
resolved lockfile. It never invokes Git, clones, fetches, changes a checkout,
or creates a package cache. A missing cached dependency is an error. Combine
`--offline --locked` to require an existing exact lockfile without modifying
it or the installed dependencies; changed manifests, cached package versions,
source markers, or Git revisions are rejected.

`zinc build [project-directory] --locked [-o OUTPUT]` performs that same
lockfile check before compiling. It fetches only the Git revisions recorded in
the lockfile and refuses to build if the manifest or resolved graph differs.
Use it in CI when the executable must match the committed dependency lock.
With `--offline --locked`, it checks the installed graph without invoking Git
and compiles only if it matches the lockfile. Ordinary builds already use only
installed dependencies; `--offline` makes that behavior explicit.

For `check`, `install`, `build`, and `run`, options can appear before or after
the project directory. Omit the directory to use the current one. Unknown
options, repeated options, and multiple project directories are errors.

`zinc add PACKAGE_NAME --path RELATIVE_PATH [PROJECT_DIR]` adds a local package
dependency to the selected project's manifest. The path is relative to that
project root; Zinc checks that the target manifest's package name matches and
uses its current version as a caret requirement. Existing dependency entries
are not overwritten. Git dependencies can also be added with
`zinc add PACKAGE_NAME --git URL --tag TAG [PROJECT_DIR]`. The tag must be a
semantic version, optionally prefixed with `v`; Zinc records the tag and a
caret version requirement. Git package identity and the full dependency graph
are validated by `zinc install`, which refreshes the lockfile. Existing
dependency entries are never overwritten.

`zinc remove PACKAGE_NAME [PROJECT_DIR]` removes that dependency declaration
from the project's manifest without changing any other entries. It leaves the
lockfile untouched; run `zinc install` to validate the updated graph and refresh
the lockfile. Removing an undeclared dependency is an error and does not modify
the manifest.

`zinc tree [PROJECT_DIR]` validates the installed package graph and prints its
direct and transitive dependencies with their versions and local paths or Git
tags. Shared packages are marked when they appear again in another branch.

`zinc clean [PROJECT_DIR]` removes the package's default executable and Zinc
build-cache metadata under `PROJECT_DIR/build`. It does not touch source files,
the manifest, lockfile, installed dependencies, or custom build outputs.

`zinc build [project-directory] [-o OUTPUT]` validates the installed package
graph, selects the manifest's `entry`, and compiles it. A dependency can be
imported by its manifest name, for example `use 'math' as math`; its local path
or Git checkout and entry are resolved from the declaring package's manifest.
This also works for transitive dependencies. Without `-o`, the executable is
written to `PROJECT_DIR/build/PACKAGE_NAME`.

On Windows, the default executable is `PROJECT_DIR/build/PACKAGE_NAME.exe`.
The Windows launcher supports local and Git dependencies, locked and offline
builds, cache reuse, and cleaning. It invokes Git for Windows with isolated
configuration. `zinc run` refuses to execute on Windows until a comparable
sandbox is available; build the executable and run it directly when appropriate.

Build and run accept `-O0`, `-O1`, `-O2`, or `-O3`; the default is `-O2`.
`--release` selects `-O3`. Add `--native` to pass `-march=native` to LLVM's
Clang step for this host's CPU; it does not select Zinc's native backend.
Such binaries may require the same CPU features on another machine. Options
can appear on either side of the project directory. Choose one optimization
option; repeated or conflicting choices and repeated `--native` are errors
before installation, compilation, or any project output is written.

Use `--link-arg ARG` repeatedly to pass individual extra arguments to Clang.
Arguments may name files outside the package dependency graph, so builds using
them never reuse or publish build-cache metadata. On Windows, relative linker
inputs are resolved from the caller's directory. Linker arguments are not
supported by the SCG backend.

```sh
zinc build -O0                       # quicker development compilation
zinc build --release --native        # optimize for this machine
zinc run --offline --locked -O1 --timeout 10
```

`zinc run [project-directory] [--locked] [--offline] [--timeout SECONDS]
[-O0|-O1|-O2|-O3|--release] [--native]` builds the package to that default location,
then runs it in a Linux Bubblewrap sandbox. The project tree is mounted
read-only, networking and inherited environment variables are disabled, and
only a 64 MiB `/tmp` is writable. `prlimit` caps CPU time at 300 seconds,
address space at 1 GiB, individual files at 64 MiB, processes at 2048, and open
files at 256. GNU `timeout` also stops a run after six minutes, sending
`TERM` first and `KILL` five seconds later if it does not exit. `bwrap`,
`prlimit`, and `timeout` must be installed; Zinc refuses to run without them.
Use `--timeout` to lower the wall-clock limit for an individual run (1–360
seconds); it cannot raise the built-in maximum.
With `--locked`, Zinc verifies the committed dependency lock before building
or running the program, just like `zinc build --locked`.
Add `--offline` to use only installed dependencies, including when checking
the lockfile. A missing or changed dependency prevents the program from running.
This is a basic isolation boundary, not a complete defense against kernel
vulnerabilities or all denial-of-service attacks.

The usual workflow is:

```sh
zinc init
zinc check
zinc install
zinc build
zinc run
```

After an initial install, a disconnected CI or development workflow can use:

```sh
zinc install --locked --offline
zinc build --offline --locked
zinc run --locked --offline
```

The lock verifies dependency identity, version, source, and selected Git
commit. It does not hash every source file or detect all edits inside a cached
checkout; `--offline` is a network policy, not a source-integrity guarantee.

Builds are cached using the package manifest, compiler/runtime inputs, backend,
selected optimization level and CPU settings, and every source or dependency
manifest loaded by the compiler. Changing the optimization level or toggling
`--native` rebuilds the executable; repeating the same settings can reuse it.
`--release` and `-O3` share settings and therefore share a cache entry. A
change to any of those inputs triggers a rebuild. After candidate outputs are
ready, Zinc invalidates the old cache marker, publishes the dependency list
and executable, and commits the new cache marker last. A publication failure
leaves the cache invalid, so the next build recompiles; failure to replace the
executable preserves the previous binary.

A hosted package index and
automatic selection of a compatible Git tag from a version range remain future
work; adding them should not change source imports.

Dependencies are resolved from the directory containing the declaring
manifest, never from the caller's working directory. The package name must
match the dependency key. Cycles and duplicate names with conflicting roots
are errors. Package imports use the same module namespace and export rules as
file imports; dependency sources are not concatenated into the caller's
namespace. See [`MODULES.md`](MODULES.md) for remaining module limitations.

## Implementation order

1. Add a package index for discovering compatible Git releases automatically.
2. Extend the package cache into finer-grained incremental compilation if
   profiling shows full-package rebuilds are still a bottleneck.

The package manager should stay small: manifest parsing and resolution belong
in Zinc tools, while compilation continues to consume Zinc source and explicit
compiler options.
