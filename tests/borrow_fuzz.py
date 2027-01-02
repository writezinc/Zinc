#!/usr/bin/env python3
"""Random programs against the borrow checker, with valgrind as the judge.

For each program:
  * `ZINC_SBC=strict` accepts it   -> it is built without the check and run
    under valgrind on several inputs. Any memory error is a soundness bug.
  * `ZINC_SBC=strict` rejects it   -> the same runs show whether the rejection
    was needed on those inputs. Programs that never fail are only an upper
    bound on false positives: an input that was not tried might fail.
  * checking every function (ZINC_SBC_FULL=1) must give the same diagnostics
    as checking only the ones that release memory.

Usage: tests/borrow_fuzz.py [--owned|--rows] [count] [first_seed]    (run from the repo root)
--owned generates programs that use `# sbc:own` fields and globals.
--rows adds owned fields in the elements of an array.
"""
import concurrent.futures
import os
import random
import shutil
import subprocess
import sys
import tempfile

PRELUDE = """struct Box [
    ptr int data
]
ptr int g_slot = null
str g_text = ''
int g_seed = 0
fn flip [] bool [
    g_seed = g_seed mul 75 add 74 mod 65537
    = g_seed mod 7 lt 3
]
fn h_make [] ptr int [
    ptr int p = sys.alloc 2
    p[0] = 1
    p[1] = 2
    = p
]
fn h_free [ptr int p] int [
    sys.free p
    = 0
]
fn h_maybe [ptr int p, bool c] int [
    if [c] [ sys.free p ]
    = 0
]
fn h_keep [ptr int p] int [
    g_slot = p
    = 0
]
fn h_same [ptr int p] ptr int [ = p ]
fn h_either [ptr int a, ptr int b] ptr int [
    if [flip []] [ = a ]
    = b
]
fn h_read [ptr int p] int [
    if [p ne null] [ io.print int.str p[0] ]
    = 0
]
fn h_down [ptr int p, int n] int [
    if [n le 0] [ = h_free p ]
    = h_across p, [n sub 1]
]
fn h_across [ptr int p, int n] int [
    if [p ne null] [ io.print int.str p[0] ]
    = h_down p, [n sub 1]
]
fn h_two [ptr int a, ptr int b] int [
    sys.free a
    = h_read b
]
fn h_swap_free [ptr int a, ptr int b] ptr int [
    sys.free a
    = b
]
fn h_grow [ptr int p] ptr int [
    ptr int q = sys.realloc p, 4
    = q
]
fn h_global [] ptr int [ = g_slot ]
fn s_make [] str [ = str.concat 'made', 'x' ]
fn s_pick [str a, bool c] str [
    if [c] [ = a ]
    = str.concat a, 'y'
]
fn s_name [bool c] str [
    if [c] [ = 'lit' ]
    = s_make []
]
fn s_keep [str s] int [
    g_text = s
    = 0
]
fn h_fresh [ptr int p] int [
    p = h_make []
    = h_free p
]
fn h_late [ptr int p] int [
    h_read p
    p = h_make []
    sys.free p
    = 0
]
fn h_first [ptr int p] int [
    sys.free p
    p = h_make []
    sys.free p
    = 0
]
fn h_swap [ptr int a, ptr int b] ptr int [
    ptr int t = a
    a = b
    b = t
    sys.free a
    = b
]
fn h_again [ptr int p] ptr int [
    p = h_same p
    = p
]
fn s_loud [str a] int [
    a = str.concat a, '!'
    io.print a
    sys.free a
    = 0
]
fn s_maybe_loud [str a, bool c] int [
    if [c] [ a = str.concat a, '!' ]
    sys.free a
    = 0
]
"""

POINTERS = ["p0", "p1", "p2"]
STRINGS = ["s0", "s1"]


