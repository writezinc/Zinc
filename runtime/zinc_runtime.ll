; Zinc minimal LLVM runtime for the bootstrap compiler.
; Targeted at 64-bit POSIX libc ABIs (Linux/macOS class platforms).

@.rt.empty = private unnamed_addr constant [1 x i8] c"\00", align 1
@.rt.rb = private unnamed_addr constant [3 x i8] c"\72\62\00", align 1
@.rt.wb = private unnamed_addr constant [3 x i8] c"\77\62\00", align 1
@.rt.floatfmt = private unnamed_addr constant [3 x i8] c"\25\67\00", align 1
@.rt.longfmt = private unnamed_addr constant [5 x i8] c"%lld\00", align 1

declare ptr @malloc(i64)
declare void @free(ptr)
declare ptr @realloc(ptr, i64)
declare void @abort()
declare i64 @strlen(ptr)
declare i64 @strnlen(ptr, i64)
declare ptr @memcpy(ptr, ptr, i64)
declare i32 @strcmp(ptr, ptr)
declare i32 @strncmp(ptr, ptr, i64)
declare ptr @fopen(ptr, ptr)
declare i32 @fseek(ptr, i64, i32)
declare i64 @ftell(ptr)
declare void @rewind(ptr)
declare i64 @fread(ptr, i64, i64, ptr)
declare i64 @fwrite(ptr, i64, i64, ptr)
declare i32 @fclose(ptr)
declare i32 @snprintf(ptr, i64, ptr, ...)
declare i32 @getchar()

; Reads one stdin line. The returned string is heap-backed; null marks EOF.
define ptr @zinc_read_line() {
entry:
  %buf = call ptr @malloc(i64 4096)
  %oom = icmp eq ptr %buf, null
  br i1 %oom, label %fail, label %read
read:
  %i = phi i64 [ 0, %entry ], [ %next, %keep ]
  %ch = call i32 @getchar()
  %eof = icmp eq i32 %ch, -1
  br i1 %eof, label %end, label %check_nl
check_nl:
  %nl = icmp eq i32 %ch, 10
  br i1 %nl, label %finish, label %store
store:
  %slot = getelementptr i8, ptr %buf, i64 %i
  %byte = trunc i32 %ch to i8
  store i8 %byte, ptr %slot
  %next = add i64 %i, 1
  %full = icmp eq i64 %next, 4095
  br i1 %full, label %finish_next, label %keep
keep:
  br label %read
end:
  %empty = icmp eq i64 %i, 0
  br i1 %empty, label %free_fail, label %finish
finish_next:
  br label %finish
finish:
  %length = phi i64 [ %i, %check_nl ], [ %next, %finish_next ], [ %i, %end ]
  %end_slot = getelementptr i8, ptr %buf, i64 %length
  store i8 0, ptr %end_slot
  ; Give back the unused part of the 4 KB buffer.
  %line_size = add i64 %length, 1
  %fitted = call ptr @realloc(ptr %buf, i64 %line_size)
  %unfitted = icmp eq ptr %fitted, null
  %line = select i1 %unfitted, ptr %buf, ptr %fitted
  %owned = call ptr @zinc_str_adopt(ptr %line)
  ret ptr %owned
free_fail:
  call void @free(ptr %buf)
  br label %fail
fail:
  ret ptr null
}

define hidden ptr @zinc_dup_range(ptr %s, i64 %n) {
entry:
  %size = add i64 %n, 1
  %out = call ptr @zinc_str_alloc(i64 %size)
  %null = icmp eq ptr %out, null
  br i1 %null, label %fail, label %copy
copy:
  %ignore = call ptr @memcpy(ptr %out, ptr %s, i64 %n)
  %end = getelementptr i8, ptr %out, i64 %n
  store i8 0, ptr %end
  ret ptr %out
fail:
  ret ptr null
}

define ptr @zinc_read_text(ptr %path) {
entry:
  %mode = getelementptr inbounds [3 x i8], ptr @.rt.rb, i64 0, i64 0
  %f = call ptr @fopen(ptr %path, ptr %mode)
  %badf = icmp eq ptr %f, null
  br i1 %badf, label %fail, label %seek
seek:
  %sr = call i32 @fseek(ptr %f, i64 0, i32 2)
  %seekbad = icmp ne i32 %sr, 0
  br i1 %seekbad, label %closefail, label %tell
tell:
  %n = call i64 @ftell(ptr %f)
  %neg = icmp slt i64 %n, 0
  br i1 %neg, label %closefail, label %alloc
alloc:
  call void @rewind(ptr %f)
  %size = add i64 %n, 1
  %buf = call ptr @malloc(i64 %size)
  %oom = icmp eq ptr %buf, null
  br i1 %oom, label %closefail, label %read
read:
  %got = call i64 @fread(ptr %buf, i64 1, i64 %n, ptr %f)
  %cr = call i32 @fclose(ptr %f)
  %short = icmp ne i64 %got, %n
  br i1 %short, label %freefail, label %finish
finish:
  %end = getelementptr i8, ptr %buf, i64 %n
  store i8 0, ptr %end
  %owned = call ptr @zinc_str_adopt(ptr %buf)
  ret ptr %owned
freefail:
  call void @free(ptr %buf)
  ret ptr null
closefail:
  %cc = call i32 @fclose(ptr %f)
  ret ptr null
fail:
  ret ptr null
}

