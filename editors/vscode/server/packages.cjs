'use strict';
const path = require('node:path');

// Zinc's documented, deliberately small manifest form, not a general TOML
// parser. Unsupported input fails closed instead of guessing dependencies.
function manifest(text) {
  const result = {package: {}, dependencies: new Map()};
  let section = '';
  for (const raw of text.split(/\r?\n/)) {
    let quoted = false, end = raw.length;
    for (let i = 0; i < raw.length; i++) {
      if (raw[i] === '"') quoted = !quoted;
      if (raw[i] === '#' && !quoted) { end = i; break; }
    }
    const line = raw.slice(0, end).trim();
    if (!line) continue;
    const header = /^\[([a-z][a-z0-9_-]*)\]$/.exec(line);
    if (header) { section = header[1]; continue; }
    if (!['package', 'dependencies'].includes(section)) continue;
    const assignment = /^([a-z][a-z0-9_-]*)\s*=\s*(.*)$/.exec(line);
    if (!assignment) return null;
    const [, key, value] = assignment;
    if (section === 'package') {
      const plain = /^"([^"\\]*)"$/.exec(value);
      if (!plain || Object.hasOwn(result.package, key)) return null;
      result.package[key] = plain[1];
    } else {
      if (result.dependencies.has(key) || !value.startsWith('{') || !value.endsWith('}')) return null;
      const fields = {};
      let rest = value.slice(1, -1).trim();
      while (rest) {
        const field = /^(path|git|tag|version)\s*=\s*"([^"\\]*)"\s*(,|$)/.exec(rest);
        if (!field || Object.hasOwn(fields, field[1])) return null;
        fields[field[1]] = field[2]; rest = rest.slice(field[0].length).trim();
      }
      result.dependencies.set(key, fields);
    }
  }
  return result;
}

function resolvePackage(importer, name, entry, read) {
  const error = message => ({error: message});
  if (!/^[a-z][a-z0-9-]*$/.test(name)) return error(`Unsupported package import: ${name}`);
  function ancestors(file) {
    const values = [];
    let current = path.dirname(file);
    for (let i = 0; i < 32; i++) {
      values.push(current);
      const parent = path.dirname(current);
      if (parent === current) break;
      current = parent;
    }
    return values;
  }
  function nearest(file) {
    for (const root of ancestors(file)) {
      const text = read(path.join(root, 'zinc.toml'), 65536);
      if (text === null) continue;
      return {root, data: manifest(text)};
    }
    return null;
  }
  let owner = null, dependency;
  for (const root of ancestors(importer)) {
    const text = read(path.join(root, 'zinc.toml'), 65536);
    if (text === null) continue;
    const data = manifest(text);
    if (!data) return error('Cannot navigate an unsupported or malformed zinc.toml');
    if (data.dependencies.has(name)) { owner = root; dependency = data.dependencies.get(name); break; }
  }
  if (!owner) return error(`Package is not declared in an accessible manifest: ${name}`);
  if (Boolean(dependency.path) === Boolean(dependency.git)) return error(`Dependency must specify either path or git: ${name}`);
  let root, version;
  if (dependency.path) root = path.resolve(owner, dependency.path);
  else {
    if (!/^v?\d+\.\d+\.\d+$/.test(dependency.tag || '')) return error(`Unsupported Git tag for ${name}`);
    version = dependency.tag.replace(/^v/, '');
    // A cached module still belongs to the enclosing project's shared cache.
    const marker = `${path.sep}.zinc${path.sep}packages${path.sep}`;
    const offset = importer.indexOf(marker);
    let project = nearest(offset < 0 ? importer : path.join(importer.slice(0, offset), '__entry__.zn'));
    // A directly declared local library shares its importing project's Git
    // cache. Independent open projects retain their own cache roots.
    const context = nearest(entry);
    if (offset < 0 && project && context?.data && [...context.data.dependencies.values()].some(dep =>
      dep.path && path.resolve(context.root, dep.path) === project.root)) project = context;
    if (!project?.data) return error('Project manifest is unavailable or unsupported');
    root = path.join(project.root, '.zinc', 'packages', `${name}-${version}`);
    const source = read(root + '.zinc-source', 4096);
    const head = read(path.join(root, '.git', 'HEAD'), 4096)?.trim();
    const lines = source?.trimEnd().split('\n');
    if (!head || !/^(?:[0-9a-f]{40}|[0-9a-f]{64})$/.test(head) || lines?.length !== 3 ||
        lines[0] !== dependency.git || lines[1] !== dependency.tag || lines[2] !== head) {
      return error(`Git dependency is missing or its source marker conflicts: ${name}; run zinc install manually`);
    }
  }
  const text = read(path.join(root, 'zinc.toml'), 65536);
  const installed = text === null ? null : manifest(text);
  if (!installed || installed.package.name !== name || (version && installed.package.version !== version)) {
    return error(`Dependency manifest identity does not match ${name}`);
  }
  const target = installed.package.entry;
  if (!target || path.isAbsolute(target)) return error(`Dependency entry must be relative: ${name}`);
  const file = path.resolve(root, target), relative = path.relative(root, file);
  if (relative === '..' || relative.startsWith(`..${path.sep}`)) return error(`Dependency entry escapes its package: ${name}`);
  return {file};
}
module.exports = {manifest, resolvePackage};