class Gen:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.loop = 0

    def p(self):
        return self.r.choice(POINTERS)

    def s(self):
        return self.r.choice(STRINGS)

    def simple(self):
        p, q, t = self.p(), self.p(), self.p()
        s, u = self.s(), self.s()
        choices = [
            (6, f"{p} = h_make []"),
            (4, f"{p} = {q}"),
            (2, f"{p} = null"),
            (6, f"sys.free {p}"),
            (7, f"if [{p} ne null] [ io.print int.str {p}[0] ]"),
            (3, f"if [{p} ne null] [ {p}[1] = 5 ]"),
            (2, f"h_free {p}"),
            (1, f"h_maybe {p}, flip []"),
            (1, f"h_keep {p}"),
            (2, f"{p} = h_same {q}"),
            (2, f"{p} = h_either {q}, {t}"),
            (2, f"h_read {p}"),
            (1, f"h_down {p}, 3"),
            (1, f"h_two {p}, {q}"),
            (1, f"{t} = h_swap_free {p}, {q}"),
            (2, f"if [{p} ne null] [ {q} = h_grow {p} ]"),
            (1, f"g_slot = {p}"),
            (1, f"{p} = g_slot"),
            (1, f"{p} = h_global []"),
            (1, f"box.data = {p}"),
            (1, f"{p} = box.data"),
            (1, f"pair[{self.r.randrange(2)}] = {p}"),
            (1, f"{p} = pair[{self.r.randrange(2)}]"),
            (2, f"h_fresh {p}"),
            (1, f"h_late {p}"),
            (1, f"h_first {p}"),
            (1, f"{t} = h_swap {p}, {q}"),
            (1, f"{p} = h_again {q}"),
            (2, f"s_loud {s}"),
            (1, f"s_maybe_loud {s}, flip []"),
            (3, f"{s} = s_make []"),
            (2, f"{s} = {u}"),
            (2, f"{s} = str.concat {u}, 'z'"),
            (1, f"{s} = 'plain'"),
            (2, f"{s} = s_pick {u}, flip []"),
            (1, f"{s} = s_name flip []"),
            (3, f"sys.free {s}"),
            (3, f"io.print {s}"),
            (1, f"g_text = {s}"),
            (1, f"s_keep {s}"),
            # Reading back what was stored, which is where a wrong release shows.
            (2, "h_read g_slot"),
            (2, "h_read box.data"),
            (2, f"h_read pair[{self.r.randrange(2)}]"),
            (2, "io.print g_text"),
            # Storing and releasing close together.
            (1, f"g_slot = {p}\n@sys.free {p}"),
            (1, f"box.data = {p}\n@sys.free {p}"),
            (1, f"h_keep {p}\n@sys.free {p}"),
            (1, f"pair[0] = {p}\n@sys.free {p}"),
            (1, f"g_text = {s}\n@sys.free {s}"),
        ]
        total = sum(w for w, _ in choices)
        pick = self.r.randrange(total)
        for weight, text in choices:
            pick -= weight
            if pick < 0:
                return text
        raise AssertionError

    def block(self, depth, count, in_loop):
        out = []
        for _ in range(count):
            roll = self.r.random()
            pad = "    " * depth
            if roll < 0.10 and depth < 3:
                out.append(f"{pad}if [flip []] [")
                out += self.block(depth + 1, self.r.randint(1, 3), in_loop)
                if self.r.random() < 0.4:
                    out.append(f"{pad}]")
                    out.append(f"{pad}else [")
                    out += self.block(depth + 1, self.r.randint(1, 3), in_loop)
                out.append(f"{pad}]")
            elif roll < 0.17 and depth < 3:
                self.loop += 1
                k = f"k{self.loop}"
                out.append(f"{pad}int {k} = 0")
                out.append(f"{pad}while [{k} lt 3] [")
                out.append(f"{pad}    {k} = {k} add 1")
                out += self.block(depth + 1, self.r.randint(1, 4), True)
                out.append(f"{pad}]")
            elif roll < 0.20 and depth < 3:
                out.append(f"{pad}temp [")
                out += self.block(depth + 1, self.r.randint(1, 3), in_loop)
                out.append(f"{pad}]")
            elif roll < 0.23 and in_loop:
                word = self.r.choice(["break", "continue"])
                out.append(f"{pad}if [flip []] [ {word} ]")
            elif roll < 0.24 and depth > 1:
                out.append(f"{pad}if [flip []] [ = 0 ]")
            else:
                out.append(pad + self.simple().replace("@", pad))
        return out

    def program(self):
        lines = [PRELUDE, "fn body [] int ["]
        for p in POINTERS:
            lines.append(f"    ptr int {p} = {self.r.choice(['h_make []', 'null'])}")
        for s in STRINGS:
            lines.append(f"    str {s} = {self.r.choice(['s_make []', repr('lit')])}")
        lines.append("    ptr Box box = sys.alloc 1")
        lines.append("    box.data = null")
        lines.append("    arr ptr int 2 pair = [null, null]")
        lines += self.block(1, self.r.randint(3, 10), False)
        lines.append("    = 0")
        lines.append("]")
        lines.append("fn main [] int [")
        lines.append("    str line = io.read_line []")
        lines.append("    g_seed = str.at line, 0")
        lines.append("    body []")
        lines.append("    = 0")
        lines.append("]")
        lines[0] = from_c(lines[0], self.r)
        return "\n".join(lines) + "\n"


