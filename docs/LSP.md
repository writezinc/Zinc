# Zinc language server

The finite first-release scope and remaining gates are tracked in
[LSP v0.1 acceptance](LSP_V0_1_CHECKLIST.md).

The server is a Node.js stdio process. Structural navigation works without a
compiler; real compiler diagnostics are optional and explicitly enabled. Node.js
18 or newer is required for the standalone launcher:

```sh
bin/zinc lsp
```

`bin/zinc-lsp` starts the same server. See [editor setup](EDITORS.md).

This speaks framed JSON-RPC, not a terminal REPL. Configure an LSP-capable
editor to launch it for `.zn` files. The bundled VS Code extension starts the
same server using VS Code's Node runtime. No source code is sent over a network;
the server analyzes open buffers and directly imported workspace source files.
It never executes a project or package.

## Implemented

- Initialize/shutdown/exit lifecycle and byte-counted stdio framing.
- Full-document open/change/close synchronization, including unsaved buffers.
- UTF-16 positions, versioned diagnostics, and stale-change rejection.
- Top-level function/struct/global document symbols.
- Same-document top-level declaration definition lookup and signature hover.
- Signature help triggered by a space, `,` and `[`, including imported and
  facade-renamed functions. Supports Zinc's `add 1, 2` calls, grouped nested
  expressions and zero-argument `call []` markers. Highlights the active
  parameter, ignoring commas in nested groups and strings; hints are suppressed
  inside comments. Unfinished single-line calls work at EOF. The displayed label
  preserves the original declaration's function name.
- Function parameter and line-start typed-local definition/hover/completion,
  with declaration-order visibility and function/`if`/`else`/`while` block
  boundaries. Visible locals take precedence over top-level/imported names;
  a local hiding a module alias suppresses that alias's member suggestions.
- Struct-field completion, definition and declared-type hover for explicitly
  typed parameters, locals and globals, including imported globals and renamed
  facade types. Bounded nested field chains resolve types in the declaration's
  original module. Own-module fields remain visible; external fields honor
  explicit `pub` visibility and legacy implicit-export behavior.
- Direct relative module definitions and signature hover for functions/structs/globals,
  including extensionless `.zn`, `mod.zn` and `index.zn` resolution.
- Declared package entry definition/hover/completion for local `path`
  dependencies and already installed tagged Git dependencies.
- Selective `pub use` facade chains, including multi-hop renames, navigate to
  the original function/struct/global declaration rather than the forwarding module.
  Duplicate paths to one declaration are deduplicated; conflicting public names
  are withheld with a warning. Private declarations are not re-exported.
- Qualified member completion triggered by `.`, plus unqualified imported
  function/global/selected-name completion. Explicit public exports, legacy visibility,
  `only` selections and selected renames are honored. Ambiguous names are not
  guessed. Imported unsaved buffers override disk; closing them restores disk.
- Go to definition on source/package import paths. Unavailable imports receive
  a warning on the import string's exact UTF-16 range.
- Keyword, builtin and same-document declaration completion.
- Enums: outline, member completion after `Status.`, and definition/hover for
  the enum and its members. The type of a `match` payload binding is known when
  the enum is in the same file.
- Generic functions: `identity_int` resolves to `generic T [int, float] fn
  identity`, with the type filled in for hover and parameter hints.
- Fields through pointers and indexes, such as `node.next.x`, `points[0].x` and
  `list[i add 1].items[2].x`, and on `loop item in list` variables.
- Hover, completion and parameter hints for every typed builtin. The table in
  `builtins.cjs` is tested against `compiler/src/frontend/operators.zn`.
- A warning when `str.at text, i sub 1` or `bytes.at` is followed by arithmetic
  that looks meant for the index, with quick fixes for both readings.
  `str.at text, i sub 48` and larger constants are not reported.
- Format Document, when a trusted `zinc-fmt` is available.
- Structural diagnostics for unmatched square brackets and unterminated strings;
  comments, escaped quotes, and brackets in strings are ignored.
- Optional real compiler type/error diagnostics for the current buffer, with
  native UTF-8 byte columns converted to UTF-16 editor ranges.

