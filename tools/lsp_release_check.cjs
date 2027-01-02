#!/usr/bin/env node
'use strict';

// Verification only: no bootstrap, install, publishing, or source rewriting.
const fs = require('node:fs');
const path = require('node:path');
const {spawnSync} = require('node:child_process');
const root = path.resolve(__dirname, '..');
const compiler = process.env.ZINC_TEST_COMPILER;

function stop(message) { console.error(message); process.exit(1); }
if (!compiler || !path.isAbsolute(compiler)) {
  stop('Set ZINC_TEST_COMPILER to an absolute trusted compiler path supporting --check-json and --overlays. No compiler was built or installed.');
}
try {
  if (!fs.statSync(compiler).isFile()) throw new Error('not a regular file');
  fs.accessSync(compiler, fs.constants.X_OK);
} catch { stop('ZINC_TEST_COMPILER must name an existing executable file.'); }

function run(label, command, args, env = {}) {
  console.log(`\n${label}`);
  const result = spawnSync(command, args, {cwd: root, encoding: 'utf8',
    timeout: 60000, maxBuffer: 8 * 1024 * 1024, env: {...process.env, ...env}});
  if (result.stdout) process.stdout.write(result.stdout);
  if (result.stderr) process.stderr.write(result.stderr);
  if (result.error || result.status !== 0) stop(`${label}: FAILED (${result.error?.message || result.status || result.signal})`);
  return result.stdout;
}

for (const file of ['editors/vscode/extension.cjs', 'editors/vscode/server/server.cjs',
  'editors/vscode/server/compiler.cjs', 'editors/vscode/server/packages.cjs']) {
  run(`Syntax: ${file}`, process.execPath, ['--check', file]);
}
run('Installed extension dependencies (offline)', 'npm', ['ls', '--prefix', 'editors/vscode', '--omit=dev', '--depth=0']);
const tap = run('LSP + real compiler regression suite (no skipped tests)', process.execPath,
  ['--test', '--test-reporter=tap', 'tests/compiler_check.test.cjs', 'tests/lsp.test.cjs']);
if (!/^# tests [1-9]\d*$/m.test(tap) || !/^# skipped 0$/m.test(tap) ||
    !/^# fail 0$/m.test(tap) || !/^# cancelled 0$/m.test(tap)) {
  stop('Regression suite did not report a nonempty, failure-free, skip-free run.');
}
const fixture = run('Editor walkthrough fixture: native type check', compiler,
  ['--check-json', path.join(root, 'examples/editor/main.zn')], {ZINC_BACKEND: 'native'});
try {
  const value = JSON.parse(fixture);
  if (value.version !== 1 || value.ok !== true || !Array.isArray(value.diagnostics) || value.diagnostics.length) throw new Error('not clean');
} catch { stop('Editor fixture did not produce a clean structured compiler result.'); }
run('Grammar and six executable snippet defaults', 'sh', ['tests/editor_support.sh'], {ZINCC: compiler});
run('Whitespace check', 'git', ['diff', '--check']);
console.log('\nAUTOMATED GATES PASSED. This does not verify the editor UI. Complete docs/LSP_V0_1_CHECKLIST.md before release.');
