# LSP v0.1 acceptance checklist

This is the finite acceptance scope for the server's first usable release, not
a claim of complete IDE support. The VS Code extension has its own package
version (`0.2.0`); it is not the server protocol version (`0.1.0`).

## Scope freeze

Required: stdio lifecycle, open/unsaved buffers, structural diagnostics,
function/struct/global/local/parameter navigation, public imports and selected
facade renames, explicit struct-field types, single-line parameter hints,
optional trusted native compiler diagnostics, and existing highlighting/snippets.

Added on 2026-12-24: hints for every typed builtin, enums, generic functions,
pointer and index fields, `loop` and `match` bindings, index precedence warnings
with quick fixes, and Format Document. Builtin types/arity must agree with the
compiler. `io.print` is a special statement, not a typed function signature.

Not release blockers for v0.1: references/rename, workspace-wide
indexing, semantic tokens, full expression/type inference, call
result field resolution, multiline calls, full TOML parsing, package downloads
or Marketplace publication. Limits and fail-closed cases stay documented in
[LSP.md](LSP.md). Do not grow this list of required features without explicitly
revising the scope.

## Automated gates

Run from the repository root with an existing trusted compiler that supports
`--check-json` and `--overlays`:

```sh
ZINC_TEST_COMPILER="$PWD/build/zincc-check-json" make lsp-release-check
```

Use the actual compiler path on another checkout. The command intentionally
does not bootstrap or install anything. It must fail if compiler integration
tests are skipped. Snippet checks additionally require Python 3 and Clang.

- [x] Server/client syntax checks pass.
- [x] Installed extension runtime dependencies resolve offline.
- [x] Full LSP and native compiler suites pass with zero skipped tests.
- [x] `examples/editor/main.zn` passes native structured type checking.
- [x] Grammar smoke checks and all six compiled/executed snippets pass.
- [x] `git diff --check` passes.

Verified on 2026-11-10 in this Linux checkout with Node v26.10.0 and
vscode-languageclient 9.0.1: **31 tests passed, 0 failed, 0 skipped**. All steps of
the command above completed successfully. The existing compiler's SHA-256 was
`e1653ffcd3bb84023fe39b1b7b5ec92b8c067c7968bc6772d978cc3534abf211`.
This is a recorded local run, not a guarantee about later source changes or
other machines; rerun the gate before release.

Passing these gates does **not** mark the editor UI checks complete. No timing
or production-performance claim is derived from the test count.

## Real editor gates — still required

Open a separate extension-development window, preserving your installed copy:

```sh
codium --extensionDevelopmentPath="$PWD/editors/vscode" --new-window "$PWD/examples/editor"
```

Use `code` for VS Code. Install the extension's locked dependencies beforehand
if needed (`npm ci --prefix editors/vscode`). The automated gate only checks
already installed dependencies; it does not fetch them.

- [ ] Opening `main.zn` activates Zinc, with no startup error in Output > Zinc
  Language Server. Closing/reloading the window leaves no stuck server process.
- [ ] F12 on `api.sum` reaches `model.zn`'s `add`; on `point.x` it reaches the
  `x` field; on `amount`/`answer` it reaches the parameter/local declaration.
- [ ] In `offset`, typing `point.` suggests `x`, not `secret`. Hover shows its
  declared type. F12 on `point.secret` does not reveal that private field.
- [ ] Parameter hints for `api.sum point.x, ` highlight `int right`; for
  `str.concat 'Zinc', ` they highlight `str right`. Use Trigger Parameter Hints
  if automatic hints are disabled by editor settings.
- [ ] Edit the `x` field's line position in an unsaved `model.zn` buffer: F12
  follows the buffer, then returns to the disk location when the edit is discarded.
- [ ] With an absolute trusted Compiler Path configured and the window reloaded,
  temporarily change `int answer`'s initializer to a string. A real compiler
  diagnostic appears without saving; undo clears it. Disk source is unchanged.
- [ ] In an untrusted development window, compiler diagnostics remain disabled;
  navigation still works and no project/package code is executed by the server.

- [ ] `str.at text, i sub 1` shows a yellow warning, and both quick fixes add the
  expected brackets.
- [ ] With `zinc-fmt` built next to the compiler, Format Document indents a file,
  and Undo restores it.

Record editor name/version, platform, date and each failure before checking these
boxes. A mocked LanguageClient test does not count as a real editor run.

## Release decision

**Not released.** Automated verification and real-editor verification are separate
gates. Only mark v0.1 ready after both sections pass and any in-scope regression is
fixed. Commit, push, tagging, publishing and installing the extension globally are
separate user-authorized actions; this checklist does not perform them.
