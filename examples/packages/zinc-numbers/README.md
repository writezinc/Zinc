# zinc-numbers

A small example Zinc package with integer helpers: `abs`, `max`, and `clamp`.

## Use it

Add it to `zinc.toml`:

```toml
[dependencies]
zinc-numbers = { git = "https://github.com/actualdev-here/zinc-numbers", tag = "v0.1.0", version = "^0.1.0" }
```

Then install and import it:

```sh
zinc install
```

```zn
use 'zinc-numbers' as numbers

fn main [] int [
    io.print numbers.clamp 12, 0, 10
    = 0
]
```

This package is also used by the sibling `numbers-demo` example in the Zinc
repository.