This is a lexical foundation with limited declared-type navigation, **not full
semantic IntelliSense**. It does not infer expression types or resolve overloads.
Local scope support is lexical and deliberately
limited: comma-separated typed parameters, and line-start `type name = ...`
declarations inside recognized function/conditional/while bodies. It does not
index same-line local statements, inferred arrays or
arbitrary expression brackets as scopes. Parameter/header previews are bounded
to 2048 code units and local bindings to 8192 per document. Comments embedded
between header components can prevent recognition. Invalid duplicate locals
are not validated here; enable compiler diagnostics for language-rule checking.
Global indexing recognizes line-start `type name = ...` declarations, including
named/qualified types, pointers and explicit fixed arrays. Headers must fit within
2048 UTF-16 code units with at most 16 nested type constructors. Initializers are
not evaluated or included in global hover; inferred arrays are not indexed.
Unknown named types are lexical candidates, not validated types.
Struct field indexing accepts one typed field per physical line (or a single
inline field), up to 2048 code units per field header, 4096 fields per struct and
8192 per document. Exceeding those counts withholds that struct's fields. Duplicate
field/type candidates are not guessed. Field chains are limited to 16 segments;
one pointer level and indexing are resolved, but function-call results are not. Unknown/unsupported types have no field suggestions. Type lookup
shares the existing workspace, import graph, source-read and overlay limits.
Signature help is declaration-based, not argument type checking. Builtin types
and arity match the compiler. Explicit module aliases and local names suppress builtin fallback.
Struct constructors, callable values and multiline calls are not supported. It
follows the same local-name precedence, visibility and ambiguity rules as
navigation. Recognizable unknown inner calls, ambiguous/non-callable names and
argument indices beyond the declared parameter list return no hint. Multiple
ungrouped calls at the same bracket depth are withheld rather than guessing
argument ownership; use grouped nested expressions for hints. This is not a full
expression parser: casts, unknown call-like expressions and unsupported constructs
can suppress hints, and hints may remain after a complete bare argument until
the end of its line. `add [1, 2]` is not Zinc argument-list syntax; `[]` is an
empty-call marker or expression grouping, not parentheses around all arguments.
Function parameter lists and signature labels are limited to 2048 code units
and 64 parameters; embedded header comments or unsupported types can prevent
recognition. Call lookup examines at most 4096 code units / 256 identifier tokens
on the current physical line, 256-character callee names and 64 enclosing
brackets. These are editor limits, not language restrictions.
Source/package navigation follows direct function/struct/global declarations and
explicit `pub use ... only [...]` edges, not all ordinary import graphs.
Hover and definition use declarations and explicit type annotations, not general
expression analysis. Diagnostics
are lexical/import-availability warnings unless the compiler check integration
below is enabled for real type/error checking.
The server does not claim rename, references,
workspace symbols or semantic tokens. Syntax highlighting remains
available through the existing TextMate grammar.

