# zinc-cli

An experimental, pure Zinc command-line argument parser.

This package ships with Zinc: `zinc add zinc-cli`, then `zinc install`.

```zn
use 'zinc-cli' as cli

fn main [int argc, ptr str argv] int [
    ptr cli.Parser p = cli.new_parser 'greet', 'Greets someone.'
    cli.flag p, 'loud', 'l', 'shout the greeting'
    cli.option p, 'times', 't', 'N', 'how many greetings', '1'
    cli.positional p, 'name', 'who to greet'
    if [not cli.parse_args p, argc, argv] [
        str message = cli.error p
        io.print 'error: [message]'
        = 2
    ]
    str name = cli.arg p, 0
    str times = cli.value p, 'times'
    cli.close p
    = 0
]
```

- `flag p, long, short, help`: a boolean switch (`--loud`, `-l`).
- `option p, long, short, meta, help, default`: takes a value (`--times 3`,
  `--times=3`, `-t 3`). `value` returns the default when it is absent.
- `positional p, name, help`: a required positional argument. Extra
  positionals are accepted, and `--` treats everything after it as positional.
- `parse_args` returns `false` and sets `error` for unknown options, missing
  values or arguments, repeated options, and values given to flags.
- `has`, `value`, `arg_count`, `arg`, `help` and `close` read the results.

Pass `''` as `short` when there is no short form. `--help` is not added
automatically. Combined short flags (`-abc`) are rejected. Limits: 64 options,
64 positionals, 256 arguments. Values are strings; convert numbers yourself.

See `examples/packages/cli-demo`. Run `sh tests/cli_package.sh`.