define i32 @zinc_write_text(ptr %path, ptr %text) {
entry:
  %mode = getelementptr inbounds [3 x i8], ptr @.rt.wb, i64 0, i64 0
  %f = call ptr @fopen(ptr %path, ptr %mode)
  %bad = icmp eq ptr %f, null
  br i1 %bad, label %fail, label %write
write:
  %n = call i64 @strlen(ptr %text)
  %wrote = call i64 @fwrite(ptr %text, i64 1, i64 %n, ptr %f)
  %cr = call i32 @fclose(ptr %f)
  %a = icmp eq i64 %wrote, %n
  %b = icmp eq i32 %cr, 0
  %ok = and i1 %a, %b
  %ret = zext i1 %ok to i32
  ret i32 %ret
fail:
  ret i32 0
}

define i32 @zinc_str_len(ptr %s) {
entry:
  %null = icmp eq ptr %s, null
  br i1 %null, label %zero, label %len
len:
  %n = call i64 @zinc_length(ptr %s)
  %r = trunc i64 %n to i32
  ret i32 %r
zero:
  ret i32 0
}

define i32 @zinc_str_at(ptr %s, i32 %index) {
entry:
  %null = icmp eq ptr %s, null
  %neg = icmp slt i32 %index, 0
  %bad0 = or i1 %null, %neg
  br i1 %bad0, label %zero, label %bounds
bounds:
  %i64 = sext i32 %index to i64
  %limit = add i64 %i64, 1
  %n = call i64 @strnlen(ptr %s, i64 %limit)
  %oob = icmp uge i64 %i64, %n
  br i1 %oob, label %zero, label %load
load:
  %p = getelementptr i8, ptr %s, i64 %i64
  %c = load i8, ptr %p
  %r = zext i8 %c to i32
  ret i32 %r
zero:
  ret i32 0
}

define ptr @zinc_str_slice(ptr %s, i32 %start0, i32 %end0) {
entry:
  %null = icmp eq ptr %s, null
  br i1 %null, label %empty, label %work
empty:
  %ep = getelementptr inbounds [1 x i8], ptr @.rt.empty, i64 0, i64 0
  %er = call ptr @zinc_dup_range(ptr %ep, i64 0)
  ret ptr %er
work:
  %n64 = call i64 @strlen(ptr %s)
  %n = trunc i64 %n64 to i32
  %sneg = icmp slt i32 %start0, 0
  %start1 = select i1 %sneg, i32 0, i32 %start0
  %sgt = icmp sgt i32 %start1, %n
  %start = select i1 %sgt, i32 %n, i32 %start1
  %elt = icmp slt i32 %end0, %start
  %end1 = select i1 %elt, i32 %start, i32 %end0
  %egt = icmp sgt i32 %end1, %n
  %end = select i1 %egt, i32 %n, i32 %end1
  %start64 = sext i32 %start to i64
  %len32 = sub i32 %end, %start
  %len64 = sext i32 %len32 to i64
  %p = getelementptr i8, ptr %s, i64 %start64
  %r = call ptr @zinc_dup_range(ptr %p, i64 %len64)
  ret ptr %r
}

define ptr @zinc_str_concat(ptr %a0, ptr %b0) {
entry:
  %empty = getelementptr inbounds [1 x i8], ptr @.rt.empty, i64 0, i64 0
  %an = icmp eq ptr %a0, null
  %bn = icmp eq ptr %b0, null
  %a = select i1 %an, ptr %empty, ptr %a0
  %b = select i1 %bn, ptr %empty, ptr %b0
  %na = call i64 @zinc_length(ptr %a)
  %nb = call i64 @zinc_length(ptr %b)
  %sum = add i64 %na, %nb
  %size = add i64 %sum, 1
  %out = call ptr @zinc_str_alloc(i64 %size)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %copy
copy:
  %i1 = call ptr @memcpy(ptr %out, ptr %a, i64 %na)
  %dst = getelementptr i8, ptr %out, i64 %na
  %nb1 = add i64 %nb, 1
  %i2 = call ptr @memcpy(ptr %dst, ptr %b, i64 %nb1)
  ret ptr %out
fail:
  ret ptr null
}
; The same with one side a literal, whose length the caller already knows.
define ptr @zinc_str_concat_la(ptr %a, i64 %na, ptr %b0) {
entry:
  %empty = getelementptr inbounds [1 x i8], ptr @.rt.empty, i64 0, i64 0
  %bn = icmp eq ptr %b0, null
  %b = select i1 %bn, ptr %empty, ptr %b0
  %nb = call i64 @zinc_length(ptr %b)
  %sum = add i64 %na, %nb
  %size = add i64 %sum, 1
  %out = call ptr @zinc_str_alloc(i64 %size)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %copy
copy:
  %i1 = call ptr @memcpy(ptr %out, ptr %a, i64 %na)
  %dst = getelementptr i8, ptr %out, i64 %na
  %nb1 = add i64 %nb, 1
  %i2 = call ptr @memcpy(ptr %dst, ptr %b, i64 %nb1)
  ret ptr %out
fail:
  ret ptr null
}
define ptr @zinc_str_concat_lb(ptr %a0, ptr %b, i64 %nb) {
entry:
  %empty = getelementptr inbounds [1 x i8], ptr @.rt.empty, i64 0, i64 0
  %an = icmp eq ptr %a0, null
  %a = select i1 %an, ptr %empty, ptr %a0
  %na = call i64 @zinc_length(ptr %a)
  %sum = add i64 %na, %nb
  %size = add i64 %sum, 1
  %out = call ptr @zinc_str_alloc(i64 %size)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %copy
copy:
  %i1 = call ptr @memcpy(ptr %out, ptr %a, i64 %na)
  %dst = getelementptr i8, ptr %out, i64 %na
  %nb1 = add i64 %nb, 1
  %i2 = call ptr @memcpy(ptr %dst, ptr %b, i64 %nb1)
  ret ptr %out
fail:
  ret ptr null
}

