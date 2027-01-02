# zinc-fmt

A Zinc source formatter, written in Zinc. Build it with `make formatter`, then:

```sh
zinc fmt src/main.zn             # rewrite files in place
zinc fmt --check src/*.zn        # list unformatted files; exit 1 if any
zinc fmt --stdout src/main.zn    # print the result instead of writing it
```

Rules:

- Indent four spaces per open `[` block. A line starting with `]` lines up with
  the line that opened that block; several brackets opened on one line indent once.
- `else [ if ...` chains stay flat, like `else if`.
- One space after commas and none before them.
- Strip trailing whitespace, collapse runs of blank lines into one, and drop
  leading and trailing blank lines.

Brackets and commas inside strings and `#` comments are ignored. Lines that
start or end inside a multi-line string keep their original spacing. Long lines
are not wrapped and spacing around operators is not changed.

Run `make fmt-package-check` to test it.
