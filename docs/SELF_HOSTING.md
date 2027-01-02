# Zinc self-hosting

The compiler and build tools are written in Zinc. A clean Linux x86-64 checkout
uses the bundled trusted seed, Clang/LLVM, and the runtime modules in `runtime/`:

```sh
make compiler
make test
```

GNU Make 4.3 or newer is required for grouped compiler outputs. The Linux build
tools also use the standard `test` utility, and seed export uses `chmod`.

Set `ZINC_SEED=/absolute/path/to/compiler` to supply another trusted seed.
The normal build does not invoke a Python or C source compiler bootstrap.

Python 3 is used by some repository tests, including the editor checks.

## Linked bootstrap stages

`compiler/sources.list` defines the source modules and their dependency order.
The build assembles them into `build/zincc.zn` and follows this chain:

1. The seed emits `zincc-stage1.ll`, which Clang links as `zincc-stage1`.
2. That stage1 compiler emits `zincc-stage2.ll`, linked as `zincc-stage2`.
3. The stage2 compiler emits `zincc-stage3.ll`. It must match stage2 IR
   byte-for-byte. Clang links it as the candidate compiler `zincc.next`.
4. The candidate emits `zincc-stage4.ll`. It must match stage3 IR
   byte-for-byte.
5. The verified candidate builds the Zinc driver. Both compiler and driver
   are published after compilation, linking, and the equality checks pass.

Stage1 is a transition from the seed's implementation to the current source.
Its IR may differ from later stages, for example when an older seed emits a
different set of runtime declarations. Stages 2, 3, and 4 must agree, and each
is emitted by the compiler linked from the previous stage's IR.

A missing or unreadable source module stops assembly before the seed runs.
Emission, linking, or equality failures leave the previous `build/zincc`,
`build/zinc-driver`, and `build/zincc.verified` intact. Intermediate IR files
remain available for inspection with
`diff -u build/zincc-stage2.ll build/zincc-stage3.ll`.

Publication stages the verification snapshot and marker before replacing any
live file. Existing compiler, driver, and snapshot files are renamed to
`.previous` backups, preserving their bytes and file modes. If a backup or
publication rename fails, the build restores the preceding generation and
leaves the verification marker invalid. A failed rebuild therefore cannot
authorize seed export using an older verification record.

The build tool and seed exporter share an atomic directory lock at
`build/.bootstrap-lock`. Each acquires it before reading verification evidence
or changing compiler source, candidates, proof, or exported files. A competing
invocation exits with status 22 and leaves the active operation's files and
lock intact. Ordinary success and failure paths release the acquired lock.

This recovery handles reported filesystem errors; multi-file publication is
still not atomic across a process kill or power loss. An interrupted operation
can leave the lock and `.previous` backups. The tools never guess whether a
lock is stale or discard a retained backup. Verify that no build or export is
active before inspecting the files and removing the empty lock directory with
`rmdir build/.bootstrap-lock`. Restore the entire preceding generation if
needed, including `zincc.verified`; remove any verification marker and rebuild
before exporting a seed. If restoring a backup itself fails, the tool reports
its path and retains it for manual recovery.

## Development rebuilds

```sh
make fast-compiler
```

This uses the existing `build/zincc` as the seed and follows the same linked
stage proof. Compiler source edits rebuild the compiler without rebuilding
the build tool itself. Only modules listed in `compiler/sources.list` are
compiler inputs; scratch copies outside that manifest are not compiled.
Deleting a generated compiler, driver, verification snapshot, or verification
marker also makes `make compiler` rebuild the grouped outputs. The seed-export
tool is a separate target, so editing only `tools/zinc_seed.zn` rebuilds that
tool without repeating the compiler's linked stages.

Ordinary program compilation uses `bin/zinc`; `bin/zincc` exposes the compiler
directly. The default program path is Zinc source, LLVM IR, then Clang and the
runtime modules. The native x86-64 backend has separate regression coverage.

## Native bootstrap checks

Start with a current compiler in `build/zincc` or set `ZINC_NATIVE_SEED`
to a compatible executable. The bundled Linux seed needs the linked
bootstrap above before it can build these targets.

| Linux host command | Linker or runtime |
| --- | --- |
| `make native-selfhost` | GCC and the Zinc runtime |
| `make native-runtime && make native-selfhost-ld` | GNU ld and the Zinc runtime object |
| `make native-shared-runtime && make native-selfhost-dynamic` | Zinc ELF writer and the shared Zinc runtime |
| `make native-selfhost-windows` | Zinc PE writer and Wine |

The [dynamic bootstrap](ARCHITECTURE.md#built-in-dynamic-linker) compares
compiler binaries and shared runtimes across generations. It still uses
the glibc loader. See [Windows bootstrap instructions](NATIVE_WINDOWS.md)
for PE seeds and PowerShell. These checks are separate from the linked
IR comparison required for seed export.

## Seed export and CI

```sh
make seed-export
```

Export requires matching stage2, stage3, and stage4 IR, a successful linked-stage
verification record, and a compiler byte-for-byte identical to the verified
binary. The build tool invalidates the previous record before assembling source;
stale IR files cannot authorize a new seed export. The exported seed is made
executable before publication.
The seed binary and manifest are published together with `.previous` backups;
an ordinary publication error restores both files and their original modes.
The shared checkout lock also excludes compiler rebuilds while export reads
the verified binary and publishes the seed. The interruption limits described
above still apply. Inspect any retained seed or manifest backup before retrying
an interrupted export.

`make build-check` runs fast fault-injection checks for the stage chain, source
assembly failures, compiler/linker failures, compiler/driver/proof rollback,
seed/manifest rollback, and checkout lock contention. The test-only loader fixture injects permission
errors into selected `rename` calls inside temporary checkouts, so the checks
also work when run as root. Metadata write failures use directory obstructions.
Lock checks include a manually held lock, an actual overlapping build, and a
successful retry after an ordinary failure releases exclusion.
`tests/build_dependencies.sh` checks generated-output recovery and source
dependencies with isolated Make dry runs. `make test` includes both checks.
CI runs the real bootstrap from a clean checkout.
The manual seed-refresh workflow also builds and tests a fresh checkout using
its exported seed before uploading the candidate and checksum.

See [the trusted seed notes](../bootstrap/seed/README.md) for the trust boundary.
