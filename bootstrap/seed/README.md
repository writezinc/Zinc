# Zinc trusted bootstrap seed

This directory is reserved for a verified native Zinc compiler seed.

Current canonical seed path for the supported Linux target:

- `bootstrap/seed/zinc-linux-x86_64`

The normal Zinc build does not fall back to Python. A clean checkout requires either:

1. an explicit compiler supplied through `ZINC_SEED`, or
2. the bundled trusted seed at the path above.

The seed must not be copied from an arbitrary compiler binary. It is accepted only after self-host verification proves, byte-for-byte:

- `build/zincc-stage2.ll == build/zincc-stage3.ll`
- `build/zincc-stage3.ll == build/zincc-stage4.ll`

Each stage is emitted by the compiler linked from the previous stage's IR.
Stage1 is a transition from the older seed and is not part of the equality
comparison. `tools/zinc_seed.zn` also requires a successful linked-stage build
record and checks that `build/zincc` still matches the verified binary.
Rebuilding invalidates that record at the start, including when compilation
or publication later fails; the preceding binary alone cannot authorize export.

## What the bundled seed does not know yet

In the bundled seed `and` and `or` still run both sides. It compiles
`tools/zinc_build.zn` and stage 1, so the sources of the compiler and of the
builder must not count on the right side being skipped until the seed has been
refreshed. Put a check that keeps the next one safe in an `if` of its own there.

## Refreshing the bundled seed

`make seed-export` rebuilds and verifies the compiler before exporting it.
`.github/workflows/bootstrap-seed.yml` runs this process from the existing
bundled seed, tests the result, and then verifies the candidate with a fresh
checkout and another full build/test run.

Export stages the executable seed and manifest before replacing either live
file. Existing files are renamed to `.previous` backups. If publication fails,
both preceding files are restored with their original bytes and modes. The
backups are removed only after both replacements succeed.

The build tool and exporter share the atomic directory lock
`build/.bootstrap-lock`. A competing build or export exits with status 22
before modifying verification records, candidates, or exported files. The
owner releases the lock on ordinary success and failure; a rejected contender
never removes it.

This is recovery from reported filesystem errors, not a crash-atomic
multi-file update. If a process is interrupted or rollback cannot complete,
the lock or `.previous` files may remain. Confirm that no operation is active,
inspect retained backups, and recover a matching seed/manifest pair before
removing the empty lock directory and retrying. The tools do not automatically
reclaim locks or overwrite backups. See [self-hosting](../../docs/SELF_HOSTING.md)
for the corresponding compiler/driver recovery procedure.

The original seed's historical Python bootstrap remains in Git history; it is
not part of the normal build or seed-refresh workflow. Recovery without a
trusted seed requires a separately audited bootstrap.

If the workflow passes, it uploads these candidate artifacts for review:

- `zinc-linux-x86_64`
- `manifest.txt`
- `SHA256SUMS`

The manifest records the source commit and verification method; `SHA256SUMS`
records the binary digest. Review those artifacts before committing the seed
into this directory.

Do not fabricate or hand-edit the seed binary or its provenance metadata.
