"""Equivalent scalar call-chain fixtures; all programs exit with status 42."""


def source(language, count, eligibility=100):
    if language == "zinc":
        lines = []
        for i in range(count):
            result = f'f{i + 1} [x add 1]' if i + 1 < count else f'[[x add 1] sub {count}] add 42'
            converted = f'f{i + 1} [[y as int] add 1]' if i + 1 < count else f'[[[y as int] add 1] sub {count}] add 42'
            if i * 100 < count * eligibility:
                lines.append(f"fn f{i} [int x] int [ = {result} ]")
            else:
                lines.append(f"fn f{i} [int x] int [ float y = x as float = {converted} ]")
        lines.append('fn main [] int [ = f0 0 ]' if count else 'fn main [] int [ = 42 ]')
        return "\n".join(lines) + "\n"
    if language == "c":
        lines = []
        for i in reversed(range(count)):
            expression = f"f{i + 1}(x + 1)" if i + 1 < count else f"x + 1 - {count} + 42"
            lines.append(f"int f{i}(int x) {{ return {expression}; }}")
        lines.append('int main(void) { return f0(0); }' if count else 'int main(void) { return 42; }')
    elif language == "rust":
        lines = []
        for i in range(count):
            expression = f"f{i + 1}(x + 1)" if i + 1 < count else f"x + 1 - {count} + 42"
            lines.append(f"#[inline(never)] fn f{i}(x:i32)->i32 {{ {expression} }}")
        lines.append('fn main() { std::process::exit(f0(0)); }' if count else 'fn main() { std::process::exit(42); }')
    elif language == "go":
        lines = ["package main", 'import "os"']
        for i in range(count):
            expression = f"f{i + 1}(x + 1)" if i + 1 < count else f"x + 1 - {count} + 42"
            lines.append(f"//go:noinline\nfunc f{i}(x int32) int32 {{ return {expression} }}")
        lines.append('func main() { os.Exit(int(f0(0))) }' if count else 'func main() { os.Exit(42) }')
    else:
        raise ValueError(language)
    return "\n".join(lines) + "\n"
