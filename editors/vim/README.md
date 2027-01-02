# Zinc for Vim and Neovim

Syntax highlighting, indentation and the Zinc Obsidian colors for `.zn` files.

Install for Neovim from the repository root:

```sh
mkdir -p ~/.local/share/nvim/site/pack/zinc/start
ln -s "$PWD/editors/vim" ~/.local/share/nvim/site/pack/zinc/start/zinc
```

For Vim, use `~/.vim/pack/zinc/start` instead. To use the Zinc Obsidian
colors, add `set termguicolors` and `colorscheme zinc-obsidian` to your config.