define i32 @zinc_str_eq(ptr %a, ptr %b) {
entry:
  %an = icmp eq ptr %a, null
  %bn = icmp eq ptr %b, null
  %either = or i1 %an, %bn
  br i1 %either, label %ptrcmp, label %cmp
ptrcmp:
  %same = icmp eq ptr %a, %b
  %r0 = zext i1 %same to i32
  ret i32 %r0
cmp:
  %c = call i32 @strcmp(ptr %a, ptr %b)
  %eq = icmp eq i32 %c, 0
  %r = zext i1 %eq to i32
  ret i32 %r
}

define i32 @zinc_str_starts(ptr %s, ptr %prefix) {
entry:
  %sn = icmp eq ptr %s, null
  %pn = icmp eq ptr %prefix, null
  %bad = or i1 %sn, %pn
  br i1 %bad, label %zero, label %cmp
cmp:
  ; One pass: the prefix is not measured first.
  %i = phi i64 [ 0, %entry ], [ %next, %same ]
  %p.at = getelementptr i8, ptr %prefix, i64 %i
  %want = load i8, ptr %p.at
  %done = icmp eq i8 %want, 0
  br i1 %done, label %yes, label %check
check:
  %s.at = getelementptr i8, ptr %s, i64 %i
  %have = load i8, ptr %s.at
  %eq = icmp eq i8 %have, %want
  br i1 %eq, label %same, label %zero
same:
  %next = add i64 %i, 1
  br label %cmp
yes:
  ret i32 1
zero:
  ret i32 0
}

define ptr @zinc_str_trim(ptr %s) {
entry:
  %null = icmp eq ptr %s, null
  br i1 %null, label %empty, label %setup
empty:
  %ep = getelementptr inbounds [1 x i8], ptr @.rt.empty, i64 0, i64 0
  %er = call ptr @zinc_dup_range(ptr %ep, i64 0)
  ret ptr %er
setup:
  %n = call i64 @strlen(ptr %s)
  br label %left
left:
  %li = phi i64 [0, %setup], [%linext, %leftstep]
  %ldone = icmp uge i64 %li, %n
  br i1 %ldone, label %rightsetup, label %leftchar
leftchar:
  %lp = getelementptr i8, ptr %s, i64 %li
  %lc = load i8, ptr %lp
  %sp = icmp eq i8 %lc, 32
  %tb = icmp eq i8 %lc, 9
  %cr = icmp eq i8 %lc, 13
  %nl = icmp eq i8 %lc, 10
  %w1 = or i1 %sp, %tb
  %w2 = or i1 %cr, %nl
  %ws = or i1 %w1, %w2
  br i1 %ws, label %leftstep, label %rightsetup
leftstep:
  %linext = add i64 %li, 1
  br label %left
rightsetup:
  %leftv = phi i64 [%li, %left], [%li, %leftchar]
  br label %right
right:
  %ri = phi i64 [%n, %rightsetup], [%rinext, %rightstep]
  %atleft = icmp ule i64 %ri, %leftv
  br i1 %atleft, label %finish, label %rightchar
rightchar:
  %rim1 = sub i64 %ri, 1
  %rp = getelementptr i8, ptr %s, i64 %rim1
  %rc = load i8, ptr %rp
  %rsp = icmp eq i8 %rc, 32
  %rtb = icmp eq i8 %rc, 9
  %rcr = icmp eq i8 %rc, 13
  %rnl = icmp eq i8 %rc, 10
  %rw1 = or i1 %rsp, %rtb
  %rw2 = or i1 %rcr, %rnl
  %rws = or i1 %rw1, %rw2
  br i1 %rws, label %rightstep, label %finish
rightstep:
  %rinext = sub i64 %ri, 1
  br label %right
finish:
  %end = phi i64 [%ri, %right], [%ri, %rightchar]
  %len = sub i64 %end, %leftv
  %p = getelementptr i8, ptr %s, i64 %leftv
  %out = call ptr @zinc_dup_range(ptr %p, i64 %len)
  ret ptr %out
}

