#!/usr/bin/env node
'use strict';

// Editor-only structural analysis. This is not the compiler's type checker.
const MAX_FRAME = 8 * 1024 * 1024;
const MAX_TEXT = 2 * 1024 * 1024;
const fs = require('node:fs');
const path = require('node:path');
const {fileURLToPath, pathToFileURL} = require('node:url');
const {CompilerChecker} = require('./compiler.cjs');
const {resolvePackage} = require('./packages.cjs');
const {BUILTINS, BUILTIN_SIGNATURES} = require('./builtins.cjs');
const {precedenceIssues} = require('./precedence.cjs');
const {format, formatterPath} = require('./formatter.cjs');
const KEYWORDS = ['fn', 'pub', 'struct', 'enum', 'generic', 'extern', 'link', 'use', 'as', 'only', 'if', 'else',
  'while', 'loop', 'in', 'match', 'is', 'break', 'continue', 'int', 'long', 'f32', 'str', 'bool', 'float', 'char', 'bytes', 'ptr', 'arr',
  'true', 'false', 'null', 'add', 'sub', 'mul', 'div', 'mod', 'band', 'bor', 'bxor', 'shl', 'shr', 'ushr',
  'eq', 'ne', 'lt', 'le', 'gt', 'ge', 'and', 'or', 'not'];
const TYPE_KEYWORDS = ['int', 'long', 'f32', 'str', 'bool', 'float', 'char', 'bytes'];
const completionKind = symbol => ({12: 3, 13: 6, 10: 13, 22: 20})[symbol.kind] || 22;

