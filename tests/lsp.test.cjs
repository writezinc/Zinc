'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const {spawn} = require('node:child_process');
const path = require('node:path');
const {analyze} = require('../editors/vscode/server/server.cjs');
const server = path.resolve(__dirname, '../editors/vscode/server/server.cjs');
const {bytePosition, compilerDiagnostics, CompilerChecker} = require('../editors/vscode/server/compiler.cjs');
const {manifest} = require('../editors/vscode/server/packages.cjs');

test('package navigation parser accepts only the documented one-line manifest subset', () => {
  const parsed = manifest('[package]\nname = "app"\nentry = "src/main.zn"\n[dependencies]\nmath = { path = "../math", version = "^0.1.0" } # note\n');
  assert.equal(parsed.dependencies.get('math').path, '../math');
  assert.equal(manifest('[package]\nname = "a"\nname = "b"'), null);
  assert.equal(manifest('[dependencies]\nmath = { path = "../a", path = "../b" }'), null);
  assert.equal(manifest('[dependencies]\nmath = {\n path = "../a"\n}'), null);
});

test('compiler byte ranges convert into UTF-16, and malformed schema is rejected', () => {
  assert.deepEqual(bytePosition('Ж😀x', 0, 6), {line: 0, character: 3});
  assert.deepEqual(bytePosition('Ж😀x', 0, 3), {line: 0, character: 1});
  assert.equal(bytePosition('x', 9, 0), null);
  const result = {version: 1, ok: false, diagnostics: [{file: '/tmp/main.zn', line: 0,
    byteStart: 2, byteEnd: 6, severity: 1, message: 'bad value'}]};
  assert.deepEqual(compilerDiagnostics(result, '/tmp/main.zn', 'Ж😀x')[0].range,
    {start: {line: 0, character: 1}, end: {line: 0, character: 3}});
  assert.throws(() => compilerDiagnostics({...result, version: 9}, '/tmp/main.zn', 'x'));
  assert.throws(() => compilerDiagnostics({...result, ok: true}, '/tmp/main.zn', 'x'));
  const warning = {...result.diagnostics[0], severity: 2};
  const warnings = {version: 1, ok: true, diagnostics: [warning]};
  assert.equal(compilerDiagnostics(warnings, '/tmp/main.zn', 'Ж😀x')[0].severity, 2);
  assert.throws(() => compilerDiagnostics({...warnings, ok: false}, '/tmp/main.zn', 'Ж😀x'));
  assert.equal(new CompilerChecker({trusted: false, compilerPath: '/tmp/tool'}).path, null);
  assert.equal(new CompilerChecker({trusted: true, compilerPath: './tool'}).path, null);
});

test('missing compiler reports an integration failure, not a fake type error', {timeout: 5000}, async () => {
  let checker, temp;
  const fs = require('node:fs');
  const messages = [];
  const finished = new Promise(resolve => {
    checker = new CompilerChecker({trusted: true, compilerPath: '/nonexistent/zinc-test-compiler'},
      () => assert.fail('failed tool invocation must not publish type diagnostics'), message => {
        temp = checker.job.temp; messages.push(message); resolve();
      });
  });
  checker.schedule('file:///tmp/main.zn', {version: 1, text: 'fn main [] int [ = 0 ]',
    analysis: {diagnostics: []}}, () => true);
  await finished;
  assert.match(messages[0], /diagnostics unavailable/);
  assert.equal(checker.job, null);
  assert.equal(fs.existsSync(temp), false, 'failed check removes its private snapshot');
});

test('oversized snapshot sets are rejected rather than partially checked', {timeout: 5000}, async () => {
  for (const [count, text, expected] of [[65, '', /Snapshot exceeds 64 files or 16 MiB/],
    [9, 'x'.repeat(2 * 1024 * 1024), /Snapshot exceeds 64 files or 16 MiB/],
    [1, 'x'.repeat(2 * 1024 * 1024 + 1), /Snapshot file exceeds the editor analysis limit/]]) {
    const sources = new Map(Array.from({length: count}, (_, i) => [`file:///tmp/budget-${i}.zn`,
      {version: 1, text, analysis: {diagnostics: []}}]));
    let checker;
    const failure = new Promise(resolve => {
      checker = new CompilerChecker({trusted: true, compilerPath: '/nonexistent/zinc-budget-test'},
        () => assert.fail('partial snapshot must not publish compiler diagnostics'), resolve);
    });
    const [uri, document] = sources.entries().next().value;
    checker.schedule(uri, document, () => true, sources);
    assert.match(await failure, expected);
    assert.equal(checker.job, null);
  }
});

test('structural diagnostics ignore strings/comments and preserve UTF-16 positions', () => {
  assert.deepEqual(analyze("# [ ignored\nfn main [] int [\n io.print '[text]'\n = 0\n]\n").diagnostics, []);
  const diagnostics = analyze("'😀' ]\r\n[").diagnostics;
  assert.equal(diagnostics.length, 2);
  assert.deepEqual(diagnostics[0].range.start, {line: 0, character: 5});
  assert.deepEqual(diagnostics[1].range.start, {line: 1, character: 0});
  assert.equal(analyze("io.print 'unfinished").diagnostics[0].message, 'Unterminated string');
  assert.equal(analyze("'escaped \\' quote'").diagnostics.length, 0);
});

test('only top-level declarations become symbols', () => {
  const a = analyze("# fn fake []\npub struct Value [pub int n]\nfn main [] int [\n str text = 'fn hidden []'\n = 0\n]\n");
  assert.deepEqual(a.symbols.map(s => s.name), ['Value', 'main']);
  assert.deepEqual(a.symbols.map(s => s.kind), [23, 12]);
  assert.equal(a.wordAt({line: 0, character: 4}), null);
  assert.equal(a.wordAt({line: 3, character: 17}), null);
  assert.equal(a.wordAt({line: -1, character: 0}), null);
});

test('globals index lexical types but never initializer declarations or local fields', () => {
  const a = analyze("pub int count = 10\nptr int address = 0\narr int 4 values = [1, 2, 3, 4]\ngeometry.Point origin = [1, 2]\nstr text = '\npub int fake = 4\n'\n# int comment = 1\nfn main [] int [\n int local = 2\n = local\n]\nstruct Point [\n pub int field\n]\ncall int bogus = 3\narr inferred = []\n");
  assert.deepEqual(a.symbols.map(s => s.name), ['count', 'address', 'values', 'origin', 'text', 'main', 'Point']);
  assert.deepEqual(a.symbols.slice(0, 5).map(s => s.kind), [13, 13, 13, 13, 13]);
  assert.equal(a.symbols[0].signature, 'int count');
  assert.equal(a.symbols[0].exported, true);
  assert.equal(a.symbols[1].exported, false);
  assert.deepEqual(a.symbols[0].selectionRange.start, {line: 0, character: 8});
});

