# Zinc for VS Code and VSCodium

This extension starts Zinc's stdio language server for `.zn` files: structural
syntax diagnostics, top-level document symbols, same-file, relative-module and
declared-package definition/hover, and basic completion (including `alias.` members).
It also keeps syntax highlighting, snippets, quote pairing and
the optional Zinc Obsidian theme. Compiler type/error diagnostics can be enabled
by setting **Zinc: Compiler Path** to an absolute trusted `build/zincc` executable
supporting `--check-json`, then reloading the window. It runs only in trusted
workspaces and is off by default. Navigation/completion uses declarations and
explicit type annotations, not general expression-type inference.
Function calls such as `add 1, 2` support parameter hints on a space, `,` and `[`,
including imported/facade-renamed functions, grouped nested calls and `call []`.
All typed builtins have hints. Ambiguous ungrouped nested calls, multiline calls
and callable values are not supported yet.

See the [v0.1 acceptance checklist](https://github.com/writezinc/Zinc/blob/main/docs/LSP_V0_1_CHECKLIST.md) for the finite
release scope, a single automated check command and a real-editor walkthrough.
Typed parameters and line-start typed locals support definition/hover/completion
within recognized function, conditional and while blocks, without leaking into
other functions or past the block end. This is bounded lexical scope support,
not full semantic analysis; see the documented limits below.
Package navigation reads local dependencies and already installed Git packages;
it follows selective `pub use` facades/renames back to the original public
function, struct or global. Global hover shows the declared type/name, not an
evaluated initializer. Explicitly typed struct variables support nested field
completion/definition/hover, including renamed imported types and imported globals.
Pointer fields, indexes and `loop` variables are resolved too. External private
fields are withheld, and function-call results are not resolved.
It never runs `zinc install`. Unavailable imports are underlined as warnings at
the import string. See [LSP status and limits](../../docs/LSP.md).

Use the rebuilt compiler supporting `--check-json ... --overlays ...`: all open
file buffers are checked together without saving them. Errors in an open imported
module appear on that buffer. Closing it restores the disk version. Checks are
bounded to 64 files / 16 MiB, with the navigation limitations documented above.

Enums, generic functions and Format Document are supported. Formatting uses the
`zinc-fmt` next to the compiler (run `make formatter`) or **Zinc: Formatter Path**.

A yellow warning marks an index that Zinc reads differently than it looks, such
as `str.at text, i sub 1`. Use Quick Fix to add the brackets.

## Try it from this checkout

From the repository root, open a separate development window:

```sh
npm ci --prefix editors/vscode
code --extensionDevelopmentPath="$PWD/editors/vscode" --new-window examples/hello.zn
```

Use `codium` instead of `code` for VSCodium. The extension is active in the new
window; the original window keeps its installed extensions unchanged.

To keep it installed locally, copy `editors/vscode` into a directory named
`zinc-language` under your editor's extensions directory, then run
**Developer: Reload Window**. On Linux the usual locations are
`~/.vscode/extensions` for VS Code and `~/.vscode-oss/extensions` for VSCodium.
Run `npm ci` in the extension directory before copying it, including its installed
dependencies. Replace that copy when updating. No TypeScript compilation or
Marketplace download is required. The server uses the editor's Node runtime.

Open **View: Output** and select **Zinc Language Server** to inspect startup or
protocol failures. Other LSP-capable editors can launch `bin/zinc-lsp` directly.

## Use it

Open a `.zn` file. The language indicator at the bottom right should say **Zinc**;
if necessary, click it and choose Zinc. To use the bundled theme, open
**Preferences: Color Theme** and select **Zinc Obsidian**.

Type a snippet prefix and use **Insert Snippet** or trigger suggestions with
`Ctrl+Space` to select it. Press Tab to move between the editable fields.

| Prefix | Inserts |
| --- | --- |
| `main` | Executable entry point returning zero |
| `fn` | Function with a typed argument and return value |
| `pubfn` | Public function with a typed argument and return value |
| `usemod` | Module import with an alias |
| `useonly` | Selective import of public names |
| `pubuse` | Public module re-export |

The function snippets compile with their default fields. Import snippets need an
existing module at the selected path, and selected names must be public. For
example, `usemod` defaults to `./module.zn` as `module`, so an exported `name`
function can be called as `module.name [42]`.

Build and run from the repository terminal with:

```sh
bin/zinc examples/hello.zn -o build/hello
./build/hello
```

After bootstrapping the compiler, `make editor-support-check` checks grammar
precedence and expands the snippet defaults into programs that it compiles and
runs. The grammar smoke check uses ordered regular expressions, not a full
TextMate tokenizer.

## Server from a checkout

Set **Zinc: Zinc Path** to a checkout's `bin/zinc` to run `zinc lsp` instead of
the bundled server. Other editors are covered in the
[editor setup guide](https://github.com/writezinc/Zinc/blob/main/docs/EDITORS.md).