define ptr @zinc_str_chr(i32 %code) {
entry:
  %out = call ptr @zinc_str_alloc(i64 2)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %ok
ok:
  %c = trunc i32 %code to i8
  store i8 %c, ptr %out
  %p1 = getelementptr i8, ptr %out, i64 1
  store i8 0, ptr %p1
  ret ptr %out
fail:
  ret ptr null
}

@.rt.digit.powers = private unnamed_addr constant [10 x i32] [i32 0, i32 10, i32 100, i32 1000, i32 10000, i32 100000, i32 1000000, i32 10000000, i32 100000000, i32 1000000000]
@.rt.digit.pairs = private unnamed_addr constant [200 x i8] c"00010203040506070809101112131415161718192021222324252627282930313233343536373839404142434445464748495051525354555657585960616263646566676869707172737475767778798081828384858687888990919293949596979899"

declare i32 @llvm.ctlz.i32(i32, i1)

define ptr @zinc_int_str(i32 %value) inlinehint {
entry:
  %out = call ptr @zinc_str_alloc(i64 12)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %start
start:
  ; Read as unsigned, so the smallest int keeps its full magnitude.
  %negative = icmp slt i32 %value, 0
  %negated = sub i32 0, %value
  %magnitude = select i1 %negative, i32 %negated, i32 %value
  ; The length first, so the digits go straight into the result. The bit length
  ; times log10(2) (1233/4096) is the digit count or one less.
  %odd = or i32 %magnitude, 1
  %zeros = call i32 @llvm.ctlz.i32(i32 %odd, i1 true)
  %bits = sub i32 32, %zeros
  %scaled = mul i32 %bits, 1233
  %guess = lshr i32 %scaled, 12
  %place = zext i32 %guess to i64
  %power.at = getelementptr [10 x i32], ptr @.rt.digit.powers, i64 0, i64 %place
  %power = load i32, ptr %power.at
  %short = icmp ult i32 %magnitude, %power
  %extra = select i1 %short, i64 0, i64 1
  %whole = add i64 %place, %extra
  %minus = zext i1 %negative to i64
  %length = add i64 %whole, %minus
  store i8 45, ptr %out                      ; the first digit replaces it unless negative
  %end = getelementptr i8, ptr %out, i64 %length
  store i8 0, ptr %end
  br label %pairs
pairs:
  %rest = phi i32 [ %magnitude, %start ], [ %quotient, %pair ]
  %at = phi i64 [ %length, %start ], [ %next, %pair ]
  %many = icmp uge i32 %rest, 100
  br i1 %many, label %pair, label %last
pair:
  %quotient = udiv i32 %rest, 100
  %back = mul i32 %quotient, 100
  %two = sub i32 %rest, %back
  %index = shl i32 %two, 1
  %wide = zext i32 %index to i64
  %from = getelementptr i8, ptr @.rt.digit.pairs, i64 %wide
  %text = load i16, ptr %from, align 1
  %next = sub i64 %at, 2
  %slot = getelementptr i8, ptr %out, i64 %next
  store i16 %text, ptr %slot, align 1
  br label %pairs
last:
  %both = icmp uge i32 %rest, 10
  br i1 %both, label %last.two, label %last.one
last.two:
  %index2 = shl i32 %rest, 1
  %wide2 = zext i32 %index2 to i64
  %from2 = getelementptr i8, ptr @.rt.digit.pairs, i64 %wide2
  %text2 = load i16, ptr %from2, align 1
  %first = sub i64 %at, 2
  %slot2 = getelementptr i8, ptr %out, i64 %first
  store i16 %text2, ptr %slot2, align 1
  ret ptr %out
last.one:
  %digit = trunc i32 %rest to i8
  %char = add i8 %digit, 48
  %only = sub i64 %at, 1
  %slot1 = getelementptr i8, ptr %out, i64 %only
  store i8 %char, ptr %slot1
  ret ptr %out
fail:
  ret ptr null
}

define ptr @zinc_long_str(i64 %value) {
entry:
  %out = call ptr @zinc_str_alloc(i64 24)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %fmt
fmt:
  %f = getelementptr inbounds [5 x i8], ptr @.rt.longfmt, i64 0, i64 0
  %n = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %out, i64 24, ptr %f, i64 %value)
  ret ptr %out
fail:
  ret ptr null
}

define ptr @zinc_float_str(double %value) {
entry:
  %out = call ptr @zinc_str_alloc(i64 32)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %fmt
fmt:
  %f = getelementptr inbounds [3 x i8], ptr @.rt.floatfmt, i64 0, i64 0
  %n = call i32 (ptr, i64, ptr, ...) @snprintf(ptr %out, i64 32, ptr %f, double %value)
  ret ptr %out
fail:
  ret ptr null
}

