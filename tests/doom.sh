#!/bin/sh
# Plays a tiny generated level from start to exit, then checks that broken WADs are refused
# cleanly. Set DOOM_WAD to a real WAD (Freedoom works) to also run random play on every map.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
out=$(mktemp -d "${TMPDIR:-/tmp}/zinc-doom.XXXXXX")
trap 'rm -rf "$out"' EXIT
wad=${DOOM_WAD:-}
unset DOOM_WAD DOOM_SOUND

fail() { echo "doom test failed: $*" >&2; exit 1; }

"$ROOT/bin/zinc" install --offline "$ROOT/examples/doom" >/dev/null
"$ROOT/bin/zinc" build "$ROOT/examples/doom" -O3 -o "$out/doom" >"$out/build.log" 2>&1 || {
    cat "$out/build.log" >&2
    fail "build"
}
python3 "$ROOT/tests/doom_wad.py" "$out/tiny.wad"

play() { "$out/doom" --iwad "$out/tiny.wad" --play "$@"; }
expect() {
    want=$1
    shift
    got=$(play "$@")
    case $got in
        *"$want"*) ;;
        *) fail "--play $1: wanted '$want', got '$got'" ;;
    esac
}

# Stopped by the closed door, sixteen units short of it plus a radius.
expect "at 238 128 0" "F60"
# Walk around the blue key: the door stays shut. With every key in hand, it opens.
around="l25 F12 r25 F40 r45 F5 .20 l20 u .40 r20 F2 .20 l45 F40"
expect "at 239 122 0" "$around"
expect "at 510 123 0" "g2 $around"
# Through the door and up against the lift, which is still raised.
expect "at 510 128 0" "F60 u .40 F80"
# Down comes the lift, up goes the player, and the switch ends the level.
expect "at 830 128 64" "F60 u .40 F80 u .25 F20 x200 .140 F90"
expect "exit 1" "F60 u .40 F80 u .25 F20 x200 .140 F90 u"
# The zombie can be killed, and shooting it costs bullets.
expect "kills 1/1" "g2 F60 u .40 F80 u .25 F20 w3 x200 l20 x60 r40 x60 l20 .140 x200"

play "F30 x10" --shot "$out/a.ppm" >/dev/null
play "F30 x10" --shot "$out/b.ppm" >/dev/null
cmp "$out/a.ppm" "$out/b.ppm" || fail "the same script drew two different pictures"
[ "$(head -c 11 "$out/a.ppm")" = "P6 640 480 " ] || fail "picture header"

# Sound: 35 tics make one second of 22050 Hz stereo, and the pistol is audible.
DOOM_SOUND="cat >'$out/sound.raw'" play "x35" >/dev/null
sleep 1
python3 - "$out/sound.raw" <<'PY' || fail "sound"
import struct, sys
data = open(sys.argv[1], 'rb').read()
samples = struct.unpack('<%dh' % (len(data) // 2), data)
assert 85000 <= len(data) <= 89000, len(data)
assert max(map(abs, samples)) > 2000, 'silent'
PY

# Music: a level that does nothing is one long note, in either format.
python3 "$ROOT/tests/doom_wad.py" "$out/mus.wad" mus
DOOM_SOUND="cat >'$out/midi.raw'" play ".105" >/dev/null
DOOM_SOUND="cat >'$out/mus.raw'" "$out/doom" --iwad "$out/mus.wad" --play ".105" >/dev/null
DOOM_SOUND="cat >'$out/none.raw'" play ".105" --no-music >/dev/null
sleep 1
python3 - "$out" <<'PY' || fail "music"
import math, struct, sys
def pure(name, hertz):
    data = open('%s/%s.raw' % (sys.argv[1], name), 'rb').read()
    # The left side, from half a second on. The note starts over after two seconds.
    s = struct.unpack('<%dh' % (len(data) // 2), data)[22050:22050 + 44100:2]
    c = sum(x * math.cos(2 * math.pi * hertz * i / 22050) for i, x in enumerate(s))
    d = sum(x * math.sin(2 * math.pi * hertz * i / 22050) for i, x in enumerate(s))
    power = sum(x * x for x in s)
    return 2 * (c * c + d * d) / (len(s) * power) if power else 0
assert pure('midi', 440.0) > 0.98, pure('midi', 440.0)
assert pure('mus', 329.63) > 0.98, pure('mus', 329.63)
assert not any(open(sys.argv[1] + '/none.raw', 'rb').read()), 'not silent'
PY

# Broken files are refused, not crashed on.
size=$(wc -c <"$out/tiny.wad")
for keep in 0 5 12 $((size / 2)) $((size - 40)); do
    head -c "$keep" "$out/tiny.wad" >"$out/broken.wad"
    status=0
    "$out/doom" --iwad "$out/broken.wad" --play F5 >/dev/null 2>&1 || status=$?
    [ "$status" -le 1 ] || fail "a WAD cut to $keep bytes ended with status $status"
done

if [ -n "$wad" ]; then
    "$out/doom" --iwad "$wad" --soak 1000 >"$out/soak.log" || { cat "$out/soak.log" >&2; fail "random play"; }
    tail -1 "$out/soak.log"
fi
echo "doom tests passed"
