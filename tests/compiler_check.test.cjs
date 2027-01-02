'use strict';
const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const compiler = process.env.ZINC_TEST_COMPILER;

test('structured lifetime warnings preserve successful check status', {skip: !compiler}, () => {
  const source = path.join(__dirname, 'core', 'warn_bytes_partial_free.zn');
  const result = spawnSync(compiler, ['--check-json', source], {encoding: 'utf8', timeout: 10000});
  assert.equal(result.status, 0, result.stdout || result.stderr);
  const report = JSON.parse(result.stdout);
  assert.equal(report.ok, true);
  assert.deepEqual(report.diagnostics.map(d => [d.severity, d.line]), [[2, 5], [2, 13]]);
});

test('native compiler accepts bare multi-parameter and grouped nested calls used by signature hints',
  {skip: !compiler, timeout: 15000}, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-check-calls-'));
    t.after(() => fs.rmSync(root, {recursive: true, force: true}));
    fs.writeFileSync(path.join(root, 'source.zn'), 'pub fn combine [int first, str second] int [ = first ]\n');
    fs.writeFileSync(path.join(root, 'api.zn'), "pub use './source' only [combine as total]\n");
    const source = path.join(root, 'main.zn');
    fs.writeFileSync(source, "use './api' as api\nfn main [] int [\n = api.total [api.total 1, 'nested, value'], 'outer, value'\n]\n");
    const result = spawnSync(compiler, ['--check-json', source], {cwd: root, encoding: 'utf8', timeout: 10000,
      maxBuffer: 2 * 1024 * 1024, env: {...process.env, ZINC_BACKEND: 'native'}});
    assert.equal(result.error, undefined); assert.equal(result.stderr, '');
    assert.equal(result.status, 0, result.stdout);
    assert.deepEqual(JSON.parse(result.stdout), {version: 1, ok: true, diagnostics: []});
  });

test('native struct field visibility agrees with editor navigation rules',
  {skip: !compiler, timeout: 15000}, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-check-fields-'));
    t.after(() => fs.rmSync(root, {recursive: true, force: true}));
    fs.writeFileSync(path.join(root, 'impl.zn'), "pub struct Point [\n pub int x\n int secret\n]\npub Point origin = Point [7, 9]\n");
    fs.writeFileSync(path.join(root, 'api.zn'), "pub use './impl' only [Point as Position, origin as center]\n");
    fs.writeFileSync(path.join(root, 'legacy.zn'), 'struct Old [int value]\nOld item = Old [11]\n');
    const source = path.join(root, 'main.zn');
    function check(text) {
      fs.writeFileSync(source, text);
      const result = spawnSync(compiler, ['--check-json', source], {cwd: root, encoding: 'utf8', timeout: 10000,
        maxBuffer: 2 * 1024 * 1024, env: {...process.env, ZINC_BACKEND: 'native'}});
      assert.equal(result.error, undefined); assert.equal(result.stderr, '');
      assert.ok([0, 1].includes(result.status), result.stdout);
      return JSON.parse(result.stdout);
    }
    assert.equal(check("use './api' as api\nfn read [api.Position point] int [ = point.x ]\nfn main [] int [ = api.center.x ]\n").ok, true);
    let result = check("use './api' as api\nfn read [api.Position point] int [ = point.secret ]\nfn main [] int [ = 0 ]\n");
    assert.equal(result.ok, false);
    assert.ok(result.diagnostics.some(d => d.message.includes('private struct field')));
    result = check("use './legacy' as old\nfn main [] int [ = old.item.value ]\n");
    assert.equal(result.ok, true);
    assert.equal(check('struct Local [int secret]\nfn read [Local value] int [ = value.secret ]\nfn main [] int [ = 0 ]\n').ok, true);
  });