// Bounded lexical type grammar, not imported-type validation or inference.
function globalType(type) {
  const parts = type.trim().split(/\s+/);
  if (parts.length > 33) return false;
  let index = 0;
  function parse(depth) {
    if (depth > 16) return false;
    const part = parts[index++];
    if (part === 'ptr') return parse(depth + 1);
    if (part === 'arr') return parse(depth + 1) && /^\d+$/.test(parts[index++] || '');
    return !!part && /^[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?$/.test(part) &&
      (!KEYWORDS.includes(part) || TYPE_KEYWORDS.includes(part));
  }
  return parse(0) && index === parts.length;
}

// The type of one element after indexing a pointer, array or string.
function elementType(type) {
  if (!type) return null;
  if (type === 'str' || type === 'bytes') return 'int';
  if (type.startsWith('ptr ')) return type.slice(4).trim();
  const array = /^arr\s+(.+)\s+\d+$/.exec(type);
  return array ? array[1].trim() : null;
}

function analyze(text) {
  const starts = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === '\n') starts.push(i + 1);
  function position(offset) {
    let lo = 0, hi = starts.length;
    while (lo + 1 < hi) {
      const mid = (lo + hi) >> 1;
      if (starts[mid] <= offset) lo = mid; else hi = mid;
    }
    return {line: lo, character: offset - starts[lo]};
  }
  function offset(pos) {
    if (!pos || !Number.isInteger(pos.line) || !Number.isInteger(pos.character) ||
        pos.line < 0 || pos.line >= starts.length || pos.character < 0) return null;
    const start = starts[pos.line];
    let end = pos.line + 1 < starts.length ? starts[pos.line + 1] - 1 : text.length;
    if (end > start && text[end - 1] === '\r') end--;
    return Math.min(start + pos.character, end);
  }
  const range = (start, end) => ({start: position(start), end: position(end)});
  const diagnostics = [], tokens = [], excluded = [], stack = [];
  const scopes = new Map(), closedScopes = new Map(), locals = [], functions = [];
  const rootCommas = [], binders = [];
  let fieldCount = 0;
  const error = (message, start, end) => {
    if (diagnostics.length < 100) diagnostics.push({range: range(start, end),
      severity: 1, source: 'zinc-lsp', code: 'syntax', message});
  };
  let i = 0;
  while (i < text.length) {
    const start = i, ch = text[i];
    if (/\s/.test(ch)) { i++; continue; }
    if (ch === '#') {
      while (i < text.length && text[i] !== '\n') i++;
      excluded.push([start, i]); continue;
    }
    if (ch === "'") {
      i++;
      let closed = false;
      while (i < text.length) {
        if (text[i] === '\\') { i = Math.min(i + 2, text.length); continue; }
        if (text[i++] === "'") { closed = true; break; }
      }
      excluded.push([start, i]);
      if (!closed) error('Unterminated string', start, start + 1);
      continue;
    }
    if (ch === '[') {
      const prefix = text.slice(Math.max(0, i - 64), i);
      const previousEnd = i - (prefix.match(/\s*$/)[0].length) - 1;
      const before = text.slice(Math.max(text.lastIndexOf('\n', i - 1) + 1, i - 512), i);
      const binder = /(?:^|[\s\]])loop\s+([A-Za-z_]\w*)\s+in\s+([A-Za-z_][\w.]*)\s*$/.exec(before) ||
        /(?:^|[\s\[\]])is\s+([A-Za-z_]\w*\.[A-Za-z_]\w*)\s+as\s+([A-Za-z_]\w*)\s*$/.exec(before);
      if (binder) binders.push({scope: i, match: binder, at: i - before.length + binder.index, loop: /^[\s\]]?loop\b/.test(binder[0])});
      const role = binder ? 'block' : /\b(if|while)\s*$/.test(prefix) ? 'condition' :
        /\belse\s*$/.test(prefix) || closedScopes.get(previousEnd)?.role === 'condition' ? 'block' : 'other';
      scopes.set(i, {start: i, end: text.length, parent: stack.at(-1), role, commas: []});
      stack.push(i++); continue;
    }
    if (ch === ']') {
      if (stack.length) {
        const scope = scopes.get(stack.pop()); scope.end = i; closedScopes.set(i, scope);
      } else error('Unexpected closing bracket', i, i + 1);
      i++; continue;
    }
    if (ch === ',') { (scopes.get(stack.at(-1))?.commas || rootCommas).push(i); i++; continue; }
    if (/[A-Za-z_]/.test(ch)) {
      i++;
      while (i < text.length && /[A-Za-z0-9_]/.test(text[i])) i++;
      tokens.push({value: text.slice(start, i), start, end: i, depth: stack.length, scope: stack.at(-1)});
      continue;
    }
    i++;
  }
  for (const start of stack) error('Unclosed opening bracket', start, start + 1);
  const symbols = [], imports = [];
  const tokenStarts = new Map(tokens.map(t => [t.start, t]));
  const explicitExports = tokens.some(t => t.value === 'pub' && t.depth === 0);
  for (let t = 0; t + 1 < tokens.length; t++) {
    const decl = tokens[t], name = tokens[t + 1];
    if (decl.depth !== 0 || !['fn', 'struct', 'enum'].includes(decl.value) || name.depth !== 0) continue;
    // Do not infer declarations across physical lines or arbitrary punctuation.
    if (!/^\s+$/.test(text.slice(decl.end, name.start)) ||
        position(decl.start).line !== position(name.start).line) continue;
    const lineEnd = text.indexOf('\n', name.end);
    const end = lineEnd < 0 ? text.length : lineEnd;
    const signature = text.slice(decl.start, Math.min(end, decl.start + 512)).trim();
    const previous = tokens[t - 1];
    const exported = previous?.value === 'pub' && previous.depth === 0 &&
      /^\s+$/.test(text.slice(previous.end, decl.start));
    const symbol = {name: name.value, kind: {fn: 12, struct: 23, enum: 10}[decl.value],
      range: range(decl.start, end), selectionRange: range(name.start, name.end), signature, exported};
    symbols.push(symbol);
    if (decl.value === 'enum') {
      const header = /^\s*\[/.exec(text.slice(name.end, name.end + 2048));
      const body = header && scopes.get(name.end + header[0].length - 1);
      symbol.members = [];
      if (!body) continue;
      body.role = 'struct';
      for (const token of tokens) {
        if (token.start > body.end || symbol.members.length >= 4096) break;
        if (token.scope !== body.start) continue;
        const payload = /^\s*\[\s*([^\[\]\n]*?)\s*\]/.exec(text.slice(token.end, token.end + 512));
        symbol.members.push({name: token.value, kind: 22, enumName: name.value, payload: payload ? payload[1] : null,
          selectionRange: range(token.start, token.end),
          signature: `${name.value}.${token.value}${payload ? ` [${payload[1]}]` : ''}`.slice(0, 512)});
      }
      continue;
    }
    if (decl.value === 'fn') {
      // generic T [int, float] fn name [...] declares name_int and name_float.
      const lineStart = starts[position(decl.start).line];
      const generic = /^\s*generic\s+([A-Za-z_]\w*)\s*\[([^\[\]]*)\]\s*$/.exec(text.slice(Math.max(lineStart, decl.start - 2048), decl.start));
      if (generic) {
        const types = generic[2].split(',').map(type => type.trim());
        if (types.length <= 64 && types.every(type => /^[A-Za-z_]\w*$/.test(type))) {
          symbol.generic = {parameter: generic[1], types};
          symbol.signature = `generic ${generic[1]} [${types.join(', ')}] ${symbol.signature}`.slice(0, 512);
        }
      }
    }
    if (decl.value === 'struct') {
      const header = /^\s*\[/.exec(text.slice(name.end, name.end + 2048));
      const body = header && scopes.get(name.end + header[0].length - 1);
      symbol.fields = [];
      if (!body) continue;
      body.role = 'struct';
      let cursor = body.start + 1;
      for (const entry of text.slice(cursor, body.end).split('\n')) {
        const match = entry.length <= 2048 && /^\s*(pub\s+)?([A-Za-z_][\w. \t]*?)\s+([A-Za-z_]\w*)\s*(?:#.*)?$/.exec(entry);
        if (match && globalType(match[2]) && tokenStarts.get(cursor + entry.search(/\S/))?.scope === body.start) {
          const at = cursor + entry.indexOf(match[3], match[0].indexOf(match[2]) + match[2].length);
          symbol.fields.push({name: match[3], kind: 8, declaredType: match[2].trim(),
            selectionRange: range(at, at + match[3].length), signature: `${match[2].trim()} ${match[3]}`.slice(0, 512),
            exported: !!match[1]});
          fieldCount++;
        }
        cursor += entry.length + 1;
        if (symbol.fields.length > 4096 || fieldCount > 8192) { symbol.fields = []; break; }
      }
    }
    if (decl.value === 'fn') {
      const header = /^\s*\[/.exec(text.slice(name.end, name.end + 2048));
      const params = header && scopes.get(name.end + header[0].length - 1);
      if (!params) continue;
      params.role = 'parameters';
      const tail = /^\s*(?:([A-Za-z_][\w. \t]*?)\s*)?\[/.exec(text.slice(params.end + 1, params.end + 2049));
      const body = tail && (!tail[1] || globalType(tail[1])) && scopes.get(params.end + tail[0].length);
      const parameters = text.slice(params.start + 1, params.end);
      if (parameters.length <= 2048 && tail && (!tail[1] || globalType(tail[1]))) {
        const entries = parameters.trim() ? parameters.split(',') : [];
        const labels = entries.map(entry => {
          const match = /^\s*([A-Za-z_][\w.\s]*?)\s+([A-Za-z_]\w*)\s*$/.exec(entry);
          return match && globalType(match[1]) ? `${match[1].trim().replace(/\s+/g, ' ')} ${match[2]}` : null;
        });
        const label = `fn ${name.value} [${labels.join(', ')}] ${tail[1]?.trim() || 'int'}`;
        if (labels.length <= 64 && labels.every(Boolean) && label.length <= 2048) {
          symbol.callSignature = {label, parameters: labels.map(label => ({label}))};
        }
      }
      if (!body || body.parent !== undefined) continue;
      body.role = 'block'; functions.push(body);
      if (parameters.length > 2048) continue;
      const entries = parameters.split(',');
      let cursor = params.start + 1;
      for (const entry of entries) {
        const match = /^\s*([A-Za-z_][\w.\s]*?)\s+([A-Za-z_]\w*)\s*$/.exec(entry);
        if (match && globalType(match[1]) && locals.length < 8192) {
          const at = cursor + entry.lastIndexOf(match[2]);
          locals.push({name: match[2], kind: 13, declaredType: match[1].trim(), signature: `${match[1].trim()} ${match[2]}`.slice(0, 512),
            selectionRange: range(at, at + match[2].length), start: body.start, end: body.end, declared: at});
        }
        cursor += entry.length + 1;
      }
    }
  }
  const topLevelStarts = new Set(tokens.filter(t => t.depth === 0).map(t => t.start));
  function insideFunction(at) {
    let lo = 0, hi = functions.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (functions[mid].start <= at) lo = mid + 1; else hi = mid;
    }
    return lo > 0 && at < functions[lo - 1].end;
  }
  for (let line = 0; line < starts.length; line++) {
    const start = starts[line], end = line + 1 < starts.length ? starts[line + 1] - 1 : text.length;
    // A declaration must start a physical line outside brackets/comments/strings.
    // Never inspect or evaluate its initializer, including multiline literals.
    const match = /^(\s*)(pub\s+)?([A-Za-z_][\w. \t]*?)\s+([A-Za-z_]\w*)\s*=(?!=)/.exec(text.slice(start, Math.min(end, start + 2048)));
    if (!match || !globalType(match[3])) continue;
    const nameStart = start + match[0].lastIndexOf(match[4], match[0].lastIndexOf('='));
    const declStart = start + match[1].length + (match[2]?.length || 0);
    if (!topLevelStarts.has(start + match[1].length)) {
      const scope = scopes.get(tokenStarts.get(declStart)?.scope);
      if (!match[2] && scope?.role === 'block' && insideFunction(scope.start) && locals.length < 8192) {
        locals.push({name: match[4], kind: 13, declaredType: match[3].trim(), selectionRange: range(nameStart, nameStart + match[4].length),
          signature: `${match[3].trim()} ${match[4]}`.slice(0, 512), start: scope.start, end: scope.end, declared: nameStart});
      }
      continue;
    }
    symbols.push({name: match[4], kind: 13, declaredType: match[3].trim(), range: range(declStart, end),
      selectionRange: range(nameStart, nameStart + match[4].length),
      signature: `${match[3].trim()} ${match[4]}`.slice(0, 512), exported: !!match[2]});
  }
  symbols.sort((a, b) => a.range.start.line - b.range.start.line || a.range.start.character - b.range.start.character);
  for (const {scope: open, match, at, loop} of binders) {
    const scope = scopes.get(open);
    if (locals.length >= 8192 || !insideFunction(open)) continue;
    const name = loop ? match[1] : match[2];
    const start = at + (loop ? match[0].indexOf(name, match[0].indexOf('loop') + 4) : match[0].lastIndexOf(name));
    const [owner, member] = match[1].split('.');
    const payload = loop ? null : symbols.find(s => s.kind === 10 && s.name === owner)?.members.find(m => m.name === member)?.payload;
    locals.push({name, kind: 13, declaredType: payload || undefined, elementOf: loop ? match[2] : undefined,
      signature: payload ? `${payload} ${name}` : name, selectionRange: range(start, start + name.length),
      start: scope.start, end: scope.end, declared: start});
  }
  const warnings = precedenceIssues(text, scopes, excluded).map(issue => ({issue, diagnostic: {
    range: range(issue.start, issue.end), severity: 2, source: 'zinc-lsp', code: 'precedence', message: issue.message}}));
  for (const {diagnostic} of warnings) if (diagnostics.length < 100) diagnostics.push(diagnostic);
  // name_Type calls one specialization of a generic function.
  function specialize(name) {
    for (const symbol of symbols) {
      if (!symbol.generic || !name.startsWith(symbol.name + '_')) continue;
      const type = name.slice(symbol.name.length + 1);
      if (!symbol.generic.types.includes(type)) continue;
      const whole = new RegExp(`\\b${symbol.generic.parameter}\\b`, 'g');
      const label = symbol.callSignature?.label.replace(`fn ${symbol.name} `, `fn ${name} `).replace(whole, type);
      return {...symbol, name, signature: label || symbol.signature, callSignature: symbol.callSignature && {label,
        parameters: symbol.callSignature.parameters.map(p => ({label: p.label.replace(whole, type)}))}};
    }
    return null;
  }
  const specializations = () => symbols.filter(s => s.generic).flatMap(s => s.generic.types.map(type => specialize(`${s.name}_${type}`)));
  // The names before an index: `nodes[0].next[1].x` gives nodes, .next for x.
  function indexedBase(start) {
    const chain = [];
    while (chain.length < 16 && text[start] === '.' && text[start - 1] === ']') {
      const scope = closedScopes.get(start - 1);
      if (!scope) return null;
      let begin = scope.start;
      while (begin > 0 && /[A-Za-z0-9_.]/.test(text[begin - 1])) begin--;
      const name = text.slice(begin, scope.start);
      if (!name) return null;
      chain.unshift(name);
      if (name[0] !== '.') return chain;
      start = begin;
    }
    return null;
  }
  const declarationNames = new Set(symbols.map(s => starts[s.selectionRange.start.line] + s.selectionRange.start.character));
  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index];
    if (token.depth !== 0 || token.value !== 'use') continue;
    const end = text.indexOf('\n', token.start);
    const line = text.slice(token.start, end < 0 ? text.length : end);
    const match = /^use\s+'([^'\r\n]+)'(?:\s+as\s+([A-Za-z_]\w*))?(?:\s+only\s+\[([^\]\r\n]*)\])?\s*(?:#.*)?$/.exec(line);
    if (!match) continue;
    let selection = null;
    if (match[3] !== undefined) {
      selection = [];
      let valid = true;
      for (const item of match[3].split(',')) {
        const selected = /^\s*([A-Za-z_]\w*)(?:\s+as\s+([A-Za-z_]\w*))?\s*$/.exec(item);
        if (!selected) { valid = false; break; }
        selection.push({original: selected[1], name: selected[2] || selected[1]});
      }
      if (!valid) continue;
    }
    const start = token.start + line.indexOf("'") + 1;
    const previous = tokens[index - 1];
    const reexport = previous?.value === 'pub' && previous.depth === 0 &&
      /^\s+$/.test(text.slice(previous.end, token.start));
    imports.push({spec: match[1], alias: match[2] || null, selection,
      reexport, start, end: start + match[1].length, range: range(start, start + match[1].length)});
  }
  function wordAt(pos) {
    const at = offset(pos);
    if (at === null || excluded.some(([a, b]) => at >= a && at < b)) return null;
    let start = at, end = at;
    while (start > 0 && /[A-Za-z0-9_.]/.test(text[start - 1])) start--;
    while (end < text.length && /[A-Za-z0-9_.]/.test(text[end])) end++;
    return {word: text.slice(start, end), prefix: text.slice(start, at), range: range(start, end)};
  }
  function importAt(pos) {
    const at = offset(pos);
    return at === null ? null : imports.find(item => at >= item.start && at <= item.end);
  }
  function visibleAt(pos) {
    const at = offset(pos);
    if (at === null) return [];
    const visible = new Map();
    for (const local of locals) {
      const own = local.selectionRange;
      const onDeclaration = pos.line === own.start.line && pos.character >= own.start.character && pos.character <= own.end.character;
      if (!onDeclaration && !(at > local.start && (at < local.end || at === text.length && local.end === text.length) && at >= local.declared)) continue;
      const previous = visible.get(local.name);
      if (!previous || local.start > previous.start || local.start === previous.start && local.declared > previous.declared) visible.set(local.name, local);
    }
    return [...visible.values()];
  }
  function callAt(pos, resolve) {
    const at = offset(pos);
    if (at === null || typeof resolve !== 'function' || at - starts[pos.line] > 4096 ||
        excluded.some(([a, b]) => text[a] === '#' && at >= a && at <= b)) return null;
    let inner = null;
    for (const scope of scopes.values()) {
      if (scope.start < at && at <= scope.end && (!inner || scope.start > inner.start)) inner = scope;
    }
    if (inner && ['parameters', 'struct'].includes(inner.role)) return null;
    const ancestors = new Set([undefined]);
    let scope = inner;
    for (let depth = 0; scope && depth < 64; depth++, scope = scopes.get(scope.parent)) ancestors.add(scope.start);
    if (scope) return null;
    const lineTokens = tokens.filter(t => t.start >= starts[pos.line] && t.end <= at);
    if (lineTokens.length > 256) return null;
    const candidates = [];
    for (let index = 0; index < lineTokens.length; index++) {
      const first = lineTokens[index];
      let last = first, name = first.value;
      while (index + 1 < lineTokens.length && text.slice(last.end, lineTokens[index + 1].start) === '.') {
        last = lineTokens[++index]; name += '.' + last.value;
      }
      if (!ancestors.has(first.scope) || name.length > 256 || /[\w.]/.test(text[first.start - 1] || '')) continue;
      if (declarationNames.has(first.start)) continue;
      const resolved = resolve(name);
      const following = /^\s*/.exec(text.slice(last.end, at))[0].length + last.end;
      if (resolved?.kind === 12 && resolved.callSignature) {
        if (!resolved.callSignature.parameters.length) {
          const marker = scopes.get(following);
          if (text[following] !== '[' || marker && at > marker.end) continue;
        }
        candidates.push({name, scope: first.scope, depth: first.depth, start: first.start, end: last.end});
      } else if ((!resolved || resolved.kind === 23) && following < at && /[A-Za-z_0-9'\[]/.test(text[following])) {
        // Unknown calls/constructors must not borrow an outer function's hint.
        candidates.push({blocked: true, scope: first.scope, depth: first.depth, start: first.start});
      }
    }
    const calls = candidates.filter(c => !c.blocked);
    const deepest = calls.reduce((depth, c) => Math.max(depth, c.depth), -1);
    const selected = calls.filter(c => c.depth === deepest);
    if (selected.length !== 1) return null; // Ungrouped nested calls need expression parsing.
    const call = selected[0];
    if (candidates.some(c => c.blocked && c.start > call.start && c.depth >= call.depth)) return null;
    for (let current = inner; current && current.start !== call.scope; current = scopes.get(current.parent)) {
      if (current.role === 'other' && current.commas.some(comma => comma < at)) return null;
    }
    const commas = call.scope === undefined ? rootCommas : scopes.get(call.scope)?.commas || [];
    const argument = commas.filter(comma => comma > call.end && comma < at).length;
    return {name: call.name, argument};
  }
  return {diagnostics, symbols, imports, explicitExports, wordAt, importAt, visibleAt, callAt,
    warnings, specialize, specializations, indexedBase, offset, range, length: text.length};
}

