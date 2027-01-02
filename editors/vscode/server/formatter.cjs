'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {execFile} = require('node:child_process');

// Use an explicit formatter, or the zinc-fmt that sits next to the compiler.
function formatterPath(options) {
  if (options?.trusted !== true) return null;
  const usable = file => {
    try { return path.isAbsolute(file) && fs.statSync(file).isFile() ? file : null; } catch { return null; }
  };
  if (typeof options.formatterPath === 'string' && options.formatterPath) return usable(options.formatterPath);
  if (typeof options.compilerPath !== 'string' || !path.isAbsolute(options.compilerPath)) return null;
  const directory = path.dirname(options.compilerPath);
  return usable(path.join(directory, 'zinc-fmt')) || usable(path.join(directory, 'zinc-fmt.exe'));
}

const visible = text => text.replace(/\s+/g, '');

// Format a private snapshot. The formatter may only change whitespace.
function format(program, text, done) {
  let temp;
  const finish = (error, result) => {
    if (temp) fs.rmSync(temp, {recursive: true, force: true});
    done(error, result);
  };
  try {
    temp = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-fmt-'));
    const file = path.join(temp, 'source.zn');
    fs.writeFileSync(file, text, {mode: 0o600});
    execFile(program, ['--stdout', file], {encoding: 'utf8', timeout: 10000, maxBuffer: 16 * 1024 * 1024, windowsHide: true},
      (error, stdout) => {
        if (error) { finish(new Error('zinc-fmt failed or timed out')); return; }
        const result = text.includes('\r\n') ? stdout.replace(/\r?\n/g, '\r\n') : stdout;
        if (visible(result) !== visible(text)) { finish(new Error('zinc-fmt changed more than whitespace; the file was left alone')); return; }
        finish(null, result);
      });
  } catch (error) { finish(error); }
}
module.exports = {format, formatterPath};