test('native structured check: errors, overlays, imports and no output/execution',
  {skip: !compiler, timeout: 30000}, t => {
    const root = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-check-"Ж-'));
    t.after(() => fs.rmSync(root, {recursive: true, force: true}));
    const source = path.join(root, 'main.zn');
    const overlay = path.join(root, 'overlay.zn');
    const valid = 'fn main [] int [ = 0 ]\n';
    fs.writeFileSync(source, valid);
    function check(file = source, snapshot, overlays) {
      const before = fs.readdirSync(root).sort();
      const extra = overlays ? ['--overlays', ...overlays.flat()] : snapshot ? [snapshot] : [];
      const result = spawnSync(compiler, ['--check-json', file, ...extra],
        {cwd: root, encoding: 'utf8', timeout: 10000, maxBuffer: 2 * 1024 * 1024,
          env: {...process.env, ZINC_BACKEND: 'native'}});
      assert.equal(result.error, undefined);
      assert.equal(result.stderr, '');
      assert.ok([0, 1].includes(result.status), result.stdout);
      const value = JSON.parse(result.stdout);
      assert.equal(value.version, 1);
      assert.equal(value.ok, result.status === 0);
      assert.deepEqual(fs.readdirSync(root).sort(), before, 'check must not write IR/executable/dependency outputs');
      return value;
    }
    assert.deepEqual(check(), {version: 1, ok: true, diagnostics: []});
    fs.writeFileSync(overlay, "fn main [] int [\n    str text = 'Монгол 😀'\n    int answer = text\n    = 0\n]\n");
    let value = check(source, overlay);
    assert.equal(value.ok, false);
    assert.ok(value.diagnostics.some(d => d.message.includes('type mismatch')));
    const item = value.diagnostics.find(d => d.message.includes('type mismatch'));
    assert.equal(item.file, source); assert.equal(item.line, 2);
    assert.ok(item.byteStart >= 0 && item.byteEnd >= item.byteStart);
    assert.equal(fs.readFileSync(source, 'utf8'), valid, 'unsaved check must preserve real source');
    fs.writeFileSync(overlay, valid);
    assert.equal(check(source, overlay).ok, true);
    fs.writeFileSync(path.join(root, 'dep.zn'), 'pub fn answer [] int [ = 42 ]\n');
    fs.writeFileSync(overlay, "use './dep.zn' as dep\nfn main [] int [ = dep.answer [] ]\n");
    assert.equal(check(source, overlay).ok, true, 'overlay imports resolve relative to original entry, not snapshot');
    fs.writeFileSync(path.join(root, 'dep.zn'), "pub fn answer [] int [ = 'wrong' ]\n");
    value = check(source, overlay);
    assert.equal(value.ok, false);
    assert.ok(value.diagnostics.some(d => d.file === path.join(root, 'dep.zn')));
    fs.writeFileSync(overlay, "use './absent.zn'\nfn main [] int [ = 0 ]\n");
    value = check(source, overlay);
    assert.equal(value.ok, false);
    assert.ok(value.diagnostics.some(d => d.message.includes('cannot read module')));
    assert.equal(check(path.join(root, 'missing.zn')).ok, false);
    const sentinel = path.join(root, 'executed');
    fs.writeFileSync(overlay, `fn main [] int [\n    fs.write_text '${sentinel}', 'bad'\n    = 0\n]\n`);
    assert.equal(check(source, overlay).ok, true);
    assert.equal(fs.existsSync(sentinel), false, 'type checking must not execute source code');
    assert.equal(fs.readFileSync(source, 'utf8'), valid);
    const declarations = Array.from({length: 35}, (_, i) => `int bad_${i} = 'wrong'`).join('\n');
    fs.writeFileSync(overlay, `fn main [] int [\n${declarations}\n= 0\n]\n`);
    value = check(source, overlay);
    assert.equal(value.ok, false);
    assert.equal(value.diagnostics.length, 20, 'machine diagnostics retain the bounded compiler error cap');
    const dependency = path.join(root, 'dep.zn'), dependencySnapshot = path.join(root, 'dep-buffer.zn');
    fs.writeFileSync(dependency, 'pub fn answer [] int [ = 42 ]\n');
    fs.writeFileSync(dependencySnapshot, "pub fn answer [] str [ = 'unsaved' ]\n");
    fs.writeFileSync(overlay, "use './dep' as dep\nfn main [] int [\n str answer = dep.answer []\n = 0\n]\n");
    const pair = [[source, overlay], [dependency, dependencySnapshot]];
    assert.equal(check(source, undefined, pair).ok, true, 'entry and imported module use the same unsaved snapshot set');
    assert.equal(check(source, overlay).ok, false, 'disk dependency alone has a different type');
    fs.writeFileSync(dependencySnapshot, 'pub fn answer [] str [ = 42 ]\n');
    value = check(source, undefined, pair);
    assert.ok(value.diagnostics.some(d => d.file === dependency && d.message.includes('type mismatch')));
    const fresh = path.join(root, 'fresh module.zn');
    fs.writeFileSync(dependencySnapshot, 'pub fn answer [] int [ = 42 ]\n');
    fs.writeFileSync(overlay, "use './fresh module' as dep\nfn main [] int [ = dep.answer [] ]\n");
    assert.equal(check(source, undefined, [[source, overlay], [fresh, dependencySnapshot]]).ok, true,
      'extensionless import can resolve a new unsaved module, including spaces in its identity');
    assert.equal(fs.existsSync(fresh), false);
    assert.equal(fs.readFileSync(dependency, 'utf8'), 'pub fn answer [] int [ = 42 ]\n');
    assert.equal(fs.readFileSync(source, 'utf8'), valid);
    const invalidOverlayArgs = [
      ['--check-json', source, '--overlays', source],
      ['--check-json', source, '--overlays', source, overlay, source, overlay],
      ['--check-json', source, '--overlays', 'relative.zn', overlay],
      ['--check-json', source, '--overlays', ...Array.from({length: 65}, (_, i) => [path.join(root, `f${i}.zn`), overlay]).flat()],
    ];
    for (const args of invalidOverlayArgs) {
      assert.equal(spawnSync(compiler, args, {cwd: root, encoding: 'utf8', timeout: 10000}).status, 2);
    }
    for (const args of [[], ['--check-json'], ['--check-json', source, overlay, 'extra']]) {
      const usage = spawnSync(compiler, args, {cwd: root, encoding: 'utf8', timeout: 10000});
      assert.equal(usage.status, 2, 'invalid argument counts return usage status, not a crash');
    }
  });
