if exists('b:did_indent') | finish | endif
let b:did_indent = 1
setlocal indentexpr=ZincIndent() indentkeys=!^F,o,O,0]
let b:undo_indent = 'setlocal indentexpr< indentkeys<'
if exists('*ZincIndent') | finish | endif

" A line ending in [ opens a block, and a line starting with ] closes one.
function ZincIndent()
  let prev = prevnonblank(v:lnum - 1)
  if prev == 0 | return 0 | endif
  let opens = getline(prev) =~# '^[^#]*\[\s*\%(#.*\)\=$'
  let closes = getline(v:lnum) =~# '^\s*\]'
  return indent(prev) + (opens - closes) * shiftwidth()
endfunction