; --- temp blocks -------------------------------------------------------------
; Strings made while a `temp` block runs come from that block's arena and are
; released together when the block ends. Everything else stays on the ordinary
; heap. The compiler calls zinc_temp_keep where a string is stored somewhere
; that lives longer than the block, so it is copied there first.
;
; Release builds also offer these functions to the optimizer for inlining while
; linking the compiled copy, so the state and helpers they share are hidden
; rather than internal, and every definition starts a line with "define ".
;
; A level is { enclosing level, newest chunk }. A chunk is { older chunk,
; capacity, used } followed, 32 bytes in, by the strings themselves.

@zinc.temp.top = hidden thread_local(initialexec) global ptr null    ; innermost level; null outside temp
@zinc.temp.idle = hidden thread_local(initialexec) global ptr null   ; finished level records, for reuse
@zinc.temp.spare = hidden thread_local(initialexec) global ptr null  ; finished chunks, for reuse
@zinc.temp.spare_bytes = hidden thread_local(initialexec) global i64 0
@zinc.temp.records = hidden thread_local(initialexec) global i64 0   ; level records made so far
; Blocks begun without a record because memory ran out. They are the innermost
; ones, and their strings live as long as those of the block around them.
@zinc.temp.skipped = hidden thread_local(initialexec) global i64 0

; A thread that is about to end gives back what its temp blocks kept for reuse.
define i32 @zinc_temp_thread_exit() {
entry:
  %records = load ptr, ptr @zinc.temp.idle
  br label %record
record:
  %r = phi ptr [ %records, %entry ], [ %r.next, %record.done ]
  %r.end = icmp eq ptr %r, null
  br i1 %r.end, label %spares, label %record.body
record.body:
  %r.next = load ptr, ptr %r
  %r.chunk.p = getelementptr i8, ptr %r, i64 8
  %r.chunk = load ptr, ptr %r.chunk.p
  br label %chunk
chunk:
  %c = phi ptr [ %r.chunk, %record.body ], [ %c.older, %chunk.body ]
  %c.end = icmp eq ptr %c, null
  br i1 %c.end, label %record.done, label %chunk.body
chunk.body:
  %c.older = load ptr, ptr %c
  call void @free(ptr %c)
  br label %chunk
record.done:
  call void @free(ptr %r)
  br label %record
spares:
  %first = load ptr, ptr @zinc.temp.spare
  br label %spare
spare:
  %s = phi ptr [ %first, %spares ], [ %s.older, %spare.body ]
  %s.end = icmp eq ptr %s, null
  br i1 %s.end, label %done, label %spare.body
spare.body:
  %s.older = load ptr, ptr %s
  call void @free(ptr %s)
  br label %spare
done:
  store ptr null, ptr @zinc.temp.idle
  store ptr null, ptr @zinc.temp.spare
  store i64 0, ptr @zinc.temp.spare_bytes
  store i64 0, ptr @zinc.temp.records
  ret i32 0
}

define i32 @zinc_temp_begin() {
entry:
  %skipped = load i64, ptr @zinc.temp.skipped
  %skipping = icmp ne i64 %skipped, 0
  br i1 %skipping, label %fail, label %look
look:
  %idle = load ptr, ptr @zinc.temp.idle
  %none = icmp eq ptr %idle, null
  br i1 %none, label %make, label %reuse
reuse:
  %rest = load ptr, ptr %idle
  store ptr %rest, ptr @zinc.temp.idle
  br label %push
make:
  ; {outer or next idle record, newest chunk, may keep its chunk}
  %new = call ptr @malloc(i64 24)
  %oom = icmp eq ptr %new, null
  br i1 %oom, label %fail, label %empty
empty:
  %new.chunk.p = getelementptr i8, ptr %new, i64 8
  store ptr null, ptr %new.chunk.p
  %made = load i64, ptr @zinc.temp.records
  %made.next = add i64 %made, 1
  store i64 %made.next, ptr @zinc.temp.records
  %early = icmp ult i64 %made, 64
  %keeps.p = getelementptr i8, ptr %new, i64 16
  store i1 %early, ptr %keeps.p
  br label %push
push:
  %level = phi ptr [ %idle, %reuse ], [ %new, %empty ]
  %outer = load ptr, ptr @zinc.temp.top
  store ptr %outer, ptr %level
  store ptr %level, ptr @zinc.temp.top
  ret i32 0
fail:
  %missed = load i64, ptr @zinc.temp.skipped
  %missed.next = add i64 %missed, 1
  store i64 %missed.next, ptr @zinc.temp.skipped
  ret i32 0
}

; Holds on to up to 4 MB of finished chunks so that a loop around `temp` does
; not return to malloc on every turn. A block gives back its newest chunk first,
; which leaves its first one on top, ready for the same pattern again.
define hidden void @zinc_temp_release(ptr %chunk) {
entry:
  %cap.p = getelementptr i8, ptr %chunk, i64 8
  %cap = load i64, ptr %cap.p
  %held = load i64, ptr @zinc.temp.spare_bytes
  %total = add i64 %held, %cap
  %full = icmp ugt i64 %total, 4194304
  br i1 %full, label %drop, label %keep
keep:
  store i64 %total, ptr @zinc.temp.spare_bytes
  %rest = load ptr, ptr @zinc.temp.spare
  store ptr %rest, ptr %chunk
  store ptr %chunk, ptr @zinc.temp.spare
  ret void
drop:
  call void @free(ptr %chunk)
  ret void
}

