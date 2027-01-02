'use strict';
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const {fileURLToPath} = require('node:url');
const {execFile} = require('node:child_process');

function bytePosition(text, line, byte) {
  const lines = text.split('\n');
  if (!Number.isInteger(line) || line < 0 || line >= lines.length || !Number.isInteger(byte) || byte < 0) return null;
  const value = lines[line].replace(/\r$/, '');
  let count = 0, character = 0;
  for (const point of value) {
    const size = Buffer.byteLength(point);
    if (count + size > byte) break;
    count += size; character += point.length;
  }
  return {line, character};
}

function compilerDiagnostics(result, file, text) {
  if (!result || result.version !== 1 || typeof result.ok !== 'boolean' ||
      !Array.isArray(result.diagnostics) || result.diagnostics.length > 20) throw new Error('Unsupported compiler diagnostic schema');
  const diagnostics = result.diagnostics.map(item => {
    if (!item || typeof item.file !== 'string' || typeof item.message !== 'string' || ![1, 2].includes(item.severity) ||
        !Number.isInteger(item.line) || !Number.isInteger(item.byteStart) || !Number.isInteger(item.byteEnd) ||
        item.line < 0 || item.byteStart < 0 || item.byteEnd < item.byteStart) throw new Error('Invalid compiler diagnostic');
    const same = path.resolve(item.file) === file;
    const start = same ? bytePosition(text, item.line, item.byteStart) : {line: 0, character: 0};
    const end = same ? bytePosition(text, item.line, item.byteEnd) : start;
    if (!start || !end) throw new Error('Compiler diagnostic is outside the document');
    return {range: {start, end}, severity: item.severity, source: 'zincc', code: same ? 'compiler' : 'dependency',
      message: same ? item.message : `Dependency ${item.file}:${item.line + 1}: ${item.message}`};
  });
  if (result.ok === diagnostics.some(item => item.severity === 1)) throw new Error('Inconsistent compiler diagnostic result');
  return diagnostics;
}

class CompilerChecker {
  constructor(options, publish, log) {
    this.path = options?.trusted === true && typeof options.compilerPath === 'string' &&
      path.isAbsolute(options.compilerPath) ? options.compilerPath : null;
    this.publish = publish; this.log = log; this.job = null;
  }
  cancel() {
    const job = this.job; this.job = null;
    if (!job) return;
    clearTimeout(job.timer);
    if (job.child) job.child.kill();
    if (job.temp) fs.rmSync(job.temp, {recursive: true, force: true});
  }
  schedule(uri, document, current, snapshots = new Map([[uri, document]])) {
    this.cancel();
    if (!this.path) return;
    let file;
    try { file = fileURLToPath(uri); } catch { return; }
    const job = {}; this.job = job;
    job.timer = setTimeout(() => {
      if (this.job !== job || !current()) return;
      let temp;
      try {
        temp = fs.mkdtempSync(path.join(os.tmpdir(), 'zinc-lsp-check-'));
        job.temp = temp;
        const args = ['--check-json', file, '--overlays'];
        const sources = new Map();
        let total = 0;
        for (const [sourceUri, source] of snapshots) {
          let original;
          try { original = fileURLToPath(sourceUri); } catch { continue; }
          if (source.text.length > 2 * 1024 * 1024) throw new Error('Snapshot file exceeds the editor analysis limit');
          if (sources.has(original)) throw new Error('Duplicate source identity in snapshot');
          total += Buffer.byteLength(source.text);
          if (sources.size >= 64 || total > 16 * 1024 * 1024) throw new Error('Snapshot exceeds 64 files or 16 MiB');
          if (/[\r\n]/.test(original)) throw new Error('Newlines in source paths are not supported by the compiler module markers');
          const snapshot = path.join(temp, `${sources.size}.zn`);
          fs.writeFileSync(snapshot, source.text, {mode: 0o600});
          sources.set(original, {uri: sourceUri, document: source});
          args.push(original, snapshot);
        }
        job.child = execFile(this.path, args,
          {encoding: 'utf8', timeout: 10000, maxBuffer: 2 * 1024 * 1024, windowsHide: true,
            env: {...process.env, ZINC_BACKEND: 'llvm'}}, (error, stdout) => {
            try {
              if (this.job !== job || !current()) return;
              if (error && error.code !== 1) throw new Error('Compiler check failed, timed out, or exceeded its output limit');
              const result = JSON.parse(stdout);
              // Validate the full envelope before routing individual diagnostics.
              compilerDiagnostics(result, file, document.text);
              if ((result.ok && error) || (!result.ok && !error)) throw new Error('Compiler exit status does not match diagnostic schema');
              const grouped = new Map([...sources].map(([original]) => [original, []]));
              for (const item of result.diagnostics) {
                const original = sources.has(path.resolve(item.file)) ? path.resolve(item.file) : file;
                const source = sources.get(original);
                const single = {version: 1, ok: item.severity === 2, diagnostics: [item]};
                grouped.get(original).push(...compilerDiagnostics(single, original, source.document.text));
              }
              for (const [original, source] of sources) {
                this.publish(source.uri, source.document.version,
                  [...source.document.analysis.diagnostics, ...(source.document.importDiagnostics || []), ...grouped.get(original)]);
              }
            } catch (failure) { this.log(`Zinc compiler diagnostics unavailable: ${failure.message}`); }
            finally {
              fs.rmSync(temp, {recursive: true, force: true});
              if (this.job === job) this.job = null;
            }
          });
      } catch (failure) {
        if (temp) fs.rmSync(temp, {recursive: true, force: true});
        if (this.job === job) { this.job = null; this.log(`Zinc compiler diagnostics unavailable: ${failure.message}`); }
      }
    }, 300);
  }
}
module.exports = {CompilerChecker, compilerDiagnostics, bytePosition};
