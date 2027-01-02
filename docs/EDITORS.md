# Editor setup

Every editor uses the same language server, started with `zinc lsp`. It needs
Node.js 18 or newer. See [what it supports](LSP.md). Replace `/path/to/Zinc`
below with your checkout. These steps are for Linux.

For highlighting, Neovim and Helix use
[tree-sitter-zinc](https://github.com/writezinc/tree-sitter-zinc).

## VS Code and VSCodium

Install the [extension](../editors/vscode/README.md). It includes the server and
highlighting. To use the server from your checkout instead, set
**Zinc: Zinc Path** to `/path/to/Zinc/bin/zinc` and reload the window.

## Neovim

Needs Neovim 0.11 or newer. Tested with 0.13.0.

Build the parser with the
[Tree-sitter CLI](https://github.com/tree-sitter/tree-sitter):

```sh
git clone https://github.com/writezinc/tree-sitter-zinc.git
cd tree-sitter-zinc
mkdir -p ~/.config/nvim/parser ~/.config/nvim/queries/zinc
tree-sitter build -o ~/.config/nvim/parser/zinc.so
cp queries/highlights.scm ~/.config/nvim/queries/zinc/
```

Add to `init.lua`:

```lua
vim.filetype.add({ extension = { zn = 'zinc' } })
vim.api.nvim_create_autocmd('FileType', {
  pattern = 'zinc',
  callback = function() vim.treesitter.start() end,
})
vim.lsp.config('zinc', {
  cmd = { '/path/to/Zinc/bin/zinc', 'lsp' },
  filetypes = { 'zinc' },
  root_markers = { 'zinc.toml', '.git' },
})
vim.lsp.enable('zinc')
```

## Helix

Tested with 25.07.1. Add to `~/.config/helix/languages.toml`:

```toml
[[language]]
name = "zinc"
scope = "source.zinc"
file-types = ["zn"]
roots = ["zinc.toml"]
comment-token = "#"
indent = { tab-width = 4, unit = "    " }
language-servers = ["zinc"]

[language-server.zinc]
command = "/path/to/Zinc/bin/zinc"
args = ["lsp"]

[[grammar]]
name = "zinc"
source = { git = "https://github.com/writezinc/tree-sitter-zinc", rev = "main" }
```

Then build the grammar and add the highlighting rules:

```sh
mkdir -p ~/.config/helix/runtime/grammars ~/.config/helix/runtime/queries/zinc
hx --grammar fetch
hx --grammar build
curl -o ~/.config/helix/runtime/queries/zinc/highlights.scm \
  https://raw.githubusercontent.com/writezinc/tree-sitter-zinc/main/queries/helix/highlights.scm
hx --health zinc
```

## Other editors

Point any LSP client at `/path/to/Zinc/bin/zinc` with the argument `lsp`, for
files ending in `.zn`. Sublime Text and JetBrains IDEs can try the
[TextMate grammar](../editors/vscode/syntaxes/zinc.tmLanguage.json) for colors.
These have not been tested.