define i32 @zinc_temp_end() {
entry:
  %skipped = load i64, ptr @zinc.temp.skipped
  %skipping = icmp ne i64 %skipped, 0
  br i1 %skipping, label %unskip, label %held
unskip:
  %fewer.skipped = sub i64 %skipped, 1
  store i64 %fewer.skipped, ptr @zinc.temp.skipped
  br label %done
held:
  %level = load ptr, ptr @zinc.temp.top
  %none = icmp eq ptr %level, null
  br i1 %none, label %done, label %start
start:
  %chunk.p = getelementptr i8, ptr %level, i64 8
  %first = load ptr, ptr %chunk.p
  %unused = icmp eq ptr %first, null
  br i1 %unused, label %pop, label %look
look:
  ; One small chunk stays with the record: a loop then allocates from it again
  ; without giving it back and asking for it on every turn. That holds at most
  ; 64 records times 16 KB.
  %second = load ptr, ptr %first
  %alone = icmp eq ptr %second, null
  %cap.p = getelementptr i8, ptr %first, i64 8
  %cap = load i64, ptr %cap.p
  %small = icmp ule i64 %cap, 16384
  %keeps.p = getelementptr i8, ptr %level, i64 16
  %keeps = load i1, ptr %keeps.p
  %fitting = and i1 %alone, %small
  %stays = and i1 %fitting, %keeps
  br i1 %stays, label %rewind, label %loop
rewind:
  %used.p = getelementptr i8, ptr %first, i64 16
  store i64 0, ptr %used.p
  br label %pop
loop:
  %c = phi ptr [ %first, %look ], [ %older, %release ]
  %end = icmp eq ptr %c, null
  br i1 %end, label %emptied, label %release
release:
  %older = load ptr, ptr %c
  call void @zinc_temp_release(ptr %c)
  br label %loop
emptied:
  store ptr null, ptr %chunk.p
  br label %pop
pop:
  %outer = load ptr, ptr %level
  store ptr %outer, ptr @zinc.temp.top
  %idle = load ptr, ptr @zinc.temp.idle
  store ptr %idle, ptr %level
  store ptr %level, ptr @zinc.temp.idle
  br label %done
done:
  ret i32 0
}

; Takes size bytes (rounded up to 8) from level, adding a chunk when needed.
; Kept out of line so that the heap path of the callers stays small.
define hidden ptr @zinc_temp_bump(ptr %level, i64 %size) noinline {
entry:
  %up = add i64 %size, 7
  %need = and i64 %up, -8
  %chunk.p = getelementptr i8, ptr %level, i64 8
  %chunk = load ptr, ptr %chunk.p
  %empty = icmp eq ptr %chunk, null
  br i1 %empty, label %grow, label %fit
fit:
  %cap.p = getelementptr i8, ptr %chunk, i64 8
  %cap = load i64, ptr %cap.p
  %used.p = getelementptr i8, ptr %chunk, i64 16
  %used = load i64, ptr %used.p
  %after = add i64 %used, %need
  %fits = icmp ule i64 %after, %cap
  br i1 %fits, label %take, label %grow
grow:
  ; 4 KB first, then doubling up to 16 MB, never less than the request.
  %last = phi i64 [ 2048, %entry ], [ %cap, %fit ]
  %twice = shl i64 %last, 1
  %over = icmp ugt i64 %twice, 16777216
  %capped = select i1 %over, i64 16777216, i64 %twice
  %small = icmp ult i64 %capped, %need
  %want = select i1 %small, i64 %need, i64 %capped
  %spare = load ptr, ptr @zinc.temp.spare
  %nospare = icmp eq ptr %spare, null
  br i1 %nospare, label %fresh, label %try
try:
  %scap.p = getelementptr i8, ptr %spare, i64 8
  %scap = load i64, ptr %scap.p
  %enough = icmp uge i64 %scap, %need
  br i1 %enough, label %recycle, label %fresh
recycle:
  %under = load ptr, ptr %spare
  store ptr %under, ptr @zinc.temp.spare
  %kept = load i64, ptr @zinc.temp.spare_bytes
  %left = sub i64 %kept, %scap
  store i64 %left, ptr @zinc.temp.spare_bytes
  br label %link
fresh:
  %bytes = add i64 %want, 32
  %new = call ptr @malloc(i64 %bytes)
  %oom = icmp eq ptr %new, null
  br i1 %oom, label %fail, label %sized
sized:
  %ncap.p = getelementptr i8, ptr %new, i64 8
  store i64 %want, ptr %ncap.p
  br label %link
link:
  %got = phi ptr [ %spare, %recycle ], [ %new, %sized ]
  store ptr %chunk, ptr %got
  store ptr %got, ptr %chunk.p
  br label %take
take:
  %current = phi ptr [ %chunk, %fit ], [ %got, %link ]
  %at = phi i64 [ %used, %fit ], [ 0, %link ]
  %end = add i64 %at, %need
  %end.p = getelementptr i8, ptr %current, i64 16
  store i64 %end, ptr %end.p
  %data = getelementptr i8, ptr %current, i64 32
  %result = getelementptr i8, ptr %data, i64 %at
  ret ptr %result
fail:
  ret ptr null
}

