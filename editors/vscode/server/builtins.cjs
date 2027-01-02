'use strict';
// Names, types and arity match compiler/src/frontend/operators.zn. The LSP test
// suite compares this table with that file.
const TABLE = `
io.read_line [] str | Read one line from standard input. Null at the end.
io.read_text [str path] str | Read a text file. Null on failure.
io.write_text [str path, str text] int | Replace a text file. 1 on success.
fs.read_text [str path] str | Read a text file. Null on failure.
fs.write_text [str path, str text] int | Replace a text file. 1 on success.
fs.read_bytes [str path] bytes | Read a whole file. Null on failure.
fs.write_bytes [str path, bytes data] int | Replace a file. 1 on success.
fs.copy [str from, str to] int | Copy a file. 1 on success.
fs.exists [str path] int | 1 if the path exists.
fs.remove [str path] int | Delete a file. 1 on success.
fs.rename [str from, str to] int | Rename a file. 1 on success.
fs.mkdir [str path] int | Create a directory. 1 on success.
fs.rmdir [str path] int | Remove an empty directory. 1 on success.
fs.chdir [str path] int | Change the working directory. 1 on success.
fs.cwd [] str | The working directory.
fs.list [str path] str | Directory entries, one per line.
path.join [str left, str right] str | Join two path parts.
path.dirname [str path] str | The path without its last part.
path.basename [str path] str | The last part of the path.
path.ext [str path] str | The extension with its dot.
path.normalize [str path] str | Resolve dots and repeated separators.
process.env [str name] str | An environment variable. Null if unset.
process.exec [str program, str args] int | Run a program and wait. Arguments are separated by newlines.
process.spawn [str program, str args] int | Start a program. Returns its process ID.
process.wait [int pid] int | Wait for a process. Returns its exit status.
net.call [str operation, str a, str b, str c, str d] str | Low-level network runtime call.
str.len [str text] int | Length in bytes.
str.at [str text, int index] int | Byte at index. 0 when out of range.
str.slice [str text, int start, int end] str | Copy of the bytes from start up to end.
str.concat [str left, str right] str | A new joined string.
str.eq [str left, str right] int | 1 if both strings are equal.
str.starts [str text, str prefix] int | 1 if text starts with prefix.
str.trim [str text] str | Copy without surrounding whitespace.
str.chr [int code] str | One-byte string for a code.
bytes.from_str [str text] bytes | Copy text into a new buffer.
bytes.to_str [bytes data] str | Copy a buffer into a new string.
bytes.alloc [int count] bytes | A new buffer filled with zeros.
bytes.len [bytes data] int | Length in bytes.
bytes.at [bytes data, int index] int | Byte at index. 0 when out of range.
bytes.set [bytes data, int index, int value] int | Store one byte. 1 on success.
bytes.slice [bytes data, int start, int end] bytes | Copy of part of a buffer.
bytes.concat [bytes left, bytes right] bytes | A new joined buffer.
bytes.eq [bytes left, bytes right] int | 1 if both buffers are equal.
bytes.ptr [bytes data] ptr char | Borrowed address of the data, for C calls.
bytes.free [bytes data] int | Release a buffer.
int.str [int value] str | Decimal text of an integer.
float.str [float value] str | Decimal text of a float.
float.bits [float value] long | The 64 bits of a float.
float.from_bits [long bits] float | The float with these 64 bits.
f32.bits [f32 value] int | The 32 bits of an f32.
f32.from_bits [int bits] f32 | The f32 with these 32 bits.
sys.panic [str message] int | Print the message and stop the program.
`;
// Special forms: described on hover, but without a fixed typed signature.
const BUILTINS = {
  'io.print': "io.print 'text' — print text to standard output",
  'sys.alloc': 'ptr T name = sys.alloc count — memory for count values of T, or null',
  'sys.realloc': 'ptr T name = sys.realloc old, count — resize memory, or null',
  'sys.free': 'sys.free value — release a pointer or an owned string',
};
const BUILTIN_SIGNATURES = {};
for (const line of TABLE.trim().split('\n')) {
  const [, name, list, result, text] = /^(\S+) \[(.*?)\] (.+?) \| (.+)$/.exec(line);
  const parameters = list ? list.split(', ') : [];
  const label = `${name} ${parameters.length ? parameters.join(', ') : '[]'} -> ${result}`;
  BUILTIN_SIGNATURES[name] = {kind: 12, returnType: result,
    callSignature: {label, parameters: parameters.map(value => ({label: value})), documentation: text}};
  BUILTINS[name] = `${label}\n${text}`;
}
module.exports = {BUILTINS, BUILTIN_SIGNATURES};
