" Vim syntax file for Zinc (.zn). Follows editors/vscode/syntaxes.
if exists('b:current_syntax') | finish | endif

syn keyword zincConditional if else match is
syn keyword zincRepeat while loop in
syn keyword zincKeyword return break continue struct enum generic extern link
syn match zincKeyword "\<temp\>\ze\s*\["
syn keyword zincKeyword fn nextgroup=zincFunction skipwhite
syn keyword zincInclude use only
syn keyword zincModifier pub
syn keyword zincType int float bool char str bytes ptr arr long f32
syn keyword zincOperator add sub mul div mod eq ne gt lt ge le and or not as band bor bxor shl shr ushr
syn keyword zincBoolean true false
syn keyword zincNull null

syn match zincFunction /\<[A-Za-z_]\w*\>/ contained
syn match zincBuiltin /\<\%(io\|fs\|path\|process\|bytes\|str\|int\|float\|sys\)\.[A-Za-z_]\w*/
syn match zincNumber /\<\%(0x\x\+\|0b[01]\+\|\d\+\)\>/
syn match zincFloat /\<\d\+\.\d\+\%([eE][+-]\=\d\+\)\=\>/
syn match zincAssign /=/

syn match zincEscape /\\[nrt'\\\[]/ contained
syn match zincInterpolation /\[[A-Za-z_][A-Za-z0-9_.]*\]/ contained
syn region zincString start=/'/ skip=/\\./ end=/'/ oneline contains=zincEscape,zincInterpolation
syn keyword zincTodo TODO FIXME NOTE contained
syn match zincComment /#.*$/ contains=zincTodo,@Spell

hi def link zincConditional Conditional
hi def link zincRepeat Repeat
hi def link zincKeyword Keyword
hi def link zincInclude Include
hi def link zincModifier StorageClass
hi def link zincType Type
hi def link zincOperator Operator
hi def link zincAssign Operator
hi def link zincBoolean Boolean
hi def link zincNull Constant
hi def link zincFunction Function
hi def link zincBuiltin Function
hi def link zincNumber Number
hi def link zincFloat Float
hi def link zincString String
hi def link zincEscape SpecialChar
hi def link zincInterpolation Identifier
hi def link zincTodo Todo
hi def link zincComment Comment

let b:current_syntax = 'zinc'