test('global navigation honors facade renames, visibility, ambiguity and unsaved origins', async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-globals-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  function put(name, text) {
    const file = path.join(root, name); fs.writeFileSync(file, text); return pathToFileURL(file).href;
  }
  const source = 'pub int count = 10\nint secret = 99\npub ptr int address = 0\n';
  const origin = put('source.zn', source);
  put('middle.zn', "pub use './source' only [count as total, address]\n");
  put('api.zn', "pub use './middle' only [total as number, address]\n");
  put('other.zn', 'int number = 20\n');
  put('private.zn', "pub use './source' only [secret]\n");
  const uri = pathToFileURL(path.join(root, 'main.zn')).href, s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0); await s.read(m => m.id === 0);
  let version = 0, id = 0;
  async function edit(text) {
    const first = ++version === 1;
    s.send(first ? 'textDocument/didOpen' : 'textDocument/didChange', first ?
      {textDocument: {uri, version, languageId: 'zinc', text}} : {textDocument: {uri, version}, contentChanges: [{text}]});
    return (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === version)).params.diagnostics;
  }
  async function query(method, line, character) {
    s.send(`textDocument/${method}`, {textDocument: {uri}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  assert.deepEqual(await edit("use './api' as api\napi.number\nnumber\napi.\n"), []);
  assert.deepEqual(await query('definition', 1, 6), {uri: origin,
    range: {start: {line: 0, character: 8}, end: {line: 0, character: 13}}});
  assert.equal((await query('definition', 2, 3)).uri, origin);
  assert.equal((await query('hover', 1, 6)).contents.value, 'int count');
  const completion = await query('completion', 3, 4);
  assert.deepEqual(completion.map(x => x.label).sort(), ['address', 'number']);
  assert.ok(completion.every(x => x.kind === 6));
  assert.ok((await query('completion', 2, 2)).some(x => x.label === 'number' && x.kind === 6));
  s.send('textDocument/didOpen', {textDocument: {uri: origin, version: 1, languageId: 'zinc', text: '# unsaved\n' + source}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === origin);
  assert.equal((await query('definition', 1, 6)).range.start.line, 1);
  s.send('textDocument/didClose', {textDocument: {uri: origin}});
  assert.equal((await query('definition', 1, 6)).range.start.line, 0);
  await edit("use './source' only [count as selected]\nselected\ncount\n");
  assert.equal((await query('definition', 1, 4)).uri, origin);
  assert.equal(await query('definition', 2, 3), null);
  await edit("use './api' as api\nuse './other' as other\nnumber\napi.number\n");
  assert.equal(await query('definition', 2, 3), null);
  assert.equal((await query('definition', 3, 6)).uri, origin);
  await edit("use './api' as api\nint number = 0\nnumber\n");
  assert.equal((await query('definition', 2, 3)).uri, uri);
  assert.equal((await query('documentSymbol', 0, 0))[0].kind, 13);
  const warnings = await edit("use './private' as api\napi.secret\n");
  assert.ok(warnings.some(d => d.message.includes('unavailable/private')));
  assert.equal(await query('definition', 1, 6), null);
});

test('lexical locals and parameters stay inside function/block boundaries', () => {
  const text = "int count = 1\nfn run [int count, ptr int data] int [\n count\n int local = 2\n if [true] [\n  str inner = 'value'\n  inner\n ]\n local\n]\nfn other [] int [\n count\n]\nstruct Record [\n int field\n]\n";
  const a = analyze(text);
  const names = (line, character = 1) => a.visibleAt({line, character}).map(s => s.name);
  assert.deepEqual(names(2), ['count', 'data']);
  assert.deepEqual(names(6), ['count', 'data', 'local', 'inner']);
  assert.deepEqual(names(8), ['count', 'data', 'local']);
  assert.deepEqual(names(11), []);
  assert.deepEqual(names(14), []);
  assert.deepEqual(a.visibleAt({line: 2, character: 2})[0].selectionRange.start, {line: 1, character: 12});
  assert.deepEqual(names(1, 13), ['count'], 'parameter declarations navigate to themselves');
  assert.deepEqual(a.symbols.map(s => s.name), ['count', 'run', 'other', 'Record']);
  const nested = analyze('fn main [] int [\n while [true] [\n int value = 1\n value\n ]\n value\n]\n');
  assert.deepEqual(nested.visibleAt({line: 3, character: 2}).map(s => s.name), ['value']);
  assert.deepEqual(nested.visibleAt({line: 5, character: 2}), []);
  const alternatives = analyze("fn main [] int [\n if [true] [\n int yes = 1\n ] else [\n int no = 2\n no\n ]\n arr int 2 items = [\n int fake = 1\n ]\n items\n");
  assert.deepEqual(alternatives.visibleAt({line: 5, character: 2}).map(s => s.name), ['no']);
  assert.deepEqual(alternatives.visibleAt({line: 10, character: 2}).map(s => s.name), ['items']);
  assert.deepEqual(alternatives.visibleAt({line: 11, character: 0}).map(s => s.name), ['items'],
    'unfinished function bodies retain completion at EOF while typing');
});

test('local definition/hover/completion override globals and imports without leaking scopes', async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-locals-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  const depFile = path.join(root, 'dep.zn'), depUri = pathToFileURL(depFile).href;
  fs.writeFileSync(depFile, 'pub int count = 5\n');
  const uri = pathToFileURL(path.join(root, 'main.zn')).href;
  const text = "use './dep' as dep\nfn run [int count] int [\n count\n before\n str before = 'text'\n if [true] [\n  int inner = 1\n  inner\n ]\n inner\n before\n = count\n]\nfn other [] int [\n count\n = 0\n]\n";
  const s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0); await s.read(m => m.id === 0);
  s.send('textDocument/didOpen', {textDocument: {uri, version: 1, languageId: 'zinc', text}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri);
  let id = 0;
  async function query(method, line, character) {
    s.send(`textDocument/${method}`, {textDocument: {uri}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  let def = await query('definition', 2, 3);
  assert.equal(def.uri, uri); assert.deepEqual(def.range.start, {line: 1, character: 12});
  assert.equal((await query('hover', 2, 3)).contents.value, 'int count');
  assert.equal(await query('definition', 3, 3), null);
  assert.equal((await query('definition', 10, 3)).range.start.line, 4);
  assert.equal((await query('definition', 7, 3)).range.start.line, 6);
  assert.equal(await query('definition', 9, 3), null);
  assert.equal((await query('definition', 14, 3)).uri, depUri);
  const inside = await query('completion', 7, 3), outside = await query('completion', 9, 3);
  assert.ok(inside.some(s => s.label === 'inner' && s.kind === 6));
  assert.ok(!outside.some(s => s.label === 'inner'));
  assert.ok(outside.some(s => s.label === 'before' && s.detail === 'str before'));
  assert.ok(!(await query('completion', 3, 3)).some(s => s.label === 'before'));
  assert.deepEqual((await query('documentSymbol', 0, 0)).map(s => s.name), ['run', 'other']);
  const changed = "use './dep' as dep\nfn run [int dep] int [\n dep.count\n dep.\n = 0\n]\n";
  s.send('textDocument/didChange', {textDocument: {uri, version: 2}, contentChanges: [{text: changed}]});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === 2);
  assert.equal(await query('definition', 2, 6), null);
  assert.equal(await query('hover', 2, 6), null);
  assert.deepEqual(await query('completion', 3, 5), []);
});

test('struct fields retain declared types, visibility and precise source locations', () => {
  const a = analyze('pub struct Point [\n pub int x # coordinate\n str secret\n pub arr int 2 values\n]\nstruct Inline [pub ptr int address]\n');
  const fields = a.symbols[0].fields;
  assert.deepEqual(fields.map(f => [f.name, f.declaredType, f.exported]),
    [['x', 'int', true], ['secret', 'str', false], ['values', 'arr int 2', true]]);
  assert.deepEqual(fields[0].selectionRange.start, {line: 1, character: 9});
  assert.equal(a.symbols[1].fields[0].name, 'address');
  const duplicate = analyze('struct Bad [\n int x\n int x\n]\n');
  assert.equal(duplicate.symbols[0].fields.length, 2, 'resolver must not guess between duplicate fields');
});

test('struct member navigation follows types, facades and globals without exposing private fields', async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-fields-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  function put(name, text) {
    const file = path.join(root, name); fs.writeFileSync(file, text); return pathToFileURL(file).href;
  }
  const source = 'pub struct Point [\n pub int x\n str secret\n pub Inner nested\n]\nstruct Inner [\n pub int y\n int hidden\n]\npub Point origin = [1, \'s\', [2, 3]]\n';
  const origin = put('impl.zn', source);
  put('api.zn', "pub use './impl' only [Point as Position, origin as center]\n");
  const carrier = put('carrier.zn', "use './api' as api\npub api.Position current = [1, 's', [2, 3]]\n");
  put('legacy.zn', 'struct Old [int value]\nOld item = [1]\n');
  put('other.zn', 'pub struct Position [pub int wrong]\n');
  const uri = pathToFileURL(path.join(root, 'main.zn')).href, s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0); await s.read(m => m.id === 0);
  let version = 0, id = 0;
  async function edit(text) {
    const first = ++version === 1;
    s.send(first ? 'textDocument/didOpen' : 'textDocument/didChange', first ?
      {textDocument: {uri, version, languageId: 'zinc', text}} : {textDocument: {uri, version}, contentChanges: [{text}]});
    await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === version);
  }
  async function query(method, line, character) {
    s.send(`textDocument/${method}`, {textDocument: {uri}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  await edit("use './api' as api\nfn run [api.Position point] int [\n point.\n point.x\n point.secret\n point.nested.y\n point.nested.\n = 0\n]\napi.center.x\napi.center.\n");
  const completion = await query('completion', 2, 7);
  assert.deepEqual(completion.map(s => s.label).sort(), ['nested', 'x']);
  assert.ok(completion.every(s => s.kind === 5));
  assert.equal(completion.find(s => s.label === 'x').textEdit.newText, 'point.x');
  let definition = await query('definition', 3, 8);
  assert.equal(definition.uri, origin); assert.deepEqual(definition.range.start, {line: 1, character: 9});
  assert.equal((await query('hover', 3, 8)).contents.value, 'int x');
  const fieldHover = await query('hover', 3, 8);
  assert.deepEqual(fieldHover.range, {start: {line: 3, character: 7}, end: {line: 3, character: 8}});
  assert.equal((await query('definition', 3, 3)).range.start.line, 1, 'clicking the variable selects its parameter, not the field');
  assert.equal((await query('definition', 5, 9)).range.start.line, 3, 'clicking an intermediate field selects that field');
  assert.equal((await query('definition', 9, 6)).range.start.line, 9, 'qualified global prefixes retain their own origin');
  assert.equal(await query('definition', 4, 10), null);
  assert.equal((await query('definition', 5, 14)).range.start.line, 6);
  assert.deepEqual((await query('completion', 6, 14)).map(s => s.label), ['y']);
  assert.equal((await query('definition', 9, 12)).uri, origin);
  assert.deepEqual((await query('completion', 10, 11)).map(s => s.label).sort(), ['nested', 'x']);
  s.send('textDocument/didOpen', {textDocument: {uri: origin, version: 1, languageId: 'zinc', text: source.replace('pub int x', 'pub float x')}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === origin);
  assert.equal((await query('hover', 3, 8)).contents.value, 'float x');
  s.send('textDocument/didClose', {textDocument: {uri: origin}});
  assert.equal((await query('hover', 3, 8)).contents.value, 'int x');
  await edit("use './carrier' as carrier\ncarrier.current.x\n");
  assert.equal((await query('definition', 1, 16)).uri, origin, 'global types resolve imports in their defining module');
  await edit("use './legacy' as old\nold.item.value\n");
  assert.equal((await query('definition', 1, 12)).range.start.line, 0, 'legacy modules retain implicit field visibility');
  await edit("use './api' only [Position as Renamed]\nRenamed point = [1, 's', [2, 3]]\npoint.x\n");
  assert.equal((await query('definition', 2, 7)).uri, origin);
  await edit("use './api' only [Position]\nuse './other' only [Position]\nPosition point = [1]\npoint.x\npoint.\n");
  assert.equal(await query('definition', 3, 7), null);
  assert.deepEqual(await query('completion', 4, 6), []);
  await edit('struct Local [\n int secret\n]\nfn run [Local value] int [\n value.secret\n = 0\n]\n');
  assert.equal((await query('definition', 4, 10)).uri, uri, 'same-module private fields remain visible');
  const symbols = await query('documentSymbol', 0, 0);
  assert.equal(Object.hasOwn(symbols[0], 'fields'), false);
  assert.equal(Object.hasOwn(symbols[0], 'declaredType'), false);
  await edit('struct Bad [\n int x\n int x\n]\nfn run [Bad value] int [\n value.x\n value.\n = 0\n]\n');
  assert.equal(await query('definition', 5, 7), null);
  assert.deepEqual(await query('completion', 6, 7), []);
  await edit("use './api' as api\napi.absent.\n");
  assert.deepEqual(await query('completion', 1, 11), [], 'unresolved deep paths do not fall back to module exports');
});

test('Zinc bare-call contexts count direct commas and respect grouping and declaration brackets', () => {
  function call(marked) {
    const at = marked.indexOf('|'), text = marked.replace('|', '');
    const before = text.slice(0, at).split('\n');
    return analyze(text).callAt({line: before.length - 1, character: before.at(-1).length},
      name => ['outer', 'inner', 'zero'].includes(name) ? {kind: 12, callSignature: {parameters: name === 'zero' ? [] : [{label: 'a'}, {label: 'b'}]}} : null);
  }
  assert.deepEqual(call("outer [inner 1, 2], 'a,b', |"), {name: 'outer', argument: 2});
  assert.deepEqual(call('outer [inner 1, |], 3'), {name: 'inner', argument: 1});
  assert.deepEqual(call("outer 'escaped \\' quote, text', |"), {name: 'outer', argument: 1});
  assert.deepEqual(call('outer [1 add 2], |'), {name: 'outer', argument: 1});
  assert.deepEqual(call('zero [|]'), {name: 'zero', argument: 0});
  assert.equal(call('zero [] |'), null);
  assert.equal(call('outer [1, |]'), null, 'group brackets are not argument lists');
  assert.equal(call('outer inner 1, |'), null, 'ungrouped nested argument ownership is withheld');
  assert.equal(call('outer 1, # comment, ignored\n |'), null);
  assert.equal(call('# outer 1, |'), null);
  assert.equal(call('outer 1, # inside comment |\n'), null);
  assert.equal(call('fn main [int value, |] int [ = 0 ]'), null);
  assert.equal(call('struct Value [int field\n |]'), null);
  assert.equal(call('fn main [] int [\n if [true] [ |]\n]'), null);
  const many = Array.from({length: 65}, (_, n) => `int p${n}`).join(', ');
  assert.equal(analyze(`fn wide [${many}] int [ = 0 ]`).symbols[0].callSignature, undefined);
  assert.equal(analyze('fn bad [int a, # comment\n int b] int [ = a ]').symbols[0].callSignature, undefined);
});

test('signature help supports local/imported facade calls, active parameters and safe failures', async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-signatures-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  function put(name, text) {
    const file = path.join(root, name); fs.writeFileSync(file, text); return pathToFileURL(file).href;
  }
  const origin = put('source.zn', 'pub fn combine [int first, str second] int [ = first ]\nfn hidden [int value] int [ = value ]\n');
  put('middle.zn', "pub use './source' only [combine as sum]\n");
  put('api.zn', "pub use './middle' only [sum as total]\n");
  put('other.zn', 'pub fn total [bool value] bool [ = value ]\n');
  const uri = pathToFileURL(path.join(root, 'main.zn')).href, s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0);
  const initialized = (await s.read(m => m.id === 0)).result;
  assert.deepEqual(initialized.capabilities.signatureHelpProvider.triggerCharacters, [' ', ',', '[']);
  let version = 0, id = 0;
  async function hint(marked) {
    const at = marked.indexOf('|'), text = marked.replace('|', ''), before = text.slice(0, at).split('\n');
    const first = ++version === 1;
    s.send(first ? 'textDocument/didOpen' : 'textDocument/didChange', first ?
      {textDocument: {uri, version, languageId: 'zinc', text}} : {textDocument: {uri, version}, contentChanges: [{text}]});
    await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === version);
    s.send('textDocument/signatureHelp', {textDocument: {uri},
      position: {line: before.length - 1, character: before.at(-1).length}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  const imports = "use './api' as api\n";
  let help = await hint(imports + 'fn main [] int [\n = api.total |\n]\n');
  assert.equal(help.activeParameter, 0);
  assert.equal(help.activeSignature, 0);
  assert.equal(help.signatures[0].label, 'fn combine [int first, str second] int');
  assert.deepEqual(help.signatures[0].parameters, [{label: 'int first'}, {label: 'str second'}]);
  help = await hint(imports + "fn main [] int [\n = api.total [api.total 1, 'nested'], |\n]\n");
  assert.equal(help.activeParameter, 1);
  help = await hint(imports + "fn main [] int [\n = api.total [api.total 1, |], 'outer'\n]\n");
  assert.equal(help.activeParameter, 1);
  help = await hint(imports + "fn main [] int [\n = api.total 1, 'Ж😀,|'\n]\n");
  assert.equal(help.activeParameter, 1, 'string commas and UTF-16 positions preserve parameter index');
  assert.equal((await hint("use './api' only [total as renamed]\nrenamed 1, |\n")).activeParameter, 1);
  help = await hint('fn local [int first, str second] str [ = second ]\nlocal 1, |\n');
  assert.equal(help.signatures[0].label, 'fn local [int first, str second] str');
  assert.equal((await hint('fn zero [] int [ = 0 ]\nzero [|]\n')).signatures[0].parameters.length, 0);
  assert.equal((await hint('fn implicit [int value] [ = value ]\nimplicit |\n')).signatures[0].label, 'fn implicit [int value] int');
  assert.equal(await hint(imports + 'api.total 1, 2, |\n'), null, 'excess arguments do not highlight a misleading parameter');
  assert.equal(await hint(imports + 'api.total 1, [unknown [|]]\n'), null, 'unknown nested calls do not show outer signatures');
  assert.equal(await hint(imports + 'fn main [int api] int [\n = api.total |\n]\n'), null);
  assert.equal(await hint("use './source' as source\nsource.hidden |\n"), null);
  assert.equal(await hint(imports + "use './other'\ntotal |\n"), null, 'ambiguous imports are withheld');
  assert.equal(await hint(imports + 'int total = 1\ntotal |\n'), null, 'non-callable globals hide imported functions');
  assert.equal(await hint(imports + 'api.total 1, 2\n |\n'), null);
  assert.equal(await hint(imports + '# api.total |\n'), null);
  help = await hint(imports + 'api.total 1, |');
  assert.equal(help.activeParameter, 1, 'unfinished calls work at EOF');
  s.send('textDocument/didOpen', {textDocument: {uri: origin, version: 1, languageId: 'zinc',
    text: 'pub fn combine [bool flag] bool [ = flag ]\n'}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === origin);
  assert.equal((await hint(imports + 'api.total |\n')).signatures[0].label, 'fn combine [bool flag] bool');
  s.send('textDocument/didClose', {textDocument: {uri: origin}});
  assert.equal((await hint(imports + 'api.total |\n')).signatures[0].parameters.length, 2);
  await hint('fn safe [int value] int [ = value ]\nsafe |\n');
  s.send('textDocument/documentSymbol', {textDocument: {uri}}, ++id);
  assert.equal(Object.hasOwn((await s.read(m => m.id === id)).result[0], 'callSignature'), false);
  assert.equal((await hint("str.len 'text|'")).signatures[0].label, 'str.len str text -> int');
  help = await hint("str.eq 'left', |'right'");
  assert.equal(help.activeParameter, 1);
  assert.equal(help.signatures[0].label, 'str.eq str left, str right -> int');
  assert.equal((await hint("str.concat 'left', |'right'")).activeParameter, 1);
  assert.equal((await hint('int.str |42')).signatures[0].label, 'int.str int value -> str');
  assert.equal(await hint("io.print |'text'"), null, 'print statement is not invented as a typed builtin function');
  assert.equal(await hint("fn run [int str] int [\n str.len |\n]\n"), null, 'local namespace shadowing suppresses builtin fallback');
  assert.equal(await hint("use './source' as str\nstr.len |\n"), null, 'an explicit module alias cannot fall back to builtin metadata');
  assert.equal((await hint("str.concat [str.concat 'a', 'b'], |'c'")).activeParameter, 1,
    'grouped nested builtin calls preserve the outer active argument');
});

test('builtin signatures match the compiler tables', () => {
  const fs = require('node:fs');
  const {BUILTIN_SIGNATURES} = require('../editors/vscode/server/builtins.cjs');
  const source = fs.readFileSync(path.resolve(__dirname, '../compiler/src/frontend/operators.zn'), 'utf8');
  const body = name => { const start = source.indexOf(`fn ${name} [`); return source.slice(start, source.indexOf('\n]\n', start)); };
  const results = new Map([...body('builtin_ret').matchAll(/str\.eq name, '([^']+)'\] \[ = '([^']+)'/g)].map(m => [m[1], m[2]]));
  const counts = new Map([...body('builtin_argc').matchAll(/str\.eq name, '([^']+)'\] \[ = (\d+)/g)].map(m => [m[1], Number(m[2])]));
  assert.ok(results.size > 40);
  assert.deepEqual(Object.keys(BUILTIN_SIGNATURES).sort(), [...results.keys()].sort());
  const types = new Map();
  for (const line of body('builtin_param').split(/\n(?=    if )/)) {
    const names = [...line.split('] [')[0].matchAll(/str\.eq name, '([^']+)'/g)].map(m => m[1]);
    const found = [...line.matchAll(/= '([^']+)' ?\]?/g)].map(m => m[1]);
    for (const name of names) types.set(name, found);
  }
  for (const [name, {returnType, callSignature}] of Object.entries(BUILTIN_SIGNATURES)) {
    assert.equal(returnType, results.get(name), name);
    if (counts.has(name)) assert.equal(callSignature.parameters.length, counts.get(name), name);
    const expected = types.get(name) || [];
    callSignature.parameters.forEach((parameter, index) => assert.equal(parameter.label.replace(/ \w+$/, ''),
      expected[Math.min(index, expected.length - 1)], `${name} parameter ${index}`));
  }
});

test('index precedence warnings report traps without flagging normal code', () => {
  const found = text => analyze(text).diagnostics.filter(d => d.code === 'precedence');
  const text = "int c = str.at line, i sub 1\n";
  const [warning] = found(text);
  assert.deepEqual(warning.range, {start: {line: 0, character: 21}, end: {line: 0, character: 28}});
  assert.equal(warning.severity, 2);
  assert.match(warning.message, /^This reads as \[str\.at line, i\] sub 1\. .*write \[i sub 1\]\.$/);
  for (const trap of ['str.at [str.trim s], i add 1', 'bytes.at p.data, start add i eq 9', "str.at 'a, b', i add j",
    'str.at names[i add 1], k sub 1', 'if [str.at s, n sub 1 eq 10] [ ]', 'bytes.at raw, i add offsets[2]']) {
    assert.equal(found(trap).length, 1, trap);
  }
  for (const fine of ['str.at line, i sub 48', 'str.at line, [i sub 1]', '[str.at line, i] sub 1', 'str.at line, i eq 10',
    '# str.at line, i sub 1', "io.print 'str.at line, i sub 1'", 'my.str.at line, i sub 1', 'str.slice s, i, n sub 1',
    'str.at line, i\nadd 1', 'str.at line, i and ok', 'str.at line, ', 'str.at [line, i sub 1', 'str.at']) {
    assert.deepEqual(found(fine), [], fine);
  }
});

test('enums, generics, pointers, indexes and loop variables resolve in the editor', {timeout: 15000}, async t => {
  const uri = 'file:///tmp/zinc-lsp-modern.zn', s = session(t);
  s.send('initialize', {}, 0);
  assert.equal((await s.read(m => m.id === 0)).result.capabilities.documentFormattingProvider, false);
  const text = `enum Status [ Idle, Ready, Done ]
enum Result [
    Empty
    Ok [Point]
]
generic T [int, float] fn identity [T value, int count] T [ = value ]
struct Point [
    int x
    ptr Point next
    arr Point 4 items
]
fn main [ptr Point head, arr Point 3 list] int [
    Status state = Status.Ready
    int a = identity_int 1, 2
    int b = head.next.x
    int c = head[0].next.x
    int d = list[a add 1].items[2].next[0].x
    loop item in list [
        int e = item.x
    ]
    loop letter in 'abc' [ io.print 'x' ]
    int f = match value [
        is Result.Ok as point [ point.x ]
        else [ 0 ]
    ]
    head[0].
    Status.
    = item.x
]
`;
  const lines = text.split('\n');
  s.send('textDocument/didOpen', {textDocument: {uri, languageId: 'zinc', version: 1, text}});
  assert.deepEqual((await s.read(m => m.method === 'textDocument/publishDiagnostics')).params.diagnostics, []);
  let id = 0;
  async function query(method, line, needle, shift = 1) {
    const character = lines[line].lastIndexOf(needle) + shift;
    s.send(`textDocument/${method}`, {textDocument: {uri}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  const target = async (...args) => { const found = await query('definition', ...args); return found && [found.range.start.line, found.range.start.character]; };
  assert.deepEqual(await target(12, 'Status state'), [0, 5]);
  assert.deepEqual(await target(12, 'Status.Ready'), [0, 5], 'the enum name selects the enum');
  assert.deepEqual(await target(12, 'Ready'), [0, 20], 'the member name selects the member');
  assert.equal((await query('hover', 12, 'Ready')).contents.value, 'Status.Ready');
  assert.deepEqual(await target(13, 'identity_int'), [5, 26]);
  assert.equal((await query('hover', 13, 'identity_int')).contents.value, 'fn identity_int [int value, int count] int');
  const help = await query('signatureHelp', 13, '1, 2', 3);
  assert.equal(help.signatures[0].label, 'fn identity_int [int value, int count] int');
  assert.equal(help.activeParameter, 1);
  assert.deepEqual(await target(14, 'x'), [7, 8], 'pointer fields');
  assert.deepEqual(await target(14, 'next'), [8, 14]);
  assert.deepEqual(await target(15, 'x'), [7, 8], 'fields after an index');
  assert.deepEqual(await target(15, 'next'), [8, 14]);
  assert.deepEqual(await target(16, 'x'), [7, 8], 'chained indexes');
  assert.deepEqual(await target(18, 'item.x'), [17, 9], 'loop variables select their declaration');
  assert.equal((await query('hover', 18, 'item.x')).contents.value, 'Point item');
  assert.deepEqual(await target(18, 'x'), [7, 8], 'loop variables have the element type');
  assert.deepEqual(await target(22, 'x ]'), [7, 8], 'match bindings have the payload type');
  assert.deepEqual((await query('completion', 25, '.')).map(item => item.label), ['x', 'next', 'items']);
  assert.deepEqual((await query('completion', 26, '.')).map(item => item.label), ['Idle', 'Ready', 'Done']);
  assert.equal(await target(27, 'item.x'), null, 'loop variables end with the loop');
  const names = (await query('completion', 13, 'identity_int', 0)).map(item => item.label);
  for (const name of ['identity_int', 'identity_float', 'enum', 'loop', 'bytes.alloc', 'Status']) assert.ok(names.includes(name), name);
  const symbols = await query('documentSymbol', 0, 'enum');
  assert.deepEqual(symbols.map(x => [x.name, x.kind]), [['Status', 10], ['Result', 10], ['identity', 12], ['Point', 23], ['main', 12]]);
  assert.ok(symbols.every(x => !Object.hasOwn(x, 'members') && !Object.hasOwn(x, 'generic')));
});

test('quick fixes bracket either reading of an ambiguous index', {timeout: 10000}, async t => {
  const uri = 'file:///tmp/zinc-lsp-fix.zn', s = session(t);
  s.send('initialize', {}, 0); await s.read(m => m.id === 0);
  const text = "int c = str.at 'Ж😀', i sub 1\n";
  s.send('textDocument/didOpen', {textDocument: {uri, languageId: 'zinc', version: 1, text}});
  const [diagnostic] = (await s.read(m => m.method === 'textDocument/publishDiagnostics')).params.diagnostics;
  s.send('textDocument/codeAction', {textDocument: {uri}, range: diagnostic.range, context: {diagnostics: [diagnostic]}}, 1);
  const actions = (await s.read(m => m.id === 1)).result;
  const apply = action => action.edit.changes[uri].sort((a, b) => b.range.start.character - a.range.start.character)
    .reduce((value, edit) => value.slice(0, edit.range.start.character) + edit.newText + value.slice(edit.range.end.character), text);
  assert.equal(apply(actions[0]), "int c = str.at 'Ж😀', [i sub 1]\n");
  assert.equal(apply(actions[1]), "int c = [str.at 'Ж😀', i] sub 1\n");
  assert.equal(actions[0].isPreferred, true);
  s.send('textDocument/codeAction', {textDocument: {uri}, context: {},
    range: {start: {line: 0, character: 0}, end: {line: 0, character: 2}}}, 2);
  assert.deepEqual((await s.read(m => m.id === 2)).result, []);
});

test('formatting needs a trusted formatter and only accepts whitespace changes', {timeout: 15000, skip: process.platform === 'win32'}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {formatterPath} = require('../editors/vscode/server/formatter.cjs');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-format-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  const tool = path.join(root, 'zinc-fmt'), compilerPath = path.join(root, 'zincc');
  const install = script => fs.writeFileSync(tool, `#!/bin/sh\n${script}\n`, {mode: 0o755});
  install('sed "s/^ */    /" "$2"');
  assert.equal(formatterPath({trusted: false, compilerPath}), null);
  assert.equal(formatterPath({trusted: true, compilerPath: './zincc'}), null);
  assert.equal(formatterPath({trusted: true, compilerPath}), tool);
  assert.equal(formatterPath({trusted: true, formatterPath: path.join(root, 'missing'), compilerPath}), null);
  const uri = 'file:///tmp/zinc-lsp-format.zn', s = session(t);
  s.send('initialize', {initializationOptions: {trusted: true, formatterPath: tool}}, 0);
  assert.equal((await s.read(m => m.id === 0)).result.capabilities.documentFormattingProvider, true);
  s.send('textDocument/didOpen', {textDocument: {uri, languageId: 'zinc', version: 1, text: 'int a = 1\n  int b = 2\n'}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics');
  const run = async id => { s.send('textDocument/formatting', {textDocument: {uri}, options: {}}, id); return s.read(m => m.id === id); };
  assert.deepEqual((await run(1)).result, [{range: {start: {line: 0, character: 0}, end: {line: 2, character: 0}},
    newText: '    int a = 1\n    int b = 2\n'}]);
  install('cat "$2"'); assert.deepEqual((await run(2)).result, []);
  install('echo lost'); assert.match((await run(3)).error.message, /more than whitespace/);
  install('exit 1'); assert.match((await run(4)).error.message, /failed/);
});

test('release gate requires an explicit existing compiler before doing any work', () => {
  const {spawnSync} = require('node:child_process');
  const gate = path.resolve(__dirname, '../tools/lsp_release_check.cjs');
  for (const compiler of ['', './build/zincc', '/nonexistent/zinc-lsp-release-compiler']) {
    const result = spawnSync(process.execPath, [gate], {encoding: 'utf8', timeout: 5000,
      env: {...process.env, ZINC_TEST_COMPILER: compiler}});
    assert.equal(result.status, 1);
    assert.match(result.stderr, /ZINC_TEST_COMPILER/);
    assert.equal(result.stdout, '', 'missing compiler must not start tests, builds or installs');
  }
});

function session(t) {
  const child = spawn(process.execPath, [server], {stdio: ['pipe', 'pipe', 'pipe']});
  t.after(() => child.kill());
  let buffer = Buffer.alloc(0), errors = '';
  const queue = [], waiters = [];
  const exited = new Promise(resolve => child.once('exit', (code, signal) => resolve({code, signal})));
  child.stderr.on('data', chunk => { errors += chunk; });
  function deliver(message) {
    const index = waiters.findIndex(w => w.predicate(message));
    if (index < 0) queue.push(message);
    else { const [w] = waiters.splice(index, 1); clearTimeout(w.timer); w.resolve(message); }
  }
  child.stdout.on('data', chunk => {
    buffer = Buffer.concat([buffer, chunk]);
    while (true) {
      const end = buffer.indexOf('\r\n\r\n');
      if (end < 0) return;
      const match = /^Content-Length: (\d+)$/m.exec(buffer.subarray(0, end).toString());
      assert.ok(match, 'stdout contains only framed protocol messages');
      const length = Number(match[1]);
      if (buffer.length < end + 4 + length) return;
      deliver(JSON.parse(buffer.subarray(end + 4, end + 4 + length).toString()));
      buffer = buffer.subarray(end + 4 + length);
    }
  });
  function read(predicate) {
    const index = queue.findIndex(predicate);
    if (index >= 0) return Promise.resolve(queue.splice(index, 1)[0]);
    return new Promise((resolve, reject) => {
      const waiter = {predicate, resolve};
      waiter.timer = setTimeout(() => {
        waiters.splice(waiters.indexOf(waiter), 1);
        reject(new Error(`LSP response timeout: ${errors}`));
      }, 5000);
      waiters.push(waiter);
    });
  }
  function frame(value) {
    const body = Buffer.from(JSON.stringify(value));
    return Buffer.concat([Buffer.from(`Content-Length: ${body.length}\r\n\r\n`), body]);
  }
  function send(method, params, id) {
    child.stdin.write(frame({jsonrpc: '2.0', method, params, ...(id === undefined ? {} : {id})}));
  }
  return {child, exited, frame, read, send, queued: () => queue.slice()};
}

test('stdio LSP lifecycle, fragmented framing, edits and local language features', {timeout: 15000}, async t => {
  const s = session(t), uri = 'file:///tmp/zinc-lsp-test.zn';
  s.send('textDocument/hover', {}, 99);
  assert.equal((await s.read(m => m.id === 99)).error.code, -32002);
  const init = s.frame({jsonrpc: '2.0', id: 0, method: 'initialize', params: {}});
  s.child.stdin.write(init.subarray(0, 9));
  s.child.stdin.write(init.subarray(9));
  const initialized = await s.read(m => m.id === 0);
  assert.equal(initialized.result.capabilities.positionEncoding, 'utf-16');
  assert.equal(initialized.result.capabilities.textDocumentSync.change, 1);
  s.send('initialized', {});
  const text = "pub fn answer [] int [ = 42 ]\nfn main [] int [ = answer [] ]\n# 😀\n";
  const open = s.frame({jsonrpc: '2.0', method: 'textDocument/didOpen',
    params: {textDocument: {uri, languageId: 'zinc', version: 1, text}}});
  // Split inside the emoji's UTF-8 bytes, not just at a JSON boundary.
  const at = open.indexOf(Buffer.from('😀')) + 1;
  s.child.stdin.write(open.subarray(0, at)); s.child.stdin.write(open.subarray(at));
  assert.deepEqual((await s.read(m => m.method === 'textDocument/publishDiagnostics')).params.diagnostics, []);
  const position = {line: 1, character: text.split('\n')[1].indexOf('answer') + 2};
  s.send('textDocument/documentSymbol', {textDocument: {uri}}, 1);
  assert.deepEqual((await s.read(m => m.id === 1)).result.map(x => x.name), ['answer', 'main']);
  s.send('textDocument/hover', {textDocument: {uri}, position}, 2);
  assert.match((await s.read(m => m.id === 2)).result.contents.value, /^fn answer/);
  s.send('textDocument/definition', {textDocument: {uri}, position}, 3);
  assert.deepEqual((await s.read(m => m.id === 3)).result.range.start, {line: 0, character: 7});
  s.send('textDocument/completion', {textDocument: {uri}, position}, 4);
  assert.ok((await s.read(m => m.id === 4)).result.some(x => x.label === 'answer'));
  s.send('textDocument/didChange', {textDocument: {uri, version: 2}, contentChanges: [{text: '['}]});
  const broken = (await s.read(m => m.method === 'textDocument/publishDiagnostics')).params;
  assert.equal(broken.version, 2); assert.equal(broken.diagnostics.length, 1);
  s.send('textDocument/didChange', {textDocument: {uri, version: 1}, contentChanges: [{text}]});
  s.send('textDocument/documentSymbol', {textDocument: {uri}}, 5);
  assert.deepEqual((await s.read(m => m.id === 5)).result, [], 'stale edit must not restore old symbols');
  s.send('textDocument/didChange', {textDocument: {uri, version: 3}, contentChanges: [{text}]});
  assert.deepEqual((await s.read(m => m.method === 'textDocument/publishDiagnostics')).params.diagnostics, []);
  s.send('unknown/request', {}, 6);
  assert.equal((await s.read(m => m.id === 6)).error.code, -32601);
  s.send('textDocument/didClose', {textDocument: {uri}});
  assert.deepEqual((await s.read(m => m.method === 'textDocument/publishDiagnostics')).params.diagnostics, []);
  s.send('textDocument/hover', {textDocument: {uri}, position}, 7);
  assert.equal((await s.read(m => m.id === 7)).error.code, -32602);
  s.send('shutdown', null, 8);
  assert.equal((await s.read(m => m.id === 8)).result, null);
  s.send('textDocument/documentSymbol', {textDocument: {uri}}, 9);
  assert.equal((await s.read(m => m.id === 9)).error.code, -32600);
  s.send('exit');
  assert.deepEqual(await s.exited, {code: 0, signal: null});
});

test('exit without shutdown is unsuccessful', {timeout: 5000}, async t => {
  const s = session(t);
  s.send('exit');
  assert.equal((await s.exited).code, 1);
});

test('oversized protocol frames terminate without accepting a body', {timeout: 5000}, async t => {
  const s = session(t);
  s.child.stdin.write('Content-Length: 999999999\r\n\r\n');
  assert.equal((await s.exited).code, 1);
});

test('malformed JSON recovery and coalesced messages', {timeout: 5000}, async t => {
  const s = session(t);
  s.child.stdin.write('Content-Length: 1\r\n\r\n{');
  assert.equal((await s.read(m => m.error)).error.code, -32700);
  s.child.stdin.write(Buffer.concat([
    s.frame({jsonrpc: '2.0', method: 'initialize', id: 0, params: {}}),
    s.frame({jsonrpc: '2.0', method: 'shutdown', id: 1}),
    s.frame({jsonrpc: '2.0', method: 'exit'}),
  ]));
  assert.ok((await s.read(m => m.id === 0)).result.capabilities);
  assert.equal((await s.read(m => m.id === 1)).result, null);
  assert.equal((await s.exited).code, 0);
});

test('VS Code client starts packaged server and stops on deactivation', async () => {
  const fs = require('node:fs'), vm = require('node:vm');
  const extensionRoot = path.resolve(__dirname, '../editors/vscode');
  const metadata = JSON.parse(fs.readFileSync(path.join(extensionRoot, 'package.json')));
  const state = {};
  class Client {
    constructor(id, name, serverOptions, clientOptions) {
      Object.assign(state, {id, name, serverOptions, clientOptions});
    }
    async start() { state.started = true; }
    async stop() { state.stopped = true; }
  }
  const sandbox = {module: {exports: {}}, require(name) {
    if (name === 'node:path') return path;
    if (name === 'vscode') return {workspace: {isTrusted: false}};
    assert.equal(name, 'vscode-languageclient/node');
    return {LanguageClient: Client, TransportKind: {stdio: 0}};
  }};
  vm.runInNewContext(fs.readFileSync(path.join(extensionRoot, metadata.main), 'utf8'), sandbox);
  const subscriptions = [];
  await sandbox.module.exports.activate({extensionPath: extensionRoot, subscriptions});
  assert.equal(state.started, true);
  assert.ok(fs.existsSync(state.serverOptions.module));
  assert.equal(state.serverOptions.transport, 0);
  assert.equal(state.clientOptions.documentSelector[0].language, 'zinc');
  assert.equal(state.clientOptions.initializationOptions.compilerPath, '');
  assert.equal(state.clientOptions.initializationOptions.trusted, false);
  assert.equal(subscriptions.length, 1);
  await sandbox.module.exports.deactivate();
  assert.equal(state.stopped, true);
});

test('relative module definitions, selected names, public API and unsaved overlays', {timeout: 15000}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-imports-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  const main = pathToFileURL(path.join(root, 'main.zn')).href;
  const math = pathToFileURL(path.join(root, 'math.zn')).href;
  fs.writeFileSync(path.join(root, 'math.zn'),
    'pub fn answer [] int [ = 42 ]\nfn secret [] int [ = 0 ]\npub struct Value [pub int n]\n');
  fs.mkdirSync(path.join(root, 'folder'));
  fs.writeFileSync(path.join(root, 'folder', 'mod.zn'), 'pub fn from_mod [] int [ = 1 ]');
  fs.writeFileSync(path.join(root, 'folder', 'index.zn'), 'pub fn from_index [] int [ = 2 ]');
  const s = session(t);
  s.send('initialize', {workspaceFolders: [{uri: pathToFileURL(root).href, name: 'test'}]}, 0);
  await s.read(m => m.id === 0);
  let id = 0, version = 0;
  async function open(text) {
    const method = version ? 'textDocument/didChange' : 'textDocument/didOpen';
    version++;
    s.send(method, version === 1 ? {textDocument: {uri: main, languageId: 'zinc', version, text}} :
      {textDocument: {uri: main, version}, contentChanges: [{text}]});
    await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === main);
  }
  async function query(method, line, character) {
    s.send(`textDocument/${method}`, {textDocument: {uri: main}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  await open("use './math' as math\nmath.answer []\nmath.secret []\nmath.\n");
  let definition = await query('definition', 1, 7);
  assert.equal(definition.uri, math);
  assert.deepEqual(definition.range.start, {line: 0, character: 7});
  assert.equal(await query('definition', 2, 7), null, 'private function is not exported');
  assert.match((await query('hover', 1, 7)).contents.value, /^fn answer/);
  const completions = await query('completion', 3, 5);
  assert.deepEqual(completions.map(x => x.label).sort(), ['Value', 'answer']);
  assert.ok(completions.some(x => x.textEdit.newText === 'math.answer'));
  assert.ok(completions.some(x => x.filterText === 'math.answer'));
  assert.equal((await query('definition', 0, 8)).uri, math, 'import path navigates to its module');
  s.send('textDocument/didOpen', {textDocument: {uri: math, version: 1, languageId: 'zinc',
    text: '# unsaved overlay\npub fn answer [] int [ = 99 ]\npub fn fresh [] int [ = 3 ]'}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === math);
  assert.equal((await query('definition', 1, 7)).range.start.line, 1);
  assert.ok((await query('completion', 3, 5)).some(x => x.label === 'fresh'));
  s.send('textDocument/didClose', {textDocument: {uri: math}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === math);
  assert.equal((await query('definition', 1, 7)).range.start.line, 0, 'close restores on-disk analysis');
  await open("use './math' as api only [answer as result]\napi.result []\napi.answer []\nresult []\napi.\n");
  assert.equal((await query('definition', 1, 7)).uri, math);
  assert.equal(await query('definition', 2, 7), null);
  assert.equal((await query('definition', 3, 3)).uri, math);
  assert.deepEqual((await query('completion', 4, 4)).map(x => x.label), ['result']);
  assert.ok((await query('completion', 3, 3)).some(x => x.label === 'result'));
  await open("use './folder' as directory\ndirectory.from_mod []\ndirectory.from_index []\n");
  assert.ok((await query('definition', 1, 12)).uri.endsWith('/folder/mod.zn'));
  assert.equal(await query('definition', 2, 12), null, 'mod.zn wins over index.zn');
  fs.writeFileSync(path.join(root, 'second.zn'), 'pub fn answer [] int [ = 2 ]');
  await open("use './math'\nuse './second.zn'\nanswer []\n");
  assert.equal(await query('definition', 2, 2), null, 'ambiguous import is not guessed');
  assert.ok(!(await query('completion', 2, 2)).some(x => x.label === 'answer'));
  await open("use './math'\nuse './second.zn'\nfn answer [] int [ = 7 ]\nanswer []\n");
  assert.equal((await query('definition', 3, 2)).uri, main, 'local declaration wins');
  fs.writeFileSync(path.join(root, 'legacy.zn'), 'fn old [] int [ = 1 ]');
  await open("use './legacy.zn' as legacy\nlegacy.old []\n");
  assert.ok((await query('definition', 1, 8)).uri.endsWith('/legacy.zn'));
  fs.writeFileSync(path.join(root, 'legacy.zn'), 'pub int marker = 1\nfn old [] int [ = 1 ]');
  assert.equal(await query('definition', 1, 8), null, 'public global also enables explicit export privacy');
  s.send('shutdown', null, ++id); await s.read(m => m.id === id); s.send('exit');
  assert.equal((await s.exited).code, 0);
});

test('relative import reads are confined to workspace, including symlinks', {timeout: 10000}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-boundary-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  const workspace = path.join(root, 'workspace'); fs.mkdirSync(workspace);
  fs.writeFileSync(path.join(root, 'outside.zn'), 'pub fn leaked [] int [ = 1 ]');
  fs.symlinkSync(path.join(root, 'outside.zn'), path.join(workspace, 'linked.zn'));
  const uri = pathToFileURL(path.join(workspace, 'main.zn')).href;
  const s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(workspace).href}, 0);
  await s.read(m => m.id === 0);
  s.send('textDocument/didOpen', {textDocument: {uri, version: 1, languageId: 'zinc',
    text: "use '../outside.zn' as outside\nuse './linked.zn' as linked\noutside.leaked []\nlinked.leaked []"}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics');
  for (let line = 2; line <= 3; line++) {
    s.send('textDocument/definition', {textDocument: {uri}, position: {line, character: 9}}, line);
    assert.equal((await s.read(m => m.id === line)).result, null);
  }
  s.send('shutdown', null, 4); await s.read(m => m.id === 4); s.send('exit');
  assert.equal((await s.exited).code, 0);
});

test('local/Git package navigation, shared transitive cache and precise import warnings', {timeout: 15000}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-packages-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  function put(relative, text) {
    const file = path.join(root, relative); fs.mkdirSync(path.dirname(file), {recursive: true}); fs.writeFileSync(file, text);
    return file;
  }
  put('app/zinc.toml', '[package]\nname = "app"\nversion = "0.1.0"\nentry = "src/main.zn"\n[dependencies]\nmath-utils = { path = "../library", version = "^0.1.0" }\ngit-utils = { git = "https://example.invalid/git-utils.git", tag = "v1.2.3" }\n');
  put('library/zinc.toml', '[package]\nname = "math-utils"\nversion = "0.1.0"\nentry = "src/lib.zn"\n');
  const library = put('library/src/lib.zn', 'pub fn answer [] int [ = 42 ]\nfn hidden [] int [ = 0 ]\npub struct Point [pub int x]\n');
  function cached(name, version, source, dependencies = '', project = 'app') {
    const location = `${project}/.zinc/packages/${name}-${version}`;
    put(`${location}/zinc.toml`, `[package]\nname = "${name}"\nversion = "${version}"\nentry = "src/lib.zn"\n${dependencies}`);
    put(`${location}/.git/HEAD`, 'a'.repeat(40) + '\n');
    put(`${location}.zinc-source`, `https://example.invalid/${name}.git\nv${version}\n${'a'.repeat(40)}\n`);
    return put(`${location}/src/lib.zn`, source);
  }
  const git = cached('git-utils', '1.2.3', "use 'leaf-utils' as leaf\npub fn from_git [] int [ = leaf.value [] ]\n",
    '[dependencies]\nleaf-utils = { git = "https://example.invalid/leaf-utils.git", tag = "v0.1.0" }\n');
  const leaf = cached('leaf-utils', '0.1.0', 'pub fn value [] int [ = 7 ]\n');
  const uri = pathToFileURL(path.join(root, 'app/src/main.zn')).href;
  const s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0); await s.read(m => m.id === 0);
  let version = 0, id = 0;
  async function edit(text) {
    const first = version++ === 0;
    s.send(first ? 'textDocument/didOpen' : 'textDocument/didChange', first ?
      {textDocument: {uri, version, languageId: 'zinc', text}} : {textDocument: {uri, version}, contentChanges: [{text}]});
    return (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === version)).params;
  }
  async function query(method, line, character, target = uri) {
    s.send(`textDocument/${method}`, {textDocument: {uri: target}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  let diagnostics = await edit("use 'math-utils' as math only [answer as value, Point]\nuse 'git-utils' as git\nmath.value []\nmath.hidden []\ngit.from_git []\nmath.\n");
  assert.deepEqual(diagnostics.diagnostics, []);
  assert.equal((await query('definition', 2, 7)).uri, pathToFileURL(library).href);
  assert.equal(await query('definition', 3, 7), null);
  assert.match((await query('hover', 2, 7)).contents.value, /^fn answer/);
  assert.deepEqual((await query('completion', 5, 5)).map(x => x.label).sort(), ['Point', 'value']);
  assert.equal((await query('definition', 4, 7)).uri, pathToFileURL(git).href);
  assert.equal((await query('definition', 0, 8)).uri, pathToFileURL(library).href);
  const gitUri = pathToFileURL(git).href;
  s.send('textDocument/didOpen', {textDocument: {uri: gitUri, version: 1, languageId: 'zinc',
    text: fs.readFileSync(git, 'utf8') + 'leaf.value []\n'}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === gitUri);
  assert.equal((await query('definition', 2, 8, gitUri)).uri, pathToFileURL(leaf).href,
    'cached dependency uses the project shared cache, not a nested cache');
  put('library/zinc.toml', '[package]\nname = "math-utils"\nversion = "0.1.0"\nentry = "src/lib.zn"\n[dependencies]\nleaf-utils = { git = "https://example.invalid/leaf-utils.git", tag = "v0.1.0" }\n');
  const libraryUri = pathToFileURL(library).href;
  s.send('textDocument/didOpen', {textDocument: {uri: libraryUri, version: 1, languageId: 'zinc',
    text: fs.readFileSync(library, 'utf8') + "use 'leaf-utils' as leaf\nleaf.value []\n"}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === libraryUri);
  assert.equal((await query('definition', 4, 8, libraryUri)).uri, pathToFileURL(leaf).href,
    'a directly declared local library also uses its importing project shared Git cache');
  put('app2/zinc.toml', '[package]\nname = "app2"\nversion = "0.1.0"\nentry = "src/main.zn"\n[dependencies]\ngit-utils = { git = "https://example.invalid/git-utils.git", tag = "v1.2.3" }\n');
  const otherGit = cached('git-utils', '1.2.3', 'pub fn other [] int [ = 1 ]\n', '', 'app2');
  const otherUri = pathToFileURL(path.join(root, 'app2/src/main.zn')).href;
  s.send('textDocument/didOpen', {textDocument: {uri: otherUri, version: 1, languageId: 'zinc',
    text: "use 'git-utils' as git\ngit.other []\n"}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === otherUri);
  assert.equal((await query('definition', 1, 7, otherUri)).uri, pathToFileURL(otherGit).href,
    'independent open projects must not reuse the first project cache');
  diagnostics = await edit("use 'leaf-utils' as forbidden\nforbidden.value []\n");
  assert.ok(diagnostics.diagnostics.some(d => d.code === 'import' && d.message.includes('not declared')));
  assert.equal(await query('definition', 1, 12), null, 'cache presence does not authorize an undeclared import');
  diagnostics = await edit("use './missing.zn' as missing\n");
  const warning = diagnostics.diagnostics.find(d => d.code === 'import');
  assert.deepEqual(warning.range, {start: {line: 0, character: 5}, end: {line: 0, character: 17}});
  assert.equal(warning.severity, 2);
  put('app/src/missing.zn', 'pub fn found [] int [ = 1 ]\n');
  s.send('textDocument/didSave', {textDocument: {uri}});
  assert.deepEqual((await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri)).params.diagnostics, []);
  diagnostics = await edit("use './buffer-only.zn' as fresh\nfresh.answer []\n");
  assert.ok(diagnostics.diagnostics.some(d => d.code === 'import'));
  const freshUri = pathToFileURL(path.join(root, 'app/src/buffer-only.zn')).href;
  s.send('textDocument/didOpen', {textDocument: {uri: freshUri, version: 1, languageId: 'zinc',
    text: 'pub fn answer [] int [ = 42 ]\n'}});
  const cleared = await s.read(m => m.method === 'textDocument/publishDiagnostics' &&
    m.params.uri === uri && m.params.version === version && m.params.diagnostics.length === 0);
  assert.deepEqual(cleared.params.diagnostics, []);
  assert.equal((await query('definition', 1, 8)).uri, freshUri);
  assert.equal(fs.existsSync(path.join(root, 'app/src/buffer-only.zn')), false);
  s.send('textDocument/didClose', {textDocument: {uri: freshUri}});
  const restored = await s.read(m => m.method === 'textDocument/publishDiagnostics' &&
    m.params.uri === uri && m.params.version === version && m.params.diagnostics.some(d => d.code === 'import'));
  assert.ok(restored.params.diagnostics.length);
  put('app/.zinc/packages/git-utils-1.2.3.zinc-source', `https://wrong.invalid/source\nv1.2.3\n${'a'.repeat(40)}\n`);
  diagnostics = await edit("use 'git-utils' as git\ngit.from_git []\n");
  assert.ok(diagnostics.diagnostics.some(d => d.message.includes('source marker conflicts')));
  assert.equal(await query('definition', 1, 7), null);
  put('app/zinc.toml', '[dependencies]\nmath-utils = {\npath = "../library"\n}\n');
  diagnostics = await edit("use 'math-utils' as math\n");
  assert.ok(diagnostics.diagnostics.some(d => d.message.includes('unsupported or malformed')));
  s.send('shutdown', null, ++id); await s.read(m => m.id === id); s.send('exit');
  assert.equal((await s.exited).code, 0);
});

test('package paths and package entry symlinks cannot escape the navigation workspace', {timeout: 10000}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-package-boundary-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  const workspace = path.join(root, 'workspace'); fs.mkdirSync(workspace);
  const outside = path.join(root, 'outside'); fs.mkdirSync(outside);
  fs.writeFileSync(path.join(outside, 'zinc.toml'), '[package]\nname = "external"\nversion = "0.1.0"\nentry = "lib.zn"\n');
  fs.writeFileSync(path.join(outside, 'lib.zn'), 'pub fn leaked [] int [ = 1 ]');
  fs.writeFileSync(path.join(workspace, 'zinc.toml'), '[package]\nname = "app"\nversion = "0.1.0"\nentry = "main.zn"\n[dependencies]\nexternal = { path = "../outside" }\n');
  const uri = pathToFileURL(path.join(workspace, 'main.zn')).href;
  const s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(workspace).href}, 0); await s.read(m => m.id === 0);
  const text = "use 'external' as ext\next.leaked []\n";
  s.send('textDocument/didOpen', {textDocument: {uri, version: 1, languageId: 'zinc', text}});
  let result = await s.read(m => m.method === 'textDocument/publishDiagnostics');
  assert.ok(result.params.diagnostics.some(d => d.code === 'import'));
  s.send('textDocument/definition', {textDocument: {uri}, position: {line: 1, character: 7}}, 1);
  assert.equal((await s.read(m => m.id === 1)).result, null);
  fs.mkdirSync(path.join(workspace, 'package'));
  fs.writeFileSync(path.join(workspace, 'package/zinc.toml'), '[package]\nname = "external"\nversion = "0.1.0"\nentry = "lib.zn"\n');
  fs.symlinkSync(path.join(outside, 'lib.zn'), path.join(workspace, 'package/lib.zn'));
  fs.writeFileSync(path.join(workspace, 'zinc.toml'), '[dependencies]\nexternal = { path = "./package" }\n');
  s.send('textDocument/didSave', {textDocument: {uri}});
  result = await s.read(m => m.method === 'textDocument/publishDiagnostics');
  assert.ok(result.params.diagnostics.some(d => d.code === 'import'));
  s.send('textDocument/definition', {textDocument: {uri}, position: {line: 1, character: 7}}, 2);
  assert.equal((await s.read(m => m.id === 2)).result, null);
  s.send('shutdown', null, 3); await s.read(m => m.id === 3); s.send('exit');
  assert.equal((await s.exited).code, 0);
});

test('facade chains preserve origins, renames, privacy, ambiguity and open overlays', {timeout: 15000}, async t => {
  const fs = require('node:fs'), os = require('node:os');
  const {pathToFileURL} = require('node:url');
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-facade-'));
  t.after(() => fs.rmSync(root, {recursive: true, force: true}));
  function put(name, text) {
    const file = path.join(root, name); fs.mkdirSync(path.dirname(file), {recursive: true}); fs.writeFileSync(file, text);
    return pathToFileURL(file).href;
  }
  const implementation = "pub fn add [int n] int [ = n ]\nfn hidden [] int [ = 0 ]\npub struct Point [pub int x]\n";
  const origin = put('impl.zn', implementation);
  put('middle.zn', "pub use './impl.zn' only [add as sum, Point as Coordinate]\nfn sum [] int [ = 9 ]\n");
  put('outer.zn', "pub use './middle' only [sum as total, Coordinate as Position]\n");
  put('other.zn', 'pub fn add [] int [ = 2 ]\n');
  put('ambiguous.zn', "pub use './impl.zn' only [add as clash]\npub use './other.zn' only [add as clash]\n");
  put('diamond.zn', "pub use './middle.zn' only [sum as value]\npub use './impl.zn' only [add as value]\n");
  put('private.zn', "pub use './impl.zn' only [hidden]\n");
  put('plain.zn', "use './impl.zn' as hidden\npub fn own [] int [ = 0 ]\n");
  put('cycle-a.zn', "pub use './cycle-b.zn' only [loop]\n");
  put('cycle-b.zn', "pub use './cycle-a.zn' only [loop]\n");
  put('invalid.zn', "pub use './impl.zn' as wrong only [add]\n");
  const uri = pathToFileURL(path.join(root, 'main.zn')).href;
  const s = session(t);
  s.send('initialize', {rootUri: pathToFileURL(root).href}, 0); await s.read(m => m.id === 0);
  let version = 0, id = 0;
  async function edit(text) {
    const first = version++ === 0;
    s.send(first ? 'textDocument/didOpen' : 'textDocument/didChange', first ?
      {textDocument: {uri, version, languageId: 'zinc', text}} : {textDocument: {uri, version}, contentChanges: [{text}]});
    return (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === version)).params.diagnostics;
  }
  async function query(method, line, character) {
    s.send(`textDocument/${method}`, {textDocument: {uri}, position: {line, character}}, ++id);
    return (await s.read(m => m.id === id)).result;
  }
  assert.deepEqual(await edit("use './outer.zn' as api\napi.total [1]\napi.Position [1]\napi.\n"), []);
  let definition = await query('definition', 1, 6);
  assert.equal(definition.uri, origin);
  assert.deepEqual(definition.range.start, {line: 0, character: 7});
  assert.equal((await query('definition', 2, 6)).range.start.line, 2);
  assert.match((await query('hover', 1, 6)).contents.value, /^fn add/);
  assert.deepEqual((await query('completion', 3, 4)).map(x => x.label).sort(), ['Position', 'total']);
  s.send('textDocument/didOpen', {textDocument: {uri: origin, languageId: 'zinc', version: 1, text: '# overlay\n' + implementation}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === origin);
  assert.equal((await query('definition', 1, 6)).range.start.line, 1);
  s.send('textDocument/didChange', {textDocument: {uri: origin, version: 2}, contentChanges: [{text: 'pub fn different [] int [ = 1 ]\n'}]});
  const unavailable = await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri &&
    m.params.diagnostics.some(d => d.code === 'facade'));
  assert.ok(unavailable.params.diagnostics.some(d => d.message.includes('unavailable/private')));
  assert.equal(await query('definition', 1, 6), null, 'do not retain a stale facade export after edits');
  s.send('textDocument/didClose', {textDocument: {uri: origin}});
  await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === origin);
  assert.equal((await query('definition', 1, 6)).range.start.line, 0);
  assert.deepEqual(await edit("use './outer.zn' as api only [total as run]\napi.run [1]\napi.Position [1]\napi.\n"), []);
  assert.equal((await query('definition', 1, 6)).uri, origin);
  assert.equal(await query('definition', 2, 6), null);
  assert.deepEqual((await query('completion', 3, 4)).map(x => x.label), ['run']);
  let diagnostics = await edit("use './ambiguous.zn' as api\napi.clash []\napi.\n");
  assert.ok(diagnostics.some(d => d.message.includes('Ambiguous facade export')));
  assert.equal(await query('definition', 1, 6), null);
  assert.deepEqual(await query('completion', 2, 4), []);
  assert.deepEqual(await edit("use './diamond.zn' as api\napi.value [1]\napi.\n"), []);
  assert.equal((await query('definition', 1, 6)).uri, origin);
  assert.deepEqual((await query('completion', 2, 4)).map(x => x.label), ['value']);
  diagnostics = await edit("use './private.zn' as api\napi.hidden []\n");
  assert.ok(diagnostics.some(d => d.message.includes('unavailable/private')));
  assert.equal(await query('definition', 1, 6), null);
  assert.deepEqual(await edit("use './plain.zn' as api\napi.\n"), []);
  assert.deepEqual((await query('completion', 1, 4)).map(x => x.label), ['own'], 'ordinary imports must not leak into the public facade API');
  diagnostics = await edit("use './cycle-a.zn' as api\napi.loop []\n");
  assert.ok(diagnostics.some(d => d.message.includes('cycle')));
  assert.equal(await query('definition', 1, 6), null);
  diagnostics = await edit("use './invalid.zn' as api\n");
  assert.ok(diagnostics.some(d => d.message.includes('cannot have a module alias')));
  for (let i = 0; i <= 17; i++) put(`deep-${i}.zn`, i === 17 ? 'pub fn value [] int [ = 1 ]\n' :
    `pub use './deep-${i + 1}.zn' only [value]\n`);
  diagnostics = await edit("use './deep-0.zn' as api\napi.value []\n");
  assert.ok(diagnostics.some(d => d.message.includes('depth exceeds')));
  assert.equal(await query('definition', 1, 6), null);
  const outside = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-facade-outside-'));
  t.after(() => fs.rmSync(outside, {recursive: true, force: true}));
  fs.writeFileSync(path.join(outside, 'secret.zn'), 'pub fn leaked [] int [ = 1 ]\n');
  const escape = path.relative(root, path.join(outside, 'secret.zn'));
  put('blocked.zn', `pub use '${escape}' only [leaked]\n`);
  diagnostics = await edit("use './blocked.zn' as api\napi.leaked []\n");
  assert.ok(diagnostics.some(d => d.code === 'facade' && d.message.includes('unavailable')));
  assert.equal(await query('definition', 1, 6), null);
  let wide = '';
  for (let i = 0; i < 32; i++) {
    put(`wide/leaf-${i}.zn`, 'pub fn value [] int [ = 1 ]\n');
    put(`wide/mid-${i}.zn`, `pub use './leaf-${i}.zn' only [value as f${i}]\n`);
    wide += `pub use './wide/mid-${i}.zn' only [f${i}]\n`;
  }
  put('wide.zn', wide);
  diagnostics = await edit("use './wide.zn' as api\napi.f0 []\n");
  assert.ok(diagnostics.some(d => d.message.includes('module budget')));
  assert.equal(await query('definition', 1, 5), null);
  for (let i = 0; i < 9; i++) put(`edges-${i}.zn`,
    Array.from({length: 32}, () => `pub use './edges-${i + 1}.zn' only [value]\n`).join(''));
  put('edges-9.zn', 'pub fn value [] int [ = 1 ]\n');
  diagnostics = await edit("use './edges-0.zn' as api\napi.value []\n");
  assert.ok(diagnostics.some(d => d.message.includes('256 edges')));
  assert.equal(await query('definition', 1, 6), null);
  s.send('shutdown', null, ++id); await s.read(m => m.id === id); s.send('exit');
  assert.equal((await s.exited).code, 0);
});

test('real compiler diagnostics reach unsaved LSP buffers without changing source',
  {skip: !process.env.ZINC_TEST_COMPILER, timeout: 15000}, async t => {
    const fs = require('node:fs'), os = require('node:os');
    const {pathToFileURL} = require('node:url');
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-real-check-'));
    t.after(() => fs.rmSync(root, {recursive: true, force: true}));
    const file = path.join(root, 'main.zn'), uri = pathToFileURL(file).href;
    const original = 'fn main [] int [ = 0 ]\n';
    fs.writeFileSync(file, original);
    const s = session(t);
    s.send('initialize', {rootUri: pathToFileURL(root).href,
      initializationOptions: {trusted: true, compilerPath: process.env.ZINC_TEST_COMPILER}}, 0);
    await s.read(m => m.id === 0);
    s.send('textDocument/didOpen', {textDocument: {uri, version: 1, languageId: 'zinc',
      text: "fn main [] int [\n    str text = 'Монгол 😀'\n    int answer = text\n    = 0\n]\n"}});
    const bad = (await s.read(m => m.method === 'textDocument/publishDiagnostics' &&
      m.params.version === 1 && m.params.diagnostics.some(d => d.source === 'zincc'))).params;
    assert.ok(bad.diagnostics.some(d => d.message.includes('type mismatch') && d.range.start.line === 2));
    assert.equal(fs.readFileSync(file, 'utf8'), original);
    s.send('textDocument/didChange', {textDocument: {uri, version: 2}, contentChanges: [{text: original}]});
    // One immediate structural publication, then the successful compiler result.
    for (let i = 0; i < 2; i++) {
      const clean = (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.version === 2)).params;
      assert.deepEqual(clean.diagnostics, []);
    }
    // A quick correction cancels the pending check for the bad intermediate edit.
    s.send('textDocument/didChange', {textDocument: {uri, version: 3}, contentChanges: [{text: '['}]});
    s.send('textDocument/didChange', {textDocument: {uri, version: 4}, contentChanges: [{text: original}]});
    for (let i = 0; i < 2; i++) {
      const clean = (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.version === 4)).params;
      assert.deepEqual(clean.diagnostics, []);
    }
    const depFile = path.join(root, 'dependency.zn'), depUri = pathToFileURL(depFile).href;
    fs.writeFileSync(depFile, 'pub fn answer [] int [ = 1 ]');
    s.send('textDocument/didOpen', {textDocument: {uri: depUri, version: 1, languageId: 'zinc',
      text: 'pub fn answer [] int [ = 99 ]'}});
    await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === depUri);
    s.send('textDocument/didChange', {textDocument: {uri, version: 5},
      contentChanges: [{text: "fn main [] int [\n int bad = 'wrong'\n = 0\n]\n"}]});
    await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri && m.params.version === 5);
    const latest = (await s.read(m => m.method === 'textDocument/publishDiagnostics' &&
      m.params.uri === uri && m.params.version === 5 && m.params.diagnostics.some(d => d.source === 'zincc'))).params;
    assert.ok(latest.diagnostics.some(d => d.message.includes('type mismatch')),
      'an unrelated unsaved file no longer disables compiler checking');
    const warningSource = fs.readFileSync(path.join(__dirname, 'core', 'warn_bytes_partial_free.zn'), 'utf8');
    s.send('textDocument/didChange', {textDocument: {uri, version: 6}, contentChanges: [{text: warningSource}]});
    const warned = (await s.read(m => m.method === 'textDocument/publishDiagnostics' && m.params.uri === uri &&
      m.params.version === 6 && m.params.diagnostics.some(d => d.source === 'zincc'))).params;
    assert.deepEqual(warned.diagnostics.filter(d => d.source === 'zincc').map(d => d.severity), [2, 2]);
    assert.equal(fs.readFileSync(file, 'utf8'), original);
    s.send('shutdown', null, 1); await s.read(m => m.id === 1); s.send('exit');
    assert.equal((await s.exited).code, 0);
  });

test('one compiler snapshot includes unsaved dependencies and routes diagnostics to their own versions',
  {skip: !process.env.ZINC_TEST_COMPILER, timeout: 15000}, async t => {
    const fs = require('node:fs'), os = require('node:os');
    const {pathToFileURL} = require('node:url');
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-multi-check-'));
    t.after(() => fs.rmSync(root, {recursive: true, force: true}));
    const file = path.join(root, 'main.zn'), dependency = path.join(root, 'dep.zn');
    const uri = pathToFileURL(file).href, depUri = pathToFileURL(dependency).href;
    const mainText = "use './dep' as dep\nfn main [] int [ = dep.answer [] ]\n";
    const depText = 'pub fn answer [] int [ = 42 ]\n';
    fs.writeFileSync(file, mainText); fs.writeFileSync(dependency, depText);
    const s = session(t);
    s.send('initialize', {rootUri: pathToFileURL(root).href,
      initializationOptions: {trusted: true, compilerPath: process.env.ZINC_TEST_COMPILER}}, 0);
    await s.read(m => m.id === 0);
    function diagnostics(target, version, predicate = () => true) {
      return s.read(m => m.method === 'textDocument/publishDiagnostics' &&
        m.params.uri === target && m.params.version === version && predicate(m.params.diagnostics));
    }
    s.send('textDocument/didOpen', {textDocument: {uri, version: 1, languageId: 'zinc', text: mainText}});
    for (let i = 0; i < 2; i++) assert.deepEqual((await diagnostics(uri, 1)).params.diagnostics, []);
    s.send('textDocument/didOpen', {textDocument: {uri: depUri, version: 1, languageId: 'zinc',
      text: "pub fn answer [] str [ = 'unsaved' ]\n"}});
    const caller = await diagnostics(uri, 1, ds => ds.some(d => d.source === 'zincc'));
    assert.ok(caller.params.diagnostics.some(d => d.range.start.line === 1 && d.message.includes('type mismatch')),
      'a changed dependency rechecks its importer against the unsaved return type');
    const mainFixed = "use './dep' as dep\nfn main [] int [\n str value = dep.answer []\n = str.len value\n]\n";
    s.send('textDocument/didChange', {textDocument: {uri, version: 2}, contentChanges: [{text: mainFixed}]});
    for (let i = 0; i < 2; i++) assert.deepEqual((await diagnostics(uri, 2)).params.diagnostics, []);
    s.send('textDocument/didChange', {textDocument: {uri: depUri, version: 2},
      contentChanges: [{text: 'pub fn answer [] str [ = 42 ]\n'}]});
    const imported = await diagnostics(depUri, 2, ds => ds.some(d => d.source === 'zincc'));
    assert.ok(imported.params.diagnostics.some(d => d.code === 'compiler' && d.range.start.line === 0 &&
      d.message.includes('type mismatch')), 'dependency error is located on its own buffer, not summarized on entry');
    s.send('textDocument/didChange', {textDocument: {uri: depUri, version: 3},
      contentChanges: [{text: "pub fn answer [] str [ = 'fixed' ]\n"}]});
    for (let i = 0; i < 2; i++) assert.deepEqual((await diagnostics(depUri, 3)).params.diagnostics, []);
    s.send('textDocument/didClose', {textDocument: {uri: depUri}});
    const disk = await diagnostics(uri, 2, ds => ds.some(d => d.source === 'zincc'));
    assert.ok(disk.params.diagnostics.some(d => d.message.includes('type mismatch')),
      'closing the dependency restores its on-disk integer signature');
    assert.equal(fs.readFileSync(file, 'utf8'), mainText);
    assert.equal(fs.readFileSync(dependency, 'utf8'), depText);
    s.send('shutdown', null, 1); await s.read(m => m.id === 1); s.send('exit');
    assert.equal((await s.exited).code, 0);
  });

test('zinc lsp starts the language server over stdio', async () => {
  const {spawn} = require('node:child_process');
  const launcher = require('node:path').resolve(__dirname, '../bin/zinc');
  const child = spawn(launcher, ['lsp'], {stdio: ['pipe', 'pipe', 'inherit']});
  const body = JSON.stringify({jsonrpc: '2.0', id: 1, method: 'initialize', params: {rootUri: null, capabilities: {}}});
  child.stdin.write(`Content-Length: ${Buffer.byteLength(body)}\r\n\r\n${body}`);
  const reply = await new Promise((resolve, reject) => {
    let text = '';
    child.on('error', reject);
    child.on('exit', code => reject(Error(`exited ${code}`)));
    child.stdout.on('data', data => { text += data; if (text.includes('"capabilities"')) resolve(text); });
  });
  child.kill();
  require('node:assert/strict').match(reply, /"id":1/);
});
