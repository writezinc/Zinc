# Modules

Zinc supports source-file imports with `use './path.zn'`, aliases, and package
imports resolved from the project's `zinc.toml`. Relative paths are anchored to
the importing file. For local imports, `.zn` may be omitted: `use './math'`
resolves in order to `math.zn`, `math/mod.zn`, then `math/index.zn`.
Dependencies load before
their importer; repeated imports are skipped, and missing files and import
cycles are diagnosed with the involved path chain.

Aliases qualify functions, struct types, and globals (`math.add`,
`geometry.Point`, `geometry.origin.x`). Functions, structs, and globals use
file-specific internal symbols, so different modules can define the same names
and callers can select them through distinct aliases. This includes the entry
file: a module sees its own names and the ones it imports, never the entry
file's.

`pub` marks an exported declaration: `pub fn`, `pub struct`, or a public global
such as `pub int value = 1`. In a module with any top-level `pub` declaration,
only explicitly public names are available. Functions and globals can also be
looked up unqualified when unique; struct types are referenced through their
module alias unless explicitly selected. For a smaller unqualified scope, use
`only [...]` with public functions, globals, and struct types:

```zn
use './math.zn' only [add, Point, origin]
use './math.zn' as math only [add, Point]
use './math.zn' only [add as sum, Point as Coordinate]
```

A missing or private selected name is an error. Plain imports retain the
compatibility behavior for unqualified functions and globals. When an alias is
combined with `only`, the same selection also limits qualified access through
that alias. Modules with no top-level `pub` declarations retain legacy
visibility for compatibility. Unqualified lookup of a name exported by
multiple imported modules is diagnosed as ambiguous, and the message names
them; aliases avoid that collision.

An alias belongs to the file that wrote it: two files may use the same `as`
name for different modules. (A file may also use another file's alias while
that alias means one module everywhere, as older programs do.)

When some file imports a module without `as`, its names win over those of
modules that every file imports with `as`. The standard library and generic
modules add no unqualified names when imported with `as`, so `binary.skip`
does not clash with your own `skip`. Fields are private by default on an explicitly exported struct; use
`pub` on a field to expose it. Callers cannot construct a struct that contains
private fields, so a module can keep its representation behind public
constructors.

Renamed selective imports such as `use './math.zn' only [add as sum]` bind the
new name in the current scope. With a module alias, the renamed name is
available through that alias, as in `use './math.zn' as math only [add as sum]`
followed by `math.sum [1]`.
Selected type renames also work in function parameters and return types, not
just local declarations:

```zn
use './math.zn' only [Point as Coordinate]

fn x [Coordinate point] int [
    = point.x
]
```

Repeated imports of the same path under the same alias combine their `only`
selections, so a module's API can be imported in smaller groups.

A module can expose a facade with `pub use './internal.zn' only [name]`.
Selected public functions, globals, and types become part of the importing
module's API and are available through that module's alias. Facades can rename
exports to keep internal names private and present a stable public API:

```zn
pub use './internal.zn' only [add as sum, Point as Coordinate]
```

Selective imports and qualified access resolve the same public API. A facade's
private helper or private type with the same name as a re-export does not
replace that re-export for callers.
Inside a defining module, its own struct names take precedence over imported
or re-exported names when resolving parameters, return types and local types.

If two facade imports export different functions, types, or globals under the
same public name, Zinc reports a duplicate facade export instead of silently
choosing one.

## Direction

1. **Stable file identity and diagnostics.** Relative imports are normalized,
   cycle-checked, and reported against the originating file.
2. **Namespaces and exports.** Alias calls, types, globals, and global field
   access are implemented. Explicit exports are enforced, while legacy modules
   remain compatible. Duplicate declarations within a module and ambiguous
   unqualified imported names are errors.
3. **Selective imports.** `only [...]` imports selected public functions,
   globals, and types without bringing sibling names into unqualified scope.
4. **Facade exports.** `pub use ... only [...]` re-exports a deliberate part of
   another module's public API.

The compiler must never depend on the process working directory for a relative
import: paths are anchored to the importing source file. Package dependency
resolution and installation are documented separately in [Packages](PACKAGES.md).

## Implementation constraints

The compiler prescans declarations from concatenated source before lowering
functions. The module loader records source identity so declarations are
namespaced consistently during lookup and lowering. Tests cover relative
imports, cycles, missing files, same-named declarations, export privacy,
ambiguous names, and calls through aliases.