def from_c(prelude, r):
    """Sometimes take the program's new strings from C, through # sbc:new."""
    if r.random() < 0.5:
        return prelude
    made = prelude.replace("fn s_make [] str [ = str.concat 'made', 'x' ]",
                           "# sbc:new\nextern fn strdup [str text] str\n"
                           "fn s_make [] str [ = strdup 'madex' ]")
    assert made != prelude
    return made.replace("= str.slice s, 0, [str.len s]", "= strdup s")


OWNED_PRELUDE = """struct Node [
    # sbc:own
    str name
    int n
    # sbc:own
    ptr Node next
]
struct Holder [
    # sbc:own
    ptr Node first
    # sbc:own
    str tag
    ptr Node look
]
# sbc:own
ptr Node g_list = null
# sbc:own
str g_name = null
str g_plain = null
ptr Node g_seen = null
int g_seed = 0
fn flip [] bool [
    g_seed = g_seed mul 75 add 74 mod 65537
    = g_seed mod 7 lt 3
]
fn s_make [] str [ = str.concat 'made', 'x' ]
fn s_copy [str s] str [
    if [s] [ = str.slice s, 0, [str.len s] ]
    = null
]
fn s_print [str s] int [
    if [s] [ io.print s ]
    = 0
]
fn mk [] ptr Node [
    ptr Node node = sys.alloc 1
    node.name = s_make []
    = node
]
fn n_walk [ptr Node p, int depth] int [
    if [not p] [ = 0 ]
    s_print p.name
    if [depth gt 3] [ = 0 ]
    = n_walk p.next, [depth add 1]
]
fn n_drop [ptr Node item] int [
    while [item] [
        ptr Node next = item.next
        sys.free item.name
        sys.free item
        item = next
    ]
    = 0
]
fn n_rename [ptr Node p] int [
    if [p] [
        str fresh = s_make []
        sys.free p.name
        p.name = fresh
    ]
    = 0
]
fn n_clear [ptr Node p] int [
    if [p] [
        sys.free p.name
        p.name = null
    ]
    = 0
]
fn n_set [ptr Node p, str s] int [
    if [p] [
        sys.free p.name
        p.name = s_copy s
    ]
    = 0
]
fn n_copy_set [ptr Node p, str s] int [
    str fresh = s_copy s
    if [p] [
        sys.free p.name
        p.name = fresh
    ]
    else [ sys.free fresh ]
    = 0
]
fn n_give [ptr Node p, str s] int [
    if [p] [ p.name = s ]
    = 0
]
fn n_push [ptr Node p] int [
    if [p] [
        p.next = g_list
        g_list = p
    ]
    = 0
]
fn n_pop [] ptr Node [
    ptr Node top = g_list
    if [top] [
        g_list = top.next
        top.next = null
    ]
    = top
]
fn g_drop [] int [
    ptr Node all = g_list
    g_list = null
    = n_drop all
]
fn g_rename [] int [
    sys.free g_name
    g_name = s_make []
    = 0
]
fn n_cut [ptr Node p] int [
    if [p] [
        ptr Node rest = p.next
        p.next = null
        n_drop rest
    ]
    = 0
]
fn n_unlink [ptr Node p] int [
    if [p] [
        ptr Node dead = p.next
        if [dead] [
            p.next = dead.next
            sys.free dead.name
            sys.free dead
        ]
    ]
    = 0
]
fn n_name [ptr Node p] str [
    if [p] [ = p.name ]
    = null
]
fn n_second [ptr Node p] ptr Node [
    if [p] [ = p.next ]
    = null
]
fn n_last [ptr Node p] ptr Node [
    ptr Node at = p
    int steps = 0
    while [at and steps lt 5] [
        if [not at.next] [ = at ]
        at = at.next
        steps = steps add 1
    ]
    = at
]
fn n_free_one [ptr Node p] int [
    if [p] [
        sys.free p.name
        sys.free p
    ]
    = 0
]
fn n_free_shallow [ptr Node p] int [
    sys.free p
    = 0
]
fn n_link [ptr Node under, ptr Node item] int [
    if [under] [ under.next = item ]
    = 0
]
fn n_append [ptr Node head, ptr Node item] int [
    ptr Node at = n_last head
    if [at] [ at.next = item ]
    = 0
]
fn n_insert [ptr Node at, ptr Node item] int [
    if [at] [ if [item] [
        item.next = at.next
        at.next = item
    ] ]
    = 0
]
fn n_keep [ptr Node p] int [
    g_seen = p
    = 0
]
fn s_keep [str s] int [
    g_plain = s
    = 0
]
fn h_two [ptr Node a, str s] int [
    n_clear a
    = s_print s
]
fn h_pair [ptr Node a, ptr Node b] int [
    if [a] [
        sys.free a.name
        a.name = null
    ]
    if [b] [ s_print b.name ]
    = 0
]
"""