; Where every new string comes from.
define ptr @zinc_str_alloc(i64 %size) alwaysinline {
entry:
  %level = load ptr, ptr @zinc.temp.top
  %outside = icmp eq ptr %level, null
  br i1 %outside, label %heap, label %arena
heap:
  %h = tail call ptr @malloc(i64 %size)
  ret ptr %h
arena:
  %chunk.p = getelementptr i8, ptr %level, i64 8
  %chunk = load ptr, ptr %chunk.p
  %empty = icmp eq ptr %chunk, null
  br i1 %empty, label %slow, label %fit
fit:
  %up = add i64 %size, 7
  %need = and i64 %up, -8
  %cap.p = getelementptr i8, ptr %chunk, i64 8
  %cap = load i64, ptr %cap.p
  %used.p = getelementptr i8, ptr %chunk, i64 16
  %used = load i64, ptr %used.p
  %after = add i64 %used, %need
  %fits = icmp ule i64 %after, %cap
  br i1 %fits, label %take, label %slow
take:
  store i64 %after, ptr %used.p
  %data = getelementptr i8, ptr %chunk, i64 32
  %result = getelementptr i8, ptr %data, i64 %used
  ret ptr %result
slow:
  %a = tail call ptr @zinc_temp_bump(ptr %level, i64 %size)
  ret ptr %a
}

; Moves a string that was built with malloc into the current temp block.
define ptr @zinc_str_adopt(ptr %s) {
entry:
  %level = load ptr, ptr @zinc.temp.top
  %outside = icmp eq ptr %level, null
  %null = icmp eq ptr %s, null
  %leave = or i1 %outside, %null
  br i1 %leave, label %same, label %move
move:
  %len = call i64 @strlen(ptr %s)
  %size = add i64 %len, 1
  %out = call ptr @zinc_temp_bump(ptr %level, i64 %size)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %same, label %copy
copy:
  %ignore = call ptr @memcpy(ptr %out, ptr %s, i64 %size)
  call void @free(ptr %s)
  ret ptr %out
same:
  ret ptr %s
}

; True when p points into the used part of one of level's chunks.
define hidden i1 @zinc_temp_owns(ptr %level, ptr %p) {
entry:
  %chunk.p = getelementptr i8, ptr %level, i64 8
  %first = load ptr, ptr %chunk.p
  %address = ptrtoint ptr %p to i64
  br label %loop
loop:
  %c = phi ptr [ %first, %entry ], [ %older, %next ]
  %end = icmp eq ptr %c, null
  br i1 %end, label %no, label %check
check:
  %data = getelementptr i8, ptr %c, i64 32
  %used.p = getelementptr i8, ptr %c, i64 16
  %used = load i64, ptr %used.p
  %start = ptrtoint ptr %data to i64
  %offset = sub i64 %address, %start
  %inside = icmp ult i64 %offset, %used
  br i1 %inside, label %yes, label %next
next:
  %older = load ptr, ptr %c
  br label %loop
yes:
  ret i1 true
no:
  ret i1 false
}

define hidden i1 @zinc_temp_holds(ptr %p) {
entry:
  %top = load ptr, ptr @zinc.temp.top
  br label %loop
loop:
  %level = phi ptr [ %top, %entry ], [ %outer, %next ]
  %end = icmp eq ptr %level, null
  br i1 %end, label %no, label %check
check:
  %mine = call i1 @zinc_temp_owns(ptr %level, ptr %p)
  br i1 %mine, label %yes, label %next
next:
  %outer = load ptr, ptr %level
  br label %loop
yes:
  ret i1 true
no:
  ret i1 false
}