Protocol input is capped at 8 MiB per message and analyzed text at 2 Mi UTF-16
code units per document. Each request follows at most 32 direct imports with an
8 MiB disk-read budget, confined to initialized file workspace roots (or the
current file's directory if none were supplied). Symlinks escaping those roots
are not read. Missing/inaccessible/out-of-bound modules have no navigation
result and an import warning; this is not a compiler missing-import error.
Diagnostic refreshes share an 8 MiB read budget across up to 64 open buffers;
manifest files are limited to 64 KiB and cache identity files to 4 KiB. There is no background
workspace traversal, package fetching, disk index cache or filesystem watcher.

Facade traversal is lazy and bounded to 64 loaded modules, 16 modules on an
active path, 256 resolved import/re-export edges, 32 re-export clauses per module,
4096 names per selection and 8192 exports/bindings. Import/export names over 256
characters are withheld with an editor-limit warning; hover/completion signature
previews are capped at 512 characters (parameter-hint labels use the 2048-code-unit
limit above). These are editor resource limits, not Zinc language
restrictions. Cycles, unavailable/private selections and exhausted graph limits
block that facade's navigation rather than exposing an invented partial API.
Open-buffer overlays are used throughout the chain. All source/metadata reads
retain the same workspace and byte-budget restrictions.

## Package navigation

The navigation resolver reads the documented one-line `zinc.toml` form:
double-quoted package metadata and inline dependency tables with `path`, `git`,
`tag` and `version` strings. This is not a complete TOML parser. Multiline tables,
escaped strings and unsupported values fail closed with a warning, rather than
inventing a dependency. Manifests are read from disk, not unsaved TOML buffers.

Local paths are relative to the declaring manifest. Git sources must already
exist in the project's shared `.zinc/packages/name-version` cache. The source
URL/tag marker, detached commit HEAD and installed package name/version must
match before navigation is offered. This is consistency checking, not a
signature verification or working-tree integrity guarantee. Dependency `entry`
must stay inside that package, and every metadata/source read must remain inside
the initialized workspace roots. Add a local library's directory as another
workspace root if it is intentionally outside the current root.

Cached modules use their enclosing project's shared cache, not a nested cache.
A directly declared local library can use the first open entry project's cache;
this context inference does not cover arbitrary local dependency chains or a
library shared by multiple open entry projects. Independent project entry files
retain their own caches. A cache checkout is never exposed as an undeclared
dependency merely because it exists. Package facades use the same public-export
traversal as source facades. The resolver does not run Git, install packages or
validate complete lockfiles/version requirements. `zinc check --locked` remains
authoritative for package validity.

After installing a package or changing metadata on disk, edit/save/reopen a Zinc
buffer to refresh warnings; there is no filesystem watcher yet. A warning may
also mean that an I/O limit was reached, not that the compiler rejects the code.
The compiler's module-loading errors still use the entry fallback location;
exact import-string warnings here do not change the compiler JSON API.

## Enable compiler diagnostics

Build a compiler supporting `--check-json`, then set **Zinc: Compiler Path** in
VS Code's user settings to its absolute executable path, for example
`/home/me/zinc/build/zincc`. Reload the window. This is a machine-scoped setting,
not a project-supplied build hook. It is ignored in untrusted workspaces. An
empty setting leaves compiler checks disabled; no project executable is
auto-discovered or run. Other clients can opt in using initialization options
`{"trusted":true,"compilerPath":"/absolute/path/to/zincc"}`.

The server writes all open file buffers to one private temporary snapshot set and invokes
the configured executable directly, without a shell. The original file is not
modified. Checks are debounced 300 ms, limited to 10 seconds and 2 MiB of output,
and cancelled on a newer edit, close or shutdown. Stale results are discarded.
Check failures/unsupported older compilers are reported through LSP log messages,
not presented as type errors. Temporary snapshots are cleaned up after checks.

Every open file buffer is supplied together, limited to 64 files and 16 MiB of
UTF-8 source in total. Exceeding that budget logs an unavailable check, rather
than silently checking against a partial snapshot. Normalized original paths
remain the module identities; temporary snapshot paths never become import bases.
New unsaved modules can be imported, including extensionless `.zn`, `mod.zn` and
`index.zn` lookup. Closing a buffer restores its disk source for subsequent checks.

Changing an open relative dependency rechecks an open importer, walking at most
64 open parent links. This is not a whole-workspace reverse dependency index:
closed intermediate importers and package aliases are not used to select the
entry. Unrelated closed files are not checked automatically. Compiler errors in
open snapshot files are published to those files' own versions and UTF-16
ranges. Errors in closed dependencies remain summaries on the selected entry.
Any open/change/save/close cancels the previous check, and all captured document
identities must still match before publishing a result.

Dependencies without an open buffer follow the compiler's normal on-disk
module/package resolution, which can read files
outside the structural navigation workspace boundary; this is not a filesystem
sandbox for the trusted compiler. No package install, Clang, build script or user
program is executed. Untitled buffers need a file identity before the compiler
can resolve their imports. Snapshot source identities cannot contain newlines;
the compiler's synthetic module markers do not support them.

The definitions/completions described above remain lexical, even when compiler
diagnostics are enabled. This does not yet expose compiler type information for
hover, rename, or member resolution.

## Format Document

The server uses `zinc-fmt` from the directory of the trusted compiler, or the
absolute path in **Zinc: Formatter Path**. Build it with `make formatter`. The
server formats a private copy of the open buffer and rejects any result that
changes more than whitespace. Without a formatter, the feature is not offered.

## Compiler check API (version 1)

```sh
build/zincc --check-json /absolute/project/main.zn
build/zincc --check-json /absolute/project/main.zn /tmp/unsaved-buffer.zn
build/zincc --check-json /absolute/project/main.zn --overlays \
  /absolute/project/main.zn /tmp/main-buffer.zn \
  /absolute/project/dep.zn /tmp/dep-buffer.zn
```

The legacy optional final file supplies entry source text only. The new
`--overlays` form accepts up to 64 original/snapshot pairs, with absolute paths.
Duplicate normalized originals, malformed pairs, and excessive pairs return
usage status 2. Snapshot paths cannot contain `=`, CR or LF because they are
stored in the compiler's simple internal table; generated LSP snapshot names
avoid those characters. Original paths cannot contain CR or LF. Identity and
relative imports remain anchored to original paths. The JSON envelope remains
version 1; an older compiler without the new argument form must be rebuilt.
The check validates through
the existing frontend/IR construction, skipping final optimization/lowering,
output files, executable linking and execution. It ignores `ZINC_BACKEND` and
returns one JSON object on stdout:

```json
{"version":1,"ok":false,"diagnostics":[{"file":"/project/main.zn","line":2,"byteStart":17,"byteEnd":21,"message":"type mismatch: expected int, got str","severity":1}]}
```

`line`, `byteStart` and `byteEnd` are zero-based, with end-exclusive UTF-8 byte
columns on that source line; they are not LSP UTF-16 positions. Messages and paths
are JSON escaped. Up to 20 diagnostics are included. Module-loading failures use
the entry file with a zero-length range at line zero because exact import-token
locations are not available yet. Severity 1 denotes an error and severity 2
denotes a warning. Successful checks return warnings, and failed checks
return errors. Exit status is 0 for a valid program, including one with
warnings, 1 for errors, and 2 for invalid command arguments. Normal compiler invocations
retain the human-readable terminal format and their existing output behavior.

## Development and next steps

```sh
node --test tests/lsp.test.cjs
make lsp-check
# After rebuilding the compiler (also runs the real compiler/LSP integration):
make compiler-diagnostics-check
```

Next: expose structured import-token locations in the compiler API, then reuse
module/export and type information
for type-aware cross-file definitions, package exports and member completion.
Compiler-backed analysis must
support unsaved buffers without rewriting user files or executing project code.
Do not parse human-facing terminal diagnostics as a long-term semantic API.

Protocol reference: [Language Server Protocol 3.17](https://microsoft.github.io/language-server-protocol/specifications/lsp/3.17/specification/).