function filePath(uri) {
  try { return fileURLToPath(uri); } catch { return null; }
}

// No recursive scans or project execution. Resolve direct source/package imports
// inside initialized workspace roots, with small per-request I/O budgets.
function importedBindings(uri, analysis, documents, workspaceRoots, budget = {remaining: 8 * 1024 * 1024}) {
  const importer = filePath(uri);
  if (!importer) return {bindings: [], targets: new Map(), diagnostics: []};
  const roots = workspaceRoots.length ? workspaceRoots : [path.dirname(importer)];
  const within = candidate => roots.some(root => {
    const relative = path.relative(root, candidate);
    return relative === '' || (!relative.startsWith(`..${path.sep}`) && relative !== '..' && !path.isAbsolute(relative));
  });
  const bindings = [], targets = new Map(), cache = new Map(), metadata = new Map(), diagnostics = [];
  const loaded = new Set(), exportsCache = new Map();
  let edges = 0;
  const entry = [...documents.keys()].map(filePath).find(Boolean) || importer;
  function canonicalPath(candidate) {
    if (!within(candidate)) return null;
    let canonical = candidate;
    try { canonical = fs.realpathSync(candidate); } catch { /* An unsaved module need not exist yet. */ }
    if (!within(canonical)) return null;
    return canonical;
  }
  function readText(candidate, limit = MAX_TEXT) {
    const canonical = canonicalPath(candidate);
    if (!canonical) return null;
    let descriptor;
    try {
      descriptor = fs.openSync(canonical, fs.constants.O_RDONLY |
        (fs.constants.O_NONBLOCK || 0) | (fs.constants.O_NOFOLLOW || 0));
      const stat = fs.fstatSync(descriptor);
      if (!stat.isFile() || stat.size > limit || stat.size > budget.remaining) return null;
      const capacity = Math.min(stat.size + 1, budget.remaining);
      const bytes = Buffer.alloc(capacity);
      let size = 0;
      while (size < capacity) {
        const count = fs.readSync(descriptor, bytes, size, capacity - size, null);
        if (!count) break;
        size += count;
      }
      budget.remaining -= size;
      if (size !== stat.size) return null;
      return bytes.subarray(0, size).toString('utf8');
    } catch { return null; }
    finally { if (descriptor !== undefined) fs.closeSync(descriptor); }
  }
  function readMetadata(candidate, limit) {
    if (!metadata.has(candidate)) metadata.set(candidate, readText(candidate, limit));
    return metadata.get(candidate);
  }
  function load(candidate) {
    if (cache.has(candidate)) return cache.get(candidate);
    const canonical = canonicalPath(candidate);
    if (!canonical) return null;
    const targetUri = pathToFileURL(canonical).href;
    if (!loaded.has(targetUri) && loaded.size >= 64) return null;
    const overlay = documents.get(pathToFileURL(candidate).href) || documents.get(targetUri);
    let target;
    if (overlay) target = {uri: pathToFileURL(candidate).href, analysis: overlay.analysis};
    else {
      const text = readText(candidate);
      if (text === null || text.length > MAX_TEXT) return null;
      target = {uri: targetUri, analysis: analyze(text)};
    }
    cache.set(candidate, target);
    loaded.add(targetUri);
    return target;
  }
  function resolveTarget(from, item) {
    if (++edges > 256) return {error: 'Facade/import graph exceeds 256 edges'};
    const local = item.spec.startsWith('.') || item.spec.startsWith('/') || item.spec.endsWith('.zn');
    let candidates, failure;
    if (local) {
      const base = path.resolve(path.dirname(filePath(from)), item.spec);
      candidates = item.spec.endsWith('.zn') ? [base] :
        [base + '.zn', path.join(base, 'mod.zn'), path.join(base, 'index.zn')];
    } else {
      const resolved = resolvePackage(filePath(from), item.spec, entry, readMetadata);
      candidates = resolved.file ? [resolved.file] : [];
      failure = resolved.error;
    }
    let target = null;
    for (const candidate of candidates) { target = load(candidate); if (target) break; }
    return target ? {target} : {error: failure ||
      `Import unavailable (missing, outside workspace, or over read/module budget): ${item.spec}`};
  }
  const identity = symbol => `${symbol.uri}:${JSON.stringify(symbol.selectionRange)}`;
  function publicApi(target, active = new Set()) {
    if (active.has(target.uri)) return {error: 'Facade re-export cycle detected'};
    if (active.size >= 16) return {error: 'Facade re-export depth exceeds 16 modules'};
    if (exportsCache.has(target.uri)) return exportsCache.get(target.uri);
    const next = new Set(active); next.add(target.uri);
    const groups = new Map(), warnings = [];
    let count = 0;
    function add(symbol) {
      const values = groups.get(symbol.name) || new Map();
      if (!values.has(identity(symbol))) count++;
      values.set(identity(symbol), symbol); groups.set(symbol.name, values);
    }
    for (const symbol of target.analysis.symbols) {
      if (symbol.kind === 10 || symbol.generic) continue; // Local to the entry file.
      if (symbol.name.length > 256) return {error: 'Facade declaration names exceed the 256-character editor limit'};
      if (!target.analysis.explicitExports || symbol.exported) add({...symbol, uri: target.uri});
      if (count > 8192) return {error: 'Facade export count exceeds 8192 declarations'};
    }
    const reexports = target.analysis.imports.filter(item => item.reexport);
    if (reexports.length > 32) return {error: 'Facade exceeds 32 re-export clauses'};
    for (const item of reexports) {
      if (item.alias || item.selection === null) return {error: 'pub use requires only [names] and cannot have a module alias'};
      if (item.selection.length > 4096) return {error: 'Facade selection exceeds 4096 names'};
      const resolved = resolveTarget(target.uri, item);
      if (resolved.error) return {error: `Facade ${resolved.error}`};
      const child = publicApi(resolved.target, next);
      if (child.error) return child;
      warnings.push(...child.warnings.slice(0, 16));
      const available = new Map(child.symbols.map(symbol => [symbol.name, symbol]));
      for (const selected of item.selection) {
        if (selected.name.length > 256 || selected.original.length > 256) return {error: 'Facade selection names exceed the 256-character editor limit'};
        if (child.ambiguous.has(selected.original)) return {error: `Ambiguous facade export: ${selected.original}`};
        const symbol = available.get(selected.original);
        if (!symbol) return {error: `Facade selects an unavailable/private export: ${selected.original}`};
        add({...symbol, name: selected.name});
        if (count > 8192) return {error: 'Facade export count exceeds 8192 declarations'};
      }
    }
    const symbols = [], ambiguous = new Set();
    for (const [name, values] of groups) {
      if (values.size === 1) symbols.push([...values.values()][0]);
      else { ambiguous.add(name); if (warnings.length < 16) warnings.push(`Ambiguous facade export: ${name}`); }
    }
    const result = {symbols, ambiguous, warnings: warnings.slice(0, 16)};
    exportsCache.set(target.uri, result);
    return result;
  }
  function warn(item, message, code = 'facade') {
    if (diagnostics.length < 64) diagnostics.push({range: item.range, severity: 2, source: 'zinc-lsp', code,
      message: message.length > 4000 ? message.slice(0, 4000) + '…' : message});
  }
  for (const item of analysis.imports.slice(0, 32)) {
    if (item.alias?.length > 256 || item.selection?.some(s => s.name.length > 256 || s.original.length > 256)) {
      warn(item, 'Import names exceed the 256-character editor limit'); continue;
    }
    if (item.reexport && (item.alias || item.selection === null)) {
      warn(item, 'pub use requires only [names] and cannot have a module alias'); continue;
    }
    const resolved = resolveTarget(uri, item);
    if (resolved.error) { warn(item, resolved.error, 'import'); continue; }
    const target = resolved.target;
    targets.set(item, target.uri);
    const api = publicApi(target, new Set([uri]));
    if (api.error) { warn(item, api.error); continue; }
    if (api.warnings.length) warn(item, api.warnings.join('; '));
    if (item.selection?.length > 4096) { warn(item, 'Import selection exceeds 4096 names'); continue; }
    const selectedNames = new Map();
    if (item.selection) {
      const available = new Set(api.symbols.map(s => s.name));
      for (const selected of item.selection) {
        if (!available.has(selected.original)) warn(item, `Selected export is private, unavailable or ambiguous: ${selected.original}`);
        const names = selectedNames.get(selected.original) || [];
        names.push(selected); selectedNames.set(selected.original, names);
      }
    }
    const additions = [];
    for (const symbol of api.symbols) {
      const names = item.selection === null ? [{name: symbol.name}] : selectedNames.get(symbol.name) || [];
      for (const selected of names) {
        const add = name => additions.push({...symbol, name});
        if (item.alias) add(`${item.alias}.${selected.name}`);
        if (item.selection !== null || symbol.kind === 12 || symbol.kind === 13) add(selected.name);
      }
    }
    if (bindings.length + additions.length > 8192) { warn(item, 'Import binding count exceeds 8192 declarations'); continue; }
    bindings.push(...additions);
  }
  const typeCache = new Map();
  function fieldsFor(variable) {
    const owner = variable.uri || uri;
    // Pointers to structs use the same field syntax as struct values.
    const type = variable.declaredType?.replace(/^ptr\s+/, '');
    if (!type || !/^[A-Za-z_]\w*(?:\.[A-Za-z_]\w*)?$/.test(type)) return [];
    const key = `${owner}:${type}`;
    if (typeCache.has(key)) return typeCache.get(key);
    const context = owner === uri ? {uri, analysis} : load(filePath(owner));
    if (!context) return [];
    let candidates = context.analysis.symbols.filter(s => s.name === type);
    if (candidates.length) candidates = candidates.map(s => ({...s, uri: owner}));
    else if (owner === uri) candidates = bindings.filter(s => s.name === type);
    else {
      candidates = [];
      for (const item of context.analysis.imports.slice(0, 32)) {
        if (item.reexport && (item.alias || item.selection === null) || item.selection?.length > 4096) continue;
        const selected = item.selection === null ? null : item.selection.filter(s =>
          s.name === type || item.alias && `${item.alias}.${s.name}` === type);
        if (selected ? !selected.length : !item.alias || !type.startsWith(`${item.alias}.`)) continue;
        const resolved = resolveTarget(owner, item);
        if (!resolved.target) continue;
        const api = publicApi(resolved.target, new Set([owner]));
        if (api.error) continue;
        for (const s of api.symbols) {
          if (selected ? selected.some(n => n.original === s.name) : `${item.alias}.${s.name}` === type) candidates.push(s);
        }
      }
    }
    const unique = new Map(candidates.map(s => [identity(s), s]));
    let result = [];
    if (unique.size === 1) {
      const structure = [...unique.values()][0];
      if (structure.kind === 23) {
        const context = structure.uri === uri ? {analysis} : load(filePath(structure.uri));
        const fields = structure.fields || [], groups = new Map();
        for (const field of fields) {
          const entries = groups.get(field.name) || [];
          entries.push({...field, uri: structure.uri}); groups.set(field.name, entries);
        }
        if (context) result = [...groups.values()].filter(entries => entries.length === 1).map(entries => entries[0])
          .filter(field => structure.uri === uri || !context.analysis.explicitExports || field.exported);
      }
    }
    typeCache.set(key, result);
    return result;
  }
  return {bindings, targets, diagnostics, fieldsFor};
}

