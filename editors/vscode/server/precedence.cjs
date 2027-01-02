'use strict';
// Call arguments bind tighter than operators, so `str.at text, i sub 1` reads
// index i and then subtracts 1 from the byte. Only str.at and bytes.at are
// checked: their result and their last argument are both integers, so the
// compiler accepts either reading. Subtracting a character code of 10 or more
// is a common way to read digits and is not reported.
const CALL = /(?<![\w.])(str|bytes)\.at[ \t]+/g;
const TAIL = /^[ \t]*,[ \t]*(-?[A-Za-z_0-9][\w.]*)[ \t]+(add|sub|mul|div|mod|shl|shr|ushr|band|bor|bxor)[ \t]+/;
const OPERAND = /^[A-Za-z_0-9][\w.]*/;

function precedenceIssues(text, scopes, excluded) {
  const issues = [];
  const starts = excluded.map(item => item[0]);
  const hidden = at => {
    let lo = 0, hi = starts.length;
    while (lo < hi) { const mid = (lo + hi) >> 1; if (starts[mid] <= at) lo = mid + 1; else hi = mid; }
    return lo > 0 && at < excluded[lo - 1][1];
  };
  // End of a name, string or group, with any indexes and fields after it.
  function operandEnd(at) {
    let end = at;
    if (text[at] === '[') { const scope = scopes.get(at); if (!scope || scope.end >= text.length) return -1; end = scope.end + 1; }
    else if (text[at] === "'") { const string = excluded.find(item => item[0] === at); if (!string) return -1; end = string[1]; }
    else { const name = OPERAND.exec(text.slice(at, at + 512)); if (!name) return -1; end = at + name[0].length; }
    while (text[end] === '[' || text[end] === '.') {
      if (text[end] === '.') { const name = /^\.[A-Za-z_]\w*/.exec(text.slice(end, end + 512)); if (!name) break; end += name[0].length; }
      else { const scope = scopes.get(end); if (!scope || scope.end >= text.length) return -1; end = scope.end + 1; }
    }
    return end;
  }
  for (const match of text.matchAll(CALL)) {
    if (issues.length >= 50) break;
    if (hidden(match.index)) continue;
    const first = operandEnd(match.index + match[0].length);
    if (first < 0) continue;
    const tail = TAIL.exec(text.slice(first, first + 1024));
    if (!tail) continue;
    const at = first + tail[0].length, end = operandEnd(at);
    if (end < 0) continue;
    const right = text.slice(at, end);
    if (/^\d+$/.test(right) && Number(right) >= 10) continue;
    const index = first + tail[0].indexOf(tail[1], tail[0].indexOf(',') + 1);
    const call = text.slice(match.index, index + tail[1].length);
    issues.push({start: index, end, callStart: match.index, callEnd: index + tail[1].length,
      message: `This reads as [${call}] ${tail[2]} ${right}. ` +
        `To use ${tail[1]} ${tail[2]} ${right} as the index, write [${tail[1]} ${tail[2]} ${right}].`});
  }
  return issues;
}
module.exports = {precedenceIssues};