; v is about to be stored somewhere that outlives the innermost `levels` temp
; blocks. If it belongs to one of them, copy it to where the destination lives:
; the block just outside them, or the heap. Otherwise v is returned unchanged.
define ptr @zinc_temp_keep(ptr %v, i32 %levels) {
entry:
  %top = load ptr, ptr @zinc.temp.top
  %outside = icmp eq ptr %top, null
  %null = icmp eq ptr %v, null
  %leave = or i1 %outside, %null
  br i1 %leave, label %same, label %search
search:
  %level = phi ptr [ %top, %entry ], [ %outer, %next ]
  %left = phi i32 [ %levels, %entry ], [ %fewer, %next ]
  %checked = icmp eq i32 %left, 0
  br i1 %checked, label %same, label %look
look:
  %mine = call i1 @zinc_temp_owns(ptr %level, ptr %v)
  br i1 %mine, label %walk, label %next
next:
  %outer = load ptr, ptr %level
  %fewer = sub i32 %left, 1
  %bottom = icmp eq ptr %outer, null
  br i1 %bottom, label %same, label %search
walk:
  %target = phi ptr [ %top, %look ], [ %up, %step ]
  %k = phi i32 [ %levels, %look ], [ %less, %step ]
  %arrived = icmp eq i32 %k, 0
  %heap = icmp eq ptr %target, null
  %stop = or i1 %arrived, %heap
  br i1 %stop, label %copy, label %step
step:
  %up = load ptr, ptr %target
  %less = sub i32 %k, 1
  br label %walk
copy:
  %len = call i64 @strlen(ptr %v)
  %size = add i64 %len, 1
  br i1 %heap, label %onheap, label %inblock
onheap:
  %h = call ptr @malloc(i64 %size)
  br label %fill
inblock:
  %a = call ptr @zinc_temp_bump(ptr %target, i64 %size)
  br label %fill
fill:
  %out = phi ptr [ %h, %onheap ], [ %a, %inblock ]
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %write
write:
  %ignore = call ptr @memcpy(ptr %out, ptr %v, i64 %size)
  ret ptr %out
fail:
  call void @abort()
  unreachable
same:
  ret ptr %v
}

; zinc_temp_keep for one string field of every element of a long array. first
; and second are the first two elements.
define i32 @zinc_temp_keep_many(ptr %leaf, ptr %first, ptr %second, i32 %count, i32 %levels) {
entry:
  %a = ptrtoint ptr %first to i64
  %b = ptrtoint ptr %second to i64
  %stride = sub i64 %b, %a
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %body ]
  %at = phi ptr [ %leaf, %entry ], [ %further, %body ]
  %done = icmp sge i32 %i, %count
  br i1 %done, label %end, label %body
body:
  %v = load ptr, ptr %at
  %kept = call ptr @zinc_temp_keep(ptr %v, i32 %levels)
  store ptr %kept, ptr %at
  %next = add i32 %i, 1
  %further = getelementptr i8, ptr %at, i64 %stride
  br label %loop
end:
  ret i32 0
}

; sys.free in a program that uses temp. A block's strings are released with the
; block, so freeing one early does nothing.
define void @zinc_free(ptr %p) {
entry:
  %top = load ptr, ptr @zinc.temp.top
  %outside = icmp eq ptr %top, null
  br i1 %outside, label %heap, label %search
search:
  %held = call i1 @zinc_temp_holds(ptr %p)
  br i1 %held, label %done, label %heap
heap:
  call void @free(ptr %p)
  br label %done
done:
  ret void
}

; sys.realloc in a program that uses temp. A block's string moves to the heap.
define ptr @zinc_realloc(ptr %p, i64 %size) {
entry:
  %top = load ptr, ptr @zinc.temp.top
  %outside = icmp eq ptr %top, null
  br i1 %outside, label %heap, label %search
search:
  %held = call i1 @zinc_temp_holds(ptr %p)
  br i1 %held, label %move, label %heap
move:
  %out = call ptr @malloc(i64 %size)
  %bad = icmp eq ptr %out, null
  br i1 %bad, label %fail, label %copy
copy:
  %len = call i64 @strlen(ptr %p)
  %old = add i64 %len, 1
  %shorter = icmp ult i64 %old, %size
  %count = select i1 %shorter, i64 %old, i64 %size
  %ignore = call ptr @memcpy(ptr %out, ptr %p, i64 %count)
  ret ptr %out
fail:
  ret ptr null
heap:
  %r = call ptr @realloc(ptr %p, i64 %size)
  ret ptr %r
}

; Most strings are short, and often were written a moment ago. Reading those a
; byte at a time lets the CPU take the bytes from the pending writes; a wide
; vector load has to wait for them to reach the cache.
define hidden i64 @zinc_length(ptr %s) alwaysinline {
entry:
  br label %near
near:
  %i = phi i64 [ 0, %entry ], [ %next, %more ]
  %at = getelementptr i8, ptr %s, i64 %i
  %byte = load i8, ptr %at
  %end = icmp eq i8 %byte, 0
  br i1 %end, label %found, label %more
more:
  %next = add i64 %i, 1
  %far = icmp eq i64 %next, 16
  br i1 %far, label %long, label %near
found:
  ret i64 %i
long:
  %rest.at = getelementptr i8, ptr %s, i64 16
  %rest = call i64 @strlen(ptr %rest.at)
  %total = add i64 %rest, 16
  ret i64 %total
}

; sys.panic: says why and stops the program.
declare i32 @puts(ptr)
declare i32 @fflush(ptr)
declare void @llvm.trap()

define i32 @zinc_panic(ptr %message) {
entry:
  %missing = icmp eq ptr %message, null
  br i1 %missing, label %stop, label %say
say:
  %a = call i32 @puts(ptr %message)
  br label %stop
stop:
  %b = call i32 @fflush(ptr null)
  call void @llvm.trap()
  unreachable
}