NODES = ["a", "b", "c"]
TEXTS = ["s", "t"]


class OwnedGen(Gen):
    def freed_below(self):
        """A field freed two levels down, something else done, then maybe
        filled again: whatever is done between must not lose track of it."""
        a, b = self.r.choice(NODES), self.r.choice(NODES)
        self.loop += 1
        q = f"q{self.loop}"
        lines = [f"if [{a}] [ if [not {a}.next] [ {a}.next = mk [] ] ]",
                 f"ptr Node {q} = n_second {a}" if self.r.random() < 0.5
                 else f"ptr Node {q} = {b}",
                 f"if [{a}] [ if [{a}.next] [ sys.free {a}.next.name ] ]",
                 self.simple()]
        if self.r.random() < 0.5:
            lines.append(f"if [{a}] [ if [{a}.next] [ {a}.next.name = s_make [] ] ]")
        lines.append(f"if [{q}] [ s_print {q}.name ]")
        lines.append(f"n_walk {b}, 0")
        return "\n@".join(lines)

    def simple(self):
        if self.r.random() < 0.05:
            return self.freed_below()
        a, b = self.r.choice(NODES), self.r.choice(NODES)
        s, t = self.r.choice(TEXTS), self.r.choice(TEXTS)
        choices = [
            (10, f"{a} = mk []"),
            (2, f"{a} = {b}"),
            (2, f"{a} = null"),
            (4, f"{s} = s_make []"),
            (1, f"{s} = {t}"),
            (1, f"{s} = 'lit'"),
            (2, f"{s} = s_copy {t}"),
            (3, f"sys.free {s}"),
            (1, f"sys.free {a}"),
            (5, f"s_print {s}"),
            (5, f"n_walk {a}, 0"),
            (3, f"if [{a}] [ s_print {a}.name ]"),
            (2, f"if [{a}] [\n@    sys.free {a}.name\n@    {a}.name = null\n@]"),
            (1, f"if [{a}] [ sys.free {a}.name ]"),
            (2, f"if [{a}] [ {a}.name = s_make [] ]"),
            (3, f"if [{a}] [ {a}.name = {s} ]"),
            (1, f"if [{a}] [ if [{b}] [\n@    {a}.name = {b}.name\n@    {b}.name = null\n@] ]"),
            (1, f"if [{a}] [ if [{b}] [ {a}.name = {b}.name ] ]"),
            (3, f"if [{a}] [ {s} = {a}.name ]"),
            (3, f"if [{a}] [ {b} = {a}.next ]"),
            (3, f"if [{a}] [ {a}.next = {b} ]"),
            (1, f"if [{a}] [ {a}.next = null ]"),
            (3, f"if [{a}] [ {a}.next = mk [] ]"),
            (3, f"n_drop {a}"),
            (2, f"n_drop {a}\n@{a} = null"),
            (2, f"n_free_one {a}"),
            (1, f"n_free_shallow {a}"),
            (2, f"n_rename {a}"),
            (1, f"n_clear {a}"),
            (2, f"n_set {a}, {s}"),
            (1, f"n_set {a}, n_name {b}"),
            (1, f"n_copy_set {a}, n_name {b}"),
            (2, f"n_give {a}, {s}"),
            (2, f"n_push {a}"),
            (2, f"{a} = n_pop []"),
            (1, "g_drop []"),
            (2, f"{a} = g_list"),
            (1, f"g_list = {a}"),
            (1, f"n_drop g_list\n@g_list = null"),
            (2, "n_walk g_list, 0"),
            (2, "g_rename []"),
            (2, f"{s} = g_name"),
            (1, f"g_name = {s}"),
            (1, "sys.free g_name\n@g_name = null"),
            (2, "s_print g_name"),
            (2, f"{s} = n_name {a}"),
            (2, f"{b} = n_second {a}"),
            (2, f"{b} = n_last {a}"),
            (2, f"n_cut {a}"),
            (2, f"n_unlink {a}"),
            (1, f"n_keep {a}"),
            # Ways a block might be put under one it already owns.
            (2, f"ptr Node y@N = n_second {a}\n@if [y@N] [ y@N.next = {b} ]"),
            (1, f"ptr Node y@N = n_last {a}\n@if [y@N] [ y@N.next = {b} ]"),
            (2, f"n_link [n_second {a}], {b}"),
            (2, f"n_link {a}, {b}"),
            (2, f"n_append {a}, {b}"),
            (2, f"n_insert {a}, {b}"),
            (1, f"n_insert [n_second {a}], {b}"),
            (1, f"if [{a}] [ n_insert {a}.next, {b} ]"),
            (3, f"if [{a}] [ sys.free {a}.name\n@    {a}.name = s_make [] ]"),
            (3, f"n_cut n_second {a}"),
            # Building a possible ring and then releasing through it.
            (4, f"if [{a}] [ {a}.next = mk [] ]\n@ptr Node y@N = n_second {a}\n@if [y@N] [ y@N.next = {b} ]\n@if [{a}] [\n@    ptr Node w@N = {a}.next\n@    if [w@N] [\n@        ptr Node v@N = w@N.next\n@        w@N.next = null\n@        n_free_one v@N\n@    ]\n@]\n@n_walk {b}, 0"),
            (2, f"if [{a}] [ {a}.next = mk [] ]\n@ptr Node y@N = n_second {a}\n@if [y@N] [ y@N.next = {b} ]\n@n_cut n_second {a}\n@n_walk {b}, 0"),
            (1, f"if [{a}] [ {a}.next = mk [] ]\n@n_link [n_second {a}], {b}\n@n_cut n_second {a}\n@n_walk {b}, 0"),
            (1, f"if [{a}] [ {a}.next = mk [] ]\n@n_append [n_second {a}], {b}\n@n_cut n_second {a}\n@n_walk {b}, 0"),
            (1, f"s_keep {s}"),
            (2, "s_print g_plain"),
            (2, "n_walk g_seen, 0"),
            (2, f"h.first = {a}"),
            (2, f"{a} = h.first"),
            (2, "n_walk h.first, 0"),
            (2, f"h.tag = {s}"),
            (2, f"{s} = h.tag"),
            (1, "sys.free h.tag\n@h.tag = null"),
            (2, "s_print h.tag"),
            (1, f"h.look = {a}"),
            (1, "n_walk h.look, 0"),
            (1, f"h_two {a}, {s}"),
            (1, f"h_two {a}, n_name {b}"),
            (1, f"h_pair {a}, {b}"),
            (2, f"ptr Node w@N = {a}\n@while [w@N] [\n@    s_print w@N.name\n@    w@N = w@N.next\n@]"),
            (2, f"while [{a}] [\n@    ptr Node m@N = {a}.next\n@    sys.free {a}.name\n@    sys.free {a}\n@    {a} = m@N\n@]"),
            (1, f"ptr Node v@N = {a}\n@if [v@N] [\n@    ptr Node d@N = v@N.next\n@    if [d@N] [\n@        v@N.next = d@N.next\n@        n_free_one d@N\n@    ]\n@]"),
        ]
        total = sum(w for w, _ in choices)
        pick = self.r.randrange(total)
        for weight, text in choices:
            pick -= weight
            if pick < 0:
                self.loop += 1
                return text.replace("@N", str(self.loop))
        raise AssertionError

    def program(self):
        lines = [OWNED_PRELUDE, "fn body [] int ["]
        for a in NODES:
            lines.append(f"    ptr Node {a} = {self.r.choice(['mk []', 'mk []', 'null'])}")
        for s in TEXTS:
            lines.append(f"    str {s} = {self.r.choice(['s_make []', 's_make []', repr('lit')])}")
        lines.append("    ptr Holder h = sys.alloc 1")
        lines += self.block(1, self.r.randint(2, 8), False)
        lines.append("    = 0")
        lines.append("]")
        lines.append("fn main [] int [")
        lines.append("    str line = io.read_line []")
        lines.append("    g_seed = str.at line, 0")
        lines.append("    body []")
        lines.append("    = 0")
        lines.append("]")
        lines[0] = from_c(lines[0], self.r)
        return "\n".join(lines) + "\n"


