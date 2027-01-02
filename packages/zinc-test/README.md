# zinc-test

A small unit-testing library for Zinc.

This package ships with Zinc: `zinc add zinc-test`, then `zinc install`.

```zn
use 'zinc-test' as t

fn add_two [int a, int b] int [ = a add b ]
fn greet [str name] str [ = str.concat 'hi ', name ]

fn main [] int [
    ptr t.Suite s = t.suite 'math'
    t.eq_int s, 'adds', [add_two 1, 2], 3
    t.group s, 'text'
    t.eq_str s, 'greets', [greet 'zinc'], 'hi zinc'
    t.contains s, 'mentions zinc', [greet 'zinc'], 'zinc'
    = t.finish s
]
```

Failures print the check name and the difference:

```
FAIL  text: greets
      expected 'hi zinc', got 'hello zinc'
math: 2 passed, 1 failed
```

- `ok`, `not_ok`: boolean checks.
- `eq_int`, `ne_int`, `eq_str`, `ne_str`, `contains`: comparisons.
- `fail s, name, detail`: record a failure from your own logic.
- `group s, name` prefixes later check names; `verbose s, true` also prints passes.
- `finish` prints the summary, frees the suite and returns 0, or 1 if anything failed.
  Return it from `main` so the program's exit code reports the result.

Wrap a call in brackets when it is not the last argument, e.g.
`t.eq_str s, 'name', [cli.value p, 'name'], 'zinc'`; otherwise the call takes
the remaining arguments as its own.

See `tests/packages/unit-tests` for real tests of `zinc-cli` and `zinc-json`.
Run `sh tests/test_package.sh`.
