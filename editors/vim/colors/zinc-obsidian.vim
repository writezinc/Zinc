" Zinc Obsidian, ported from editors/vscode/themes. Needs termguicolors in a terminal.
hi clear
if exists('syntax_on') | syntax reset | endif
set background=dark
let g:colors_name = 'zinc-obsidian'
hi Normal guifg=#D7DCE2 guibg=#0B0D10
hi Cursor guifg=#0B0D10 guibg=#D7DCE2
hi CursorLine guibg=#10141A gui=NONE
hi LineNr guifg=#4E5661
hi CursorLineNr guifg=#9AA4B2 gui=NONE
hi Visual guibg=#273244
hi MatchParen guifg=#89DDFF guibg=#18212B gui=bold
hi StatusLine guifg=#9AA4B2 guibg=#141A22 gui=NONE
hi StatusLineNC guifg=#4E5661 guibg=#10141A gui=NONE
hi Pmenu guifg=#D7DCE2 guibg=#141A22
hi PmenuSel guifg=#D7DCE2 guibg=#273244 gui=NONE
hi NonText guifg=#242B34
hi Search guifg=#0B0D10 guibg=#FFCB6B
hi Error guifg=#0B0D10 guibg=#FF5370
hi Comment guifg=#5C6370 gui=italic
hi Statement guifg=#C792EA gui=NONE
hi PreProc guifg=#C792EA
hi Type guifg=#82AAFF gui=NONE
hi Function guifg=#7FDBCA gui=NONE
hi Identifier guifg=#89DDFF gui=NONE
hi String guifg=#ECC48D
hi Number guifg=#F78C6C
hi Constant guifg=#FF5370
hi Operator guifg=#89DDFF gui=NONE
hi Special guifg=#89DDFF
hi! link Float Number
hi! link Boolean Constant
hi! link StorageClass Statement