ROWS_PRELUDE = """struct Row [
    # sbc:own
    str text
    # sbc:own
    ptr Node node
]
fn r_take [ptr Row r, int i] int [
    sys.free r[i].text
    r[i].text = null
    = 0
]
fn r_drop_node [ptr Row r, int i] int [
    sys.free r[i].node
    r[i].node = null
    = 0
]
fn r_show [ptr Row r, int i, str s] int [
    sys.free r[i].text
    r[i].text = null
    = s_print s
]
fn r_first [ptr Row r, int i, str s] int [
    s_print s
    sys.free r[i].text
    r[i].text = null
    = 0
]
fn r_text [ptr Row r, int i] str [ = r[i].text ]
fn r_node [ptr Row r, int i] ptr Node [ = r[i].node ]
fn r_put [ptr Row r, int i, str s] int [
    r[i].text = s
    = 0
]
"""

INDEXES = ["0", "1", "2", "ix", "iy"]


class RowGen(OwnedGen):
    """Owned fields in the elements of an array, mixed with the rest."""

    def simple(self):
        if self.r.random() < 0.5:
            return super().simple()
        i, j = self.r.choice(INDEXES), self.r.choice(INDEXES)
        a, b = self.r.choice(NODES), self.r.choice(NODES)
        s = self.r.choice(TEXTS)
        take = f"sys.free rows[{i}].text\n@rows[{i}].text = null"
        choices = [
            (8, f"rows[{i}].text = s_make []"),
            (4, f"rows[{i}].node = mk []"),
            (8, take),
            (2, f"sys.free rows[{i}].text\n@rows[{j}].text = null"),
            (1, f"sys.free rows[{i}].text"),
            (4, f"sys.free rows[{i}].node\n@rows[{i}].node = null"),
            (1, f"if [rows[{i}].node] [\n@    sys.free rows[{i}].node.name\n@    rows[{i}].node.name = null\n@]"),
            (5, f"{s} = rows[{i}].text"),
            (5, f"s_print rows[{i}].text"),
            (3, f"rows[{i}].text = {s}"),
            (1, f"rows[{i}].text = rows[{j}].text"),
            (1, f"rows[{i}].node = rows[{j}].node"),
            (3, f"{a} = rows[{i}].node"),
            (1, f"rows[{i}].node = {a}"),
            (3, f"n_walk rows[{i}].node, 0"),
            (1, f"if [{a}] [ {a}.next = rows[{i}].node ]"),
            (1, f"rows[{i}].node = n_second {a}"),
            (2, f"r_take rows, {i}"),
            (1, f"r_drop_node rows, {i}"),
            (2, f"r_show rows, {i}, {s}"),
            (2, f"r_first rows, {i}, {s}"),
            (1, f"r_show rows, {i}, r_text rows, {j}"),
            (1, f"r_show rows, {i}, rows[{j}].text"),
            (2, f"{s} = r_text rows, {i}"),
            (2, f"{a} = r_node rows, {i}"),
            (2, f"r_put rows, {i}, {s}"),
            (1, f"r_put rows, {i}, s_make []"),
            (2, "ix = [ix add 1] mod 3"),
            (1, "iy = ix"),
            (1, f"if [{a}] [ {a}.name = rows[{i}].text ]"),
            (1, f"if [{a}] [ rows[{i}].text = {a}.name ]"),
            (3, f"{s} = rows[{i}].text\n@{take}\n@s_print {s}"),
            (2, f"{a} = rows[{i}].node\n@sys.free rows[{j}].node\n@rows[{j}].node = null\n@n_walk {a}, 0"),
            (2, f"ptr Row v@N = rows\n@{s} = v@N.text\n@{take}\n@s_print {s}"),
            (2, f"sys.free rows[0].text\n@{take}\n@rows[0].text = null"),
        ]
        total = sum(w for w, _ in choices)
        pick = self.r.randrange(total)
        for weight, text in choices:
            pick -= weight
            if pick < 0:
                self.loop += 1
                return text.replace("@N", str(self.loop))
        raise AssertionError

    def program(self):
        text = super().program()
        setup = ["    ptr Row rows = sys.alloc 3", "    int ix = g_seed mod 3", "    int iy = 0"]
        for k in range(3):
            setup.append(f"    rows[{k}].text = {self.r.choice(['s_make []', 'null'])}")
            setup.append(f"    rows[{k}].node = {self.r.choice(['mk []', 'null'])}")
        text = text.replace("fn body [] int [\n", ROWS_PRELUDE + "fn body [] int [\n" + "\n".join(setup) + "\n")
        return text


