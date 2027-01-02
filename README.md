<div align="center">
  <img src="docs/assets/zinc-crystal.png" alt="Zinc crystal" width="220">
  <h1>The Zinc Programming Language</h1>
  <p><a href="#install">Install</a> · <a href="docs/LANGUAGE.md">Language</a> · <a href="examples/">Examples</a> · <a href="docs/EDITORS.md">Editors</a> · <a href="docs/ARCHITECTURE.md">Compiler</a> · <a href="CONTRIBUTING.md">Contributing</a></p>
</div>

Zinc is an experimental programming language that compiles to native programs.
Its compiler is written in Zinc.

```zn
int total = 10 add 20

if [total gt 20] [
    io.print 'hello from Zinc'
]
```

## Key features

- **Self-hosted:** the [compiler](docs/SELF_HOSTING.md) builds itself from a trusted seed.
- **Native programs:** it lowers to LLVM IR and uses Clang. There is also an
  experimental [x86-64 backend](docs/ARCHITECTURE.md) of its own.
- **Linux and Windows** on x86-64.
- **WebAssembly:** [experimental](docs/WASM.md) support.
- **Readable syntax:** square brackets for blocks, and word operators such as
  `add`, `eq` and `and`.
- **Light memory management:** strings a loop does not keep are
  [freed after each turn](docs/LANGUAGE.md#temp-blocks), with nothing to write
  and no garbage collector.
- **Packages:** [local and Git dependencies](docs/PACKAGES.md) with offline builds.
- **Editor support:** a [language server](docs/LSP.md), a Tree-sitter grammar and
  a [VS Code extension](editors/vscode/README.md).

## Install

On Linux x86-64 with Clang 15 or newer installed:

```sh
curl -fsSL https://raw.githubusercontent.com/writezinc/Zinc/main/install.sh | sh
```

This puts Zinc in `~/.zinc` and a `zinc` command in `~/.local/bin`. `zinc run`
also needs Bubblewrap.

On Windows x86-64, run this in PowerShell:

```powershell
irm https://raw.githubusercontent.com/writezinc/Zinc/main/install.ps1 | iex
```

Windows needs Clang and LLD from [MSYS2](https://www.msys2.org); the installer
shows the command if they are missing. `zinc run` is not available on Windows yet.

## Build from source

You also need GNU Make 4.3 or newer. `make test` needs more tools; see
[Building Zinc](docs/BUILDING.md).

```sh
git clone https://github.com/writezinc/Zinc.git
cd Zinc
make compiler
./bin/zinc examples/hello.zn -o hello
./hello
```

For Windows, the native x86-64 backends, self-hosting and linker options, see
[Building Zinc](docs/BUILDING.md).

## Built with Zinc

### [Black hole simulation](examples/black-hole/README.md)

<img src="screenshots/black-hole.jpg" alt="Black hole rendered by a Zinc program" width="720">

### [Meadow](examples/meadow/README.md)

<img src="screenshots/meadow.jpg" alt="A meadow rendered by a Zinc program" width="720">

### [Doom-format engine](examples/doom/README.md)

<img src="examples/doom/screenshot.png" alt="The Zinc Doom-format engine running Freedoom" width="720">

## Status

Zinc is experimental. The language, packages and backends can change between
commits.

## Repository guide

- `compiler/` contains the Zinc compiler and its backends.
- `runtime/` contains the native runtime, and `bootstrap/` holds the trusted seed.
- `packages/` contains libraries. [RVE](https://github.com/writezinc/rve), the UI toolkit, and the
  [Discord client](https://github.com/writezinc/zinc-discord) have their own repositories.
- `examples/` contains runnable programs, including a [black hole simulation](examples/black-hole/README.md), a [realistic meadow](examples/meadow/README.md) and a [Doom-format engine](examples/doom/README.md) that plays Freedoom and original level files.
- `editors/` contains Zinc editor support, `tests/` contains regression tests, and `docs/` contains the developer reference.

GitHub does not currently recognize Zinc as a language. The repository marks `.zn` files as text until support is available.

## Documentation

- [Building from source](docs/BUILDING.md)
- [Language syntax and semantics](docs/LANGUAGE.md)
- [Module imports and exports](docs/MODULES.md)
- [Packages and offline builds](docs/PACKAGES.md)
- [Editor setup](docs/EDITORS.md)
- [VS Code and VSCodium support](editors/vscode/README.md)
- [Vim and Neovim support](editors/vim/README.md)
- [Language server status](docs/LSP.md)
- [Compiler architecture](docs/ARCHITECTURE.md)
- [Self-hosting and bootstrap](docs/SELF_HOSTING.md)
- [Performance options](docs/PERFORMANCE.md)
- [Runnable examples](examples/)

## Contributing

Bug reports and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md)
first, and report security problems as described in [SECURITY.md](SECURITY.md).

## License

Zinc is available under the [MIT License](LICENSE). Bundled third-party files
keep their own licenses, listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