function serve() {
  let buffer = Buffer.alloc(0), length = null, initialized = false, shutdown = false;
  const documents = new Map();
  let workspaceRoots = [];
  let checker = null, formatter = null;
  const send = value => {
    const body = Buffer.from(JSON.stringify(value));
    process.stdout.write(`Content-Length: ${body.length}\r\n\r\n`);
    process.stdout.write(body);
  };
  const fail = (id, code, message) => send({jsonrpc: '2.0', id, error: {code, message}});
  const publish = (uri, version, diagnostics) => send({jsonrpc: '2.0',
    method: 'textDocument/publishDiagnostics', params: {uri, version, diagnostics}});
  function refreshImports(focusedUri) {
    const budget = {remaining: 8 * 1024 * 1024};
    const ordered = [...documents].sort(([a], [b]) => a === b ? 0 : a === focusedUri ? -1 : b === focusedUri ? 1 : 0);
    for (const [index, [openUri, document]] of ordered.entries()) {
      document.importDiagnostics = index < 64 ?
        importedBindings(openUri, document.analysis, documents, workspaceRoots, budget).diagnostics :
        [{range: {start: {line: 0, character: 0}, end: {line: 0, character: 0}},
          severity: 2, source: 'zinc-lsp', code: 'import-limit', message: 'Import analysis is limited to 64 open buffers'}];
      publish(openUri, document.version, [...document.analysis.diagnostics, ...document.importDiagnostics]);
    }
  }
  function refreshCheck(uri) {
    if (!checker?.path) return;
    checker.cancel();
    if (!documents.has(uri)) uri = [...documents.keys()].find(candidate => filePath(candidate));
    if (!uri) return;
    // When an open dependency changes, recheck an open importer rather than
    // treating the dependency as a standalone entry. No workspace scan needed.
    const visited = new Set();
    while (!visited.has(uri) && visited.size < 64) {
      visited.add(uri);
      const target = filePath(uri);
      let parent = null;
      for (const [candidate, source] of [...documents].slice(0, 64)) {
        if (candidate === uri || visited.has(candidate)) continue;
        const importer = filePath(candidate);
        if (!importer || !target) continue;
        for (const item of source.analysis.imports.slice(0, 32)) {
          if (!item.spec.startsWith('./') && !item.spec.startsWith('../')) continue;
          const base = path.resolve(path.dirname(importer), item.spec);
          const paths = item.spec.endsWith('.zn') ? [base] :
            [base + '.zn', path.join(base, 'mod.zn'), path.join(base, 'index.zn')];
          const selected = paths.find(p => documents.has(pathToFileURL(p).href) || fs.existsSync(p));
          if (selected === target) { parent = candidate; break; }
        }
        if (parent) break;
      }
      if (!parent) break;
      uri = parent;
    }
    const document = documents.get(uri), snapshots = new Map(documents);
    checker.schedule(uri, document, () => !shutdown && snapshots.size === documents.size &&
      [...snapshots].every(([openUri, source]) => documents.get(openUri) === source), snapshots);
  }
  function handle(message) {
    if (!message || message.jsonrpc !== '2.0' || typeof message.method !== 'string') {
      fail(null, -32600, 'Invalid request'); return;
    }
    const request = Object.hasOwn(message, 'id');
    const id = message.id;
    if (request && !(typeof id === 'string' || Number.isInteger(id))) {
      fail(null, -32600, 'Invalid request id'); return;
    }
    const reply = result => { if (request) send({jsonrpc: '2.0', id, result}); };
    const invalid = () => { if (request) fail(id, -32602, 'Invalid parameters'); };
    const p = message.params || {};
    if (message.method === 'exit') { checker?.cancel(); process.exit(shutdown ? 0 : 1); }
    if (shutdown) { if (request) fail(id, -32600, 'Server has shut down'); return; }
    if (message.method === 'initialize') {
      if (initialized) { if (request) fail(id, -32600, 'Already initialized'); return; }
      initialized = true;
      checker = new CompilerChecker(p.initializationOptions,
        publish, message => send({jsonrpc: '2.0', method: 'window/logMessage', params: {type: 2, message}}));
      formatter = formatterPath(p.initializationOptions);
      const rootUris = Array.isArray(p.workspaceFolders) ? p.workspaceFolders.map(f => f?.uri) : [p.rootUri];
      workspaceRoots = rootUris.map(filePath).filter(Boolean).map(root => {
        try { return fs.realpathSync(root); } catch { return path.resolve(root); }
      });
      reply({capabilities: {positionEncoding: 'utf-16', textDocumentSync: {openClose: true, change: 1, save: {includeText: false}},
        documentSymbolProvider: true, hoverProvider: true, definitionProvider: true,
        signatureHelpProvider: {triggerCharacters: [' ', ',', '[']}, codeActionProvider: {codeActionKinds: ['quickfix']},
        documentFormattingProvider: !!formatter,
        completionProvider: {resolveProvider: false, triggerCharacters: ['.']}},
      serverInfo: {name: 'zinc-lsp', version: '0.1.0'}}); return;
    }
    if (!initialized) { if (request) fail(id, -32002, 'Server not initialized'); return; }
    if (message.method === 'shutdown') { checker?.cancel(); shutdown = true; reply(null); return; }
    if (['initialized', '$/cancelRequest', '$/setTrace'].includes(message.method)) return;
    const uri = p.textDocument?.uri;
    if (message.method === 'textDocument/didClose') {
      if (typeof uri !== 'string') { invalid(); return; }
      documents.delete(uri); refreshImports(); refreshCheck(uri); publish(uri, undefined, []); return;
    }
    if (message.method === 'textDocument/didSave') {
      const document = documents.get(uri);
      if (!document) { invalid(); return; }
      refreshImports(uri);
      refreshCheck(uri); return;
    }
    if (['textDocument/didOpen', 'textDocument/didChange'].includes(message.method)) {
      const version = p.textDocument?.version;
      const old = documents.get(uri);
      const open = message.method === 'textDocument/didOpen';
      const text = open ? p.textDocument?.text : p.contentChanges?.[0]?.text;
      if (typeof uri !== 'string' || typeof text !== 'string' || !Number.isInteger(version) ||
          (!open && (!old || !Array.isArray(p.contentChanges) || p.contentChanges.length !== 1 ||
            p.contentChanges[0].range !== undefined))) { invalid(); return; }
      if (old && version <= old.version) return;
      if (text.length > MAX_TEXT) {
        const analysis = analyze('');
        analysis.diagnostics = [{range: {start: {line: 0, character: 0}, end: {line: 0, character: 0}},
          severity: 2, source: 'zinc-lsp', message: 'Document exceeds the 2 Mi UTF-16 code unit analysis limit'}];
        // Keep the open identity so a later compiler check cannot silently use
        // stale disk content for this excluded, oversized buffer.
        documents.set(uri, {version, text, analysis});
        refreshImports(uri); refreshCheck(uri);
        return;
      }
      const analysis = analyze(text);
      documents.set(uri, {version, text, analysis});
      refreshImports(uri); refreshCheck(uri); return;
    }
    const supported = ['textDocument/documentSymbol', 'textDocument/hover',
      'textDocument/definition', 'textDocument/completion', 'textDocument/signatureHelp',
      'textDocument/codeAction', ...(formatter ? ['textDocument/formatting'] : [])];
    if (!supported.includes(message.method)) { if (request) fail(id, -32601, 'Method not found'); return; }
    const document = documents.get(uri);
    if (!document) { invalid(); return; }
    const analysis = document.analysis;
    if (message.method === 'textDocument/documentSymbol') {
      reply(analysis.symbols.map(({signature, exported, declaredType, fields, members, generic, callSignature, ...symbol}) => symbol)); return;
    }
    if (message.method === 'textDocument/formatting') {
      const {text, version} = document;
      format(formatter, text, (error, result) => {
        if (error) { fail(id, -32803, error.message); return; }
        if (documents.get(uri)?.version !== version) { fail(id, -32801, 'The document changed while formatting'); return; }
        reply(result === text ? [] : [{range: analysis.range(0, text.length), newText: result}]);
      });
      return;
    }
    if (message.method === 'textDocument/codeAction') {
      const from = analysis.offset(p.range?.start), to = analysis.offset(p.range?.end);
      if (from === null || to === null) { invalid(); return; }
      const wrap = (title, start, end, diagnostic, isPreferred) => ({title, kind: 'quickfix', diagnostics: [diagnostic], isPreferred,
        edit: {changes: {[uri]: [{range: analysis.range(start, start), newText: '['}, {range: analysis.range(end, end), newText: ']'}]}}});
      reply(analysis.warnings.filter(({issue}) => issue.start <= to && issue.end >= from).flatMap(({issue, diagnostic}) => [
        wrap('Use the whole expression as the index', issue.start, issue.end, diagnostic, true),
        wrap('Keep the current meaning and add brackets', issue.callStart, issue.callEnd, diagnostic, false)])); return;
    }
    const imported = importedBindings(uri, analysis, documents, workspaceRoots);
    if (message.method === 'textDocument/definition') {
      const item = analysis.importAt(p.position), targetUri = imported.targets.get(item);
      if (targetUri) {
        reply({uri: targetUri, range: {start: {line: 0, character: 0}, end: {line: 0, character: 0}}}); return;
      }
    }
    const scoped = analysis.visibleAt(p.position);
    const one = candidates => {
      const unique = new Map(candidates.map(s => [`${s.uri}:${JSON.stringify(s.selectionRange)}`, s]));
      return unique.size === 1 ? [...unique.values()][0] : null;
    };
    function valueNamed(name) {
      const own = scoped.filter(s => s.name === name);
      const top = analysis.symbols.filter(s => s.name === name);
      if (own.length || top.length) return one((own.length ? own : top).map(s => ({...s, uri})));
      const specialized = analysis.specialize(name);
      if (specialized) return {...specialized, uri};
      if (name.includes('.') && scoped.concat(analysis.symbols).some(s => s.name === name.split('.')[0])) return null;
      return one(imported.bindings.filter(s => s.name === name));
    }
    if (message.method === 'textDocument/signatureHelp') {
      const callable = name => {
        const value = valueNamed(name);
        if (value) return value;
        const root = name.split('.')[0];
        if (scoped.concat(analysis.symbols).some(s => s.name === root) || analysis.imports.some(item => item.alias === root)) return null;
        return Object.hasOwn(BUILTIN_SIGNATURES, name) ? BUILTIN_SIGNATURES[name] : null;
      };
      const call = analysis.callAt(p.position, callable), fn = call && callable(call.name);
      const signature = fn?.kind === 12 && fn.callSignature;
      if (!signature || call.argument >= Math.max(1, signature.parameters.length)) { reply(null); return; }
      reply({signatures: [signature], activeSignature: 0, activeParameter: call.argument}); return;
    }
    // Loop variables take the element type of the value they walk over.
    function typed(value, depth = 0) {
      if (!value?.elementOf || depth > 8) return value;
      const source = typed(valueNamed(value.elementOf), depth + 1) || memberValue(value.elementOf);
      const type = elementType(source?.declaredType);
      return type ? {...value, uri: source.uri, declaredType: type, signature: `${type} ${value.name}`, own: uri} : value;
    }
    function memberValue(expression) {
      const at = expression.lastIndexOf('.');
      if (at < 0) return null;
      return one(memberFields(expression.slice(0, at)).fields.filter(s => s.name === expression.slice(at + 1)));
    }
    const word = analysis.wordAt(p.position);
    if (!word) { reply(message.method === 'textDocument/completion' ? [] : null); return; }
    function memberFields(expression) {
      const parts = expression.split('.');
      if (!imported.fieldsFor) return {handled: false, fields: []};
      if (parts.length > 16) return {handled: true, fields: []};
      for (let length = parts.length; length > 0; length--) {
        let value = typed(valueNamed(parts.slice(0, length).join('.')));
        if (!value || value.kind !== 13) continue;
        for (const name of parts.slice(length)) value = value && one(imported.fieldsFor(value).filter(s => s.name === name));
        return {handled: true, fields: value ? imported.fieldsFor(value) : []};
      }
      return {handled: false, fields: []};
    }
    // Fields after an index: nodes[0].next
    const wordStart = analysis.offset(word.range.start);
    const chain = word.word[0] === '.' ? analysis.indexedBase(wordStart) : null;
    if (chain) {
      let value = null;
      for (const [index, part] of chain.entries()) {
        const names = index ? part.slice(1).split('.') : null;
        if (index) for (const name of names) value = value && one(imported.fieldsFor(value).filter(s => s.name === name));
        else value = typed(valueNamed(part)) || memberValue(part);
        const type = elementType(value?.declaredType);
        value = type ? {uri: value.uri, declaredType: type} : null;
      }
      const at = p.position.character - word.range.start.character, completing = message.method === 'textDocument/completion';
      const end = completing ? at : (word.word.indexOf('.', Math.max(at, 1)) + word.word.length + 1) % (word.word.length + 1);
      const path = word.word.slice(1, end).split('.'), last = path.pop();
      for (const name of path) value = value && one(imported.fieldsFor(value).filter(s => s.name === name));
      const fields = value ? imported.fieldsFor(value) : [];
      if (completing) { reply(fields.map(s => ({label: s.name, kind: 5, detail: s.signature}))); return; }
      const field = one(fields.filter(s => s.name === last));
      const character = word.range.start.character + end - last.length;
      if (message.method === 'textDocument/definition') reply(field ? {uri: field.uri, range: field.selectionRange} : null);
      else reply(field ? {contents: {kind: 'plaintext', value: field.signature},
        range: {start: {...word.range.start, character}, end: {...word.range.start, character: character + last.length}}} : null);
      return;
    }
    // Enum members: Status.Ready
    const enumDot = word.word.indexOf('.');
    if (enumDot > 0) {
      const owner = valueNamed(word.word.slice(0, enumDot));
      if (owner?.kind === 10) {
        const cursor = p.position.character - word.range.start.character;
        if (message.method === 'textDocument/completion') {
          if (cursor > enumDot) {
            const prefix = owner.name + '.';
            reply(owner.members.map(m => ({label: m.name, filterText: prefix + m.name, kind: 20, detail: m.signature,
              textEdit: {range: word.range, newText: prefix + m.name}}))); return;
          }
        } else {
          const target = cursor <= enumDot ? owner : one(owner.members.filter(m => m.name === word.word.slice(enumDot + 1)));
          const start = word.range.start.character + (target === owner ? 0 : enumDot + 1);
          if (message.method === 'textDocument/definition') reply(target ? {uri: owner.uri, range: target.selectionRange} : null);
          else reply(target ? {contents: {kind: 'plaintext', value: target.signature},
            range: {start: {...word.range.start, character: start}, end: {...word.range.start, character: start + target.name.length}}} : null);
          return;
        }
      }
    }
    if (message.method !== 'textDocument/completion') {
      const nextDot = word.word.indexOf('.', p.position.character - word.range.start.character);
      if (nextDot >= 0) {
        const candidate = word.word.slice(0, nextDot), parentDot = candidate.lastIndexOf('.');
        if (valueNamed(candidate)?.kind === 13 || parentDot >= 0 && memberFields(candidate.slice(0, parentDot)).handled) {
          word.word = candidate;
          word.range.end = {...word.range.start, character: word.range.start.character + candidate.length};
        }
      }
    }
    const memberWord = message.method === 'textDocument/completion' ? word.prefix : word.word;
    const dot = memberWord.lastIndexOf('.');
    if (dot >= 0) {
      const members = memberFields(memberWord.slice(0, dot));
      if (members.handled) {
        const prefix = memberWord.slice(0, dot + 1);
        const field = one(members.fields.filter(s => s.name === memberWord.slice(dot + 1)));
        if (message.method === 'textDocument/definition') reply(field ? {uri: field.uri, range: field.selectionRange} : null);
        else if (message.method === 'textDocument/hover') reply(field ? {contents: {kind: 'plaintext', value: field.signature},
          range: {start: {...word.range.start, character: word.range.start.character + dot + 1}, end: word.range.end}} : null);
        else reply(members.fields.map(s => ({label: s.name, filterText: prefix + s.name, kind: 5, detail: s.signature,
          textEdit: {range: word.range, newText: prefix + s.name}})));
        return;
      }
    }
    const variables = scoped.filter(s => s.name === word.word);
    const local = variables.length ? variables : analysis.symbols.filter(s => s.name === word.word);
    const shadowedNamespace = word.word.includes('.') && scoped.some(s => s.name === word.word.split('.')[0]);
    const matching = local.length ? local.map(s => ({...s, uri})) : shadowedNamespace ? [] : imported.bindings.filter(s => s.name === word.word);
    const unique = new Map(matching.map(s => [`${s.uri}:${JSON.stringify(s.selectionRange)}`, s]));
    const symbol = unique.size === 1 ? typed([...unique.values()][0]) : !unique.size && !shadowedNamespace ? valueNamed(word.word) : null;
    if (message.method === 'textDocument/definition') {
      reply(symbol ? {uri: symbol.own || symbol.uri, range: symbol.selectionRange} : null); return;
    }
    if (message.method === 'textDocument/hover') {
      const value = symbol?.signature || (!shadowedNamespace && Object.hasOwn(BUILTINS, word.word) ? BUILTINS[word.word] : null);
      reply(value ? {contents: {kind: 'plaintext', value}, range: word.range} : null); return;
    }
    const items = new Map();
    if (word.prefix.includes('.')) {
      const namespace = word.prefix.slice(0, word.prefix.indexOf('.') + 1);
      if (word.prefix.indexOf('.', namespace.length) >= 0) { reply([]); return; }
      if (scoped.some(s => s.name === namespace.slice(0, -1))) { reply([]); return; }
      const names = new Map();
      for (const s of imported.bindings.filter(s => s.name.startsWith(namespace))) {
        const candidates = names.get(s.name) || new Map();
        candidates.set(`${s.uri}:${JSON.stringify(s.selectionRange)}`, s);
        names.set(s.name, candidates);
      }
      for (const [name, candidates] of names) {
        if (candidates.size !== 1) continue;
        const s = [...candidates.values()][0];
        const label = name.slice(namespace.length);
        items.set(label, {label, filterText: name, kind: completionKind(s), detail: s.signature,
          textEdit: {range: word.range, newText: name}});
      }
      for (const [name, detail] of Object.entries(BUILTINS)) {
        if (name.startsWith(namespace)) items.set(name, {label: name.slice(namespace.length), filterText: name, kind: 3,
          detail, textEdit: {range: word.range, newText: name}});
      }
      reply([...items.values()]); return;
    }
    for (const label of KEYWORDS) items.set(label, {label, kind: 14});
    for (const [label, detail] of Object.entries(BUILTINS)) items.set(label, {label, kind: 3, detail});
    const importedNames = new Map();
    for (const s of imported.bindings) {
      if (s.name.includes('.')) continue;
      const candidates = importedNames.get(s.name) || new Map();
      candidates.set(`${s.uri}:${JSON.stringify(s.selectionRange)}`, s);
      importedNames.set(s.name, candidates);
    }
    for (const [name, candidates] of importedNames) {
      if (candidates.size !== 1) continue;
      const s = [...candidates.values()][0];
      items.set(name, {label: name, kind: completionKind(s), detail: s.signature});
    }
    for (const s of analysis.symbols) items.set(s.name, {label: s.name,
      kind: completionKind(s), detail: s.signature});
    for (const s of analysis.specializations()) items.set(s.name, {label: s.name, kind: 3, detail: s.signature});
    for (const s of scoped) items.set(s.name, {label: s.name, kind: 6, detail: typed(s).signature});
    reply([...items.values()]);
  }
  process.stdin.on('data', chunk => {
    buffer = Buffer.concat([buffer, chunk]);
    while (true) {
      if (length === null) {
        const end = buffer.indexOf('\r\n\r\n');
        if (end < 0) { if (buffer.length > 8192) process.exit(1); return; }
        if (end > 8192) process.exit(1);
        const headers = buffer.subarray(0, end).toString('ascii').split('\r\n');
        const sizes = headers.filter(h => /^Content-Length:/i.test(h));
        if (sizes.length !== 1 || !/^Content-Length:\s*\d+\s*$/i.test(sizes[0])) process.exit(1);
        length = Number(sizes[0].split(':')[1]);
        if (!Number.isSafeInteger(length) || length > MAX_FRAME) process.exit(1);
        buffer = buffer.subarray(end + 4);
      }
      if (buffer.length < length) return;
      const body = buffer.subarray(0, length);
      buffer = buffer.subarray(length); length = null;
      let message;
      try { message = JSON.parse(body.toString('utf8')); }
      catch { fail(null, -32700, 'Parse error'); continue; }
      handle(message);
    }
  });
  process.stdin.on('end', () => { checker?.cancel(); process.exit(shutdown ? 0 : 1); });
  process.stdout.on('error', () => process.exit(1));
}

module.exports = {analyze};
if (require.main === module) serve();
