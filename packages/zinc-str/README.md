# zinc-str

String utilities for Zinc, written in pure Zinc.

This package ships with Zinc: `zinc add zinc-str`, then `zinc install`.

```zn
use 'zinc-str' as s

str path = s.replace 'src/main.zn', '.zn', '.ll'
s.Parts fields = s.split 'name,age,city', ','
str second = s.part fields, 1
str back = s.join fields, ' | '
s.free_parts fields

s.Int n = s.to_int '42'
if [n.ok] [ io.print 'got [second]' ]

ptr s.Builder b = s.builder []
s.add b, 'total='
s.add_int b, n.value
str line = s.build b
s.close b
```

| Group     | Functions                                                       |
|-----------|-----------------------------------------------------------------|
| Search    | `find`, `find_from`, `find_last`, `contains`, `ends`, `count`   |
| Transform | `replace`, `repeat`, `upper`, `lower`, `pad_left`, `pad_right`  |
| Split     | `split`, `part`, `join`, `free_parts` (`Parts.count` is public) |
| Parse     | `to_int` returns `Int { ok, value }`                            |
| Build     | `builder`, `add`, `add_int`, `build`, `close`                   |

Notes:

- Searches return `-1` when nothing matches. `count` and `replace` handle
  non-overlapping matches from left to right.
- `upper` and `lower` change ASCII letters only.
- `split` keeps empty fields (`'a,,b'` has three parts). Free the parts with
  `free_parts`; the strings inside stay valid.
- `to_int` accepts an optional `+`/`-` sign followed by digits, and rejects
  anything else or anything outside the 32-bit range.
- Use the builder when appending in a loop: repeated `str.concat` copies the
  whole string each time, while the builder groups appends into chunks.

Tests: `tests/packages/str-tests`, run by `sh tests/test_package.sh`.
