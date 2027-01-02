#!/bin/sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
ZINCC=${ZINCC:-"$ROOT/build/zincc"}
CLANG=${CLANG:-clang}

if [ ! -x "$ZINCC" ]; then
    echo 'editor support checks require an existing compiler; run make compiler first' >&2
    exit 1
fi
mkdir -p "$ROOT/build"
OUT=$(mktemp -d "$ROOT/build/editor-support.XXXXXX")

python3 - "$ROOT/editors/vscode" "$OUT" <<'PY'
import json
from pathlib import Path
import re
import sys

extension = Path(sys.argv[1])
out = Path(sys.argv[2])
package = json.loads((extension / "package.json").read_text(encoding="utf-8"))
grammar = json.loads((extension / "syntaxes/zinc.tmLanguage.json").read_text(encoding="utf-8"))
snippets = json.loads((extension / "snippets/zinc.json").read_text(encoding="utf-8"))

language = package["contributes"]["languages"][0]
assert ".zn" in language["extensions"]
assert grammar["scopeName"] == "source.zinc"
assert package["contributes"]["snippets"][0]["path"] == "./snippets/zinc.json"


def flatten(patterns):
    for pattern in patterns:
        if "include" in pattern:
            yield from flatten(grammar["repository"][pattern["include"][1:]]["patterns"])
        else:
            yield pattern


rules = list(flatten(grammar["patterns"]))


def ordered_scopes(line):
    # A single-line ordered-regex smoke check, not a TextMate implementation.
    # Choosing the earliest match, then grammar order, catches competing rules
    # such as `str` versus `str.len`; testing each regex separately cannot.
    scopes = []
    position = 0
    while position < len(line):
        candidates = []
        for priority, rule in enumerate(rules):
            match = re.compile(rule.get("match", rule.get("begin"))).search(line, position)
            if match:
                candidates.append((match.start(), priority, match, rule))
        if not candidates:
            break
        _, _, match, rule = min(candidates, key=lambda candidate: candidate[:2])
        end = match.end()
        if "begin" in rule:
            closing = re.compile(rule["end"]).search(line, end)
            end = closing.end() if closing else len(line)
        if "name" in rule:
            scopes.append((match.start(), end, rule["name"]))
        for capture, settings in rule.get("captures", {}).items():
            scopes.append((*match.span(int(capture)), settings["name"]))
        assert end > position, "grammar rule made no progress"
        position = end
    return scopes


def expect_scope(line, text, expected):
    start = line.index(text)
    scopes = [scope for left, right, scope in ordered_scopes(line)
              if left <= start and right >= start + len(text)]
    assert expected in scopes, (line, text, expected, scopes)


for builtin in ("str.len", "bytes.len", "int.str", "sys.alloc", "io.print"):
    expect_scope(builtin + " value", builtin, "support.function.builtin.zinc")
for primitive in ("int", "str", "bytes", "ptr", "arr"):
    expect_scope(primitive + " value", primitive, "storage.type.primitive.zinc")
expect_scope("ptr int value = null", "null", "constant.language.null.zinc")
expect_scope("bool value = true", "true", "constant.language.boolean.zinc")
expect_scope("pub fn answer [] int [", "pub", "storage.modifier.visibility.zinc")
expect_scope("pub fn answer [] int [", "answer", "entity.name.function.zinc")
expect_scope("pub use './module.zn' only [name as answer]", "use", "keyword.control.import.zinc")
expect_scope("pub use './module.zn' only [name as answer]", "only", "keyword.control.import.zinc")
expect_scope("pub use './module.zn' only [name as answer]", "as", "keyword.operator.word.zinc")
expect_scope("use './str.len.zn' as module", "./str.len.zn", "string.unquoted.import-path.zinc")
expect_scope("'str.len null pub'", "str.len", "string.quoted.single.zinc")
expect_scope("# str.len null pub", "str.len", "comment.line.number-sign.zinc")
print("VS Code Zinc ordered grammar-rule checks: passed")


def expand_default(snippet):
    body = snippet["body"]
    text = "\n".join(body) if isinstance(body, list) else body
    fields = {}

    def replace(match):
        index = match.group(1) or match.group(3)
        if match.group(2) is not None:
            fields[index] = match.group(2)
        return fields.get(index, "")

    # These snippets use numbered tab stops and plain default placeholders.
    # Reject unsupported syntax instead of silently compiling a bad expansion.
    text = re.sub(r"\$(?:\{(\d+)(?::([^{}]*))?\}|(\d+))", replace, text)
    assert "$" not in text, "unsupported snippet placeholder: " + text
    return text + "\n"


by_prefix = {}
for snippet in snippets.values():
    prefixes = snippet["prefix"]
    for prefix in ([prefixes] if isinstance(prefixes, str) else prefixes):
        assert prefix not in by_prefix, "duplicate snippet prefix: " + prefix
        by_prefix[prefix] = snippet


def write(name, source):
    (out / name).write_text(source, encoding="utf-8")


def check_call(expression):
    return "fn main [] int [\n    if [" + expression + " ne 42] [ = 1 ]\n    = 0\n]\n"


write("function.zn", expand_default(by_prefix["fn"]) + check_call("name [42]"))
write("public-function.zn", expand_default(by_prefix["pubfn"]) + check_call("name [42]"))
write("main.zn", expand_default(by_prefix["main"]))
module = expand_default(by_prefix["pubfn"])
write("module.zn", module)
write("internal.zn", module)
write("module-import.zn", expand_default(by_prefix["usemod"]) + check_call("module.name [42]"))
write("selective-import.zn", expand_default(by_prefix["useonly"]) + check_call("name [42]"))
write("facade.zn", expand_default(by_prefix["pubuse"]))
write("public-module-facade.zn", "use './facade.zn' as api\n" + check_call("api.name [42]"))
PY

for name in function public-function main module-import selective-import public-module-facade; do
    ZINC_BACKEND=llvm "$ZINCC" "$OUT/$name.zn" "$OUT/$name.ll"
    "$CLANG" -Wno-override-module -O0 "$OUT/$name.ll" \
        "$ROOT/runtime/zinc_runtime.ll" \
        -o "$OUT/$name"
    "$OUT/$name"
done

printf '%s\n' 'VS Code Zinc snippet defaults: six programs compiled and ran successfully'