def compile_with(root, source, out, extra):
    env = dict(os.environ)
    env.pop("ZINC_SBC", None)
    env.pop("ZINC_SBC_FULL", None)
    env.update(extra)
    return subprocess.run([os.path.join(root, "build/zincc"), source, out], cwd=root,
                          env=env, capture_output=True, text=True, timeout=60)


def one(job):
    root, work, seed, generator = job
    source = os.path.join(work, f"{seed}.zn")
    with open(source, "w") as handle:
        handle.write(generator(seed).program())
    ir = os.path.join(work, f"{seed}.ll")
    plain = compile_with(root, source, ir, {"ZINC_AUTO_TEMP": "0"})
    if plain.returncode != 0:
        # The older window-limited checks already reject some programs.
        return seed, "unusable", False, False, False
    strict = compile_with(root, source, ir + ".s", {"ZINC_SBC": "strict"})
    full = compile_with(root, source, ir + ".f", {"ZINC_SBC": "strict", "ZINC_SBC_FULL": "1"})
    differs = (strict.returncode, strict.stdout) != (full.returncode, full.stdout)
    binary = os.path.join(work, f"{seed}.bin")
    # Without temp blocks, so that valgrind sees every string that is freed.
    env = dict(os.environ, ZINC_AUTO_TEMP="0")
    env.pop("ZINC_SBC", None)
    subprocess.run([os.path.join(root, "bin/zinc"), source, "-o", binary, "-O0"],
                   cwd=root, env=env, check=True, capture_output=True)
    failed = False
    hung = False
    for value in "abcdefgh":
        # Stopping at the first error: a program that has released its own
        # loop condition may otherwise never end.
        try:
            run = subprocess.run(["valgrind", "-q", "--error-exitcode=99", "--exit-on-first-error=yes",
                                  "--leak-check=no", "--undef-value-errors=no", binary],
                                 input=value + "\n", capture_output=True, text=True, timeout=20)
        except subprocess.TimeoutExpired:
            # A walk round a ring of blocks: no memory error, but for an
            # accepted program it means owned slots went round.
            hung = True
            break
        if run.returncode != 0:
            failed = True
            break
    kind = "accepted" if strict.returncode == 0 else "rejected"
    return seed, kind, failed, differs, hung


def main():
    args = [a for a in sys.argv[1:] if a not in ("--owned", "--rows")]
    generator = OwnedGen if "--owned" in sys.argv[1:] else Gen
    if "--rows" in sys.argv[1:]:
        generator = RowGen
    count = int(args[0]) if args else 200
    first = int(args[1]) if len(args) > 1 else 1
    root = os.getcwd()
    work = tempfile.mkdtemp(prefix="sbcfuzz.")
    jobs = [(root, work, seed, generator) for seed in range(first, first + count)]
    with concurrent.futures.ThreadPoolExecutor(max_workers=os.cpu_count() or 1) as pool:
        results = list(pool.map(one, jobs))
    accepted = sum(1 for _, kind, _, _, _ in results if kind == "accepted")
    rejected = sum(1 for _, kind, _, _, _ in results if kind == "rejected")
    unusable = sum(1 for _, kind, _, _, _ in results if kind == "unusable")
    rejected_clean = sum(1 for _, kind, failed, _, hung in results
                         if kind == "rejected" and not failed and not hung)
    unsound = [seed for seed, kind, failed, _, _ in results if kind == "accepted" and failed]
    differ = [seed for seed, _, _, differs, _ in results if differs]
    stuck = [seed for seed, kind, _, _, hung in results if kind == "accepted" and hung]
    print(f"programs {count}: accepted {accepted}, rejected {rejected}, "
          f"stopped by the older checks {unusable}")
    print(f"rejected but clean on the inputs tried: {rejected_clean}")
    print(f"accepted and failed under valgrind (unsound): {len(unsound)} {unsound[:10]}")
    print(f"selective and full diagnostics differ: {len(differ)} {differ[:10]}")
    print(f"accepted and did not finish: {len(stuck)} {stuck[:10]}")
    if unsound or differ or stuck:
        print(f"programs kept in {work}")
        return 1
    shutil.rmtree(work)
    return 0


if __name__ == "__main__":
    sys.exit(main())
