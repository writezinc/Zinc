#!/usr/bin/env python3
"""Write a tiny Doom-format WAD for tests/doom.sh, so no game data is needed.

One level, west to east: a start room with a blue key, a blue door, a second room,
a lift, and an upper room with one zombie and an exit switch on the far wall.

Its music is one pure tone for each part of the game: 330 Hz for the title, as a MUS
song, and 440 Hz for the level, as a MIDI song. With 'mus' after the file name the level
has a MUS song of 330 Hz too.
"""
import struct
import sys

lumps = []


def name(text):
    return text.encode().ljust(8, b'\0')


def lump(title, data=b''):
    lumps.append((title, data))


def patch(width, height, color, left=0, top=0):
    post = bytes([0, height, 0]) + bytes([color]) * height + b'\0\xff'
    head = struct.pack('<4h', width, height, left, top)
    first = 8 + 4 * width
    return head + b''.join(struct.pack('<i', first + i * len(post)) for i in range(width)) + post * width


lump('PLAYPAL', b''.join(bytes([i, i, i]) for i in range(256)) * 14)
lump('COLORMAP', b''.join(bytes(c * (32 - min(m, 31)) // 32 for c in range(256)) for m in range(34)))
patches = ['WALL', 'SWOFF', 'SWON']
lump('PNAMES', struct.pack('<i', len(patches)) + b''.join(map(name, patches)))
textures = [('AASTUB', 0), ('WALLTEX', 0), ('SW1TEST', 1), ('SW2TEST', 2), ('SKY1', 0)]
body = b''
offsets = []
for title, which in textures:
    offsets.append(4 + 4 * len(textures) + len(body))
    body += name(title) + struct.pack('<ihhih', 0, 64, 128, 0, 1) + struct.pack('<5h', 0, 0, which, 1, 0)
lump('TEXTURE1', struct.pack('<i', len(textures)) + struct.pack('<%di' % len(offsets), *offsets) + body)

# The map. Lines have their front on the right.
sectors = [(0, 128, 0, 0), (0, 0, 0, 0), (0, 192, 0, 0), (64, 192, 0, 7), (64, 192, 0, 0)]
A, DOOR, B, LIFT, C = range(5)
vertexes, lines, sides, segs = [], [], [], []


def vertex(x, y):
    if (x, y) not in vertexes:
        vertexes.append((x, y))
    return vertexes.index((x, y))


def side(sector, top='-', bottom='-', mid='-'):
    sides.append(struct.pack('<hh', 0, 0) + name(top) + name(bottom) + name(mid) + struct.pack('<h', sector))
    return len(sides) - 1


def line(x1, y1, x2, y2, front, back=None, special=0, tag=0, mid='WALLTEX'):
    a, b = vertex(x1, y1), vertex(x2, y2)
    number = len(lines)
    if back is None:
        lines.append((a, b, 1, special, tag, side(front, mid=mid), 0xffff))
    else:
        lines.append((a, b, 4, special, tag, side(front, 'WALLTEX', 'WALLTEX'), side(back, 'WALLTEX', 'WALLTEX')))
        segs.append((back, (b, a, 0, number, 1, 0)))
    segs.append((front, (a, b, 0, number, 0, 0)))


line(0, 0, 0, 256, A)
line(0, 256, 256, 256, A)
line(256, 256, 256, 160, A)
line(256, 160, 256, 96, A, DOOR, special=26)
line(256, 96, 256, 0, A)
line(256, 0, 0, 0, A)
line(256, 160, 272, 160, DOOR)
line(272, 96, 256, 96, DOOR)
line(272, 96, 272, 160, B, DOOR, special=26)
line(272, 0, 272, 96, B)
line(272, 160, 272, 256, B)
line(272, 256, 528, 256, B)
line(528, 256, 528, 0, B, LIFT, special=62, tag=7)
line(528, 0, 272, 0, B)
line(528, 256, 592, 256, LIFT)
line(592, 0, 528, 0, LIFT)
line(592, 0, 592, 256, C, LIFT)
line(592, 256, 848, 256, C)
line(848, 256, 848, 0, C, special=11, mid='SW1TEST')
line(848, 0, 592, 0, C)

ordered, subsectors = [], []
for s in range(len(sectors)):
    mine = [seg for owner, seg in segs if owner == s]
    subsectors.append((len(mine), len(ordered)))
    ordered += mine


def node(x, right, left):
    box = (256, 0, 0, 848)
    return struct.pack('<4h', x, 0, 0, 64) + struct.pack('<8h', *(box * 2)) + struct.pack('<2H', right, left)


leaf = 0x8000
lump('E1M1')
lump('THINGS', b''.join(struct.pack('<5h', *t) for t in [
    (32, 128, 0, 1, 7), (128, 128, 0, 5, 7), (760, 128, 180, 3004, 7), (400, 128, 0, 2012, 7)]))
lump('LINEDEFS', b''.join(struct.pack('<7H', *row) for row in lines))
lump('SIDEDEFS', b''.join(sides))
lump('VERTEXES', b''.join(struct.pack('<2h', *v) for v in vertexes))
lump('SEGS', b''.join(struct.pack('<6H', *seg) for seg in ordered))
lump('SSECTORS', b''.join(struct.pack('<2H', *sub) for sub in subsectors))
lump('NODES', node(592, leaf | C, leaf | LIFT) + node(528, 0, leaf | B) + node(272, 1, leaf | DOOR) + node(256, 2, leaf | A))
lump('SECTORS', b''.join(
    struct.pack('<2h', floor, ceil) + name('FLAT') + name('FLAT') + struct.pack('<3h', 192, special, tag)
    for floor, ceil, special, tag in sectors))

lump('F_START')
lump('FLAT', bytes(range(64)) * 64)
lump('F_SKY1', bytes(4096))
lump('F_END')
for title, data in zip(patches, [patch(64, 128, 90), patch(64, 128, 200), patch(64, 128, 250)]):
    lump(title, data)
lump('S_START')
for frame in 'ABCDEFGHIJKL':
    lump('POSS%s0' % frame, patch(40, 56, 160, 20, 56))
for title in ['BKEYA0', 'BKEYB0', 'MEDIA0', 'CLIPA0']:
    lump(title, patch(16, 16, 220, 8, 16))
for frame in 'ABC':
    lump('PISG%s0' % frame, patch(60, 60, 120, -130, -110))
lump('S_END')
lump('DSPISTOL', struct.pack('<HHI', 3, 11025, 532) + bytes([128] * 16 + [228, 28] * 250 + [128] * 16))

# Every instrument is a plain sine that starts at once and holds: the first operator is
# silent and the second has no envelope to speak of.
voice = bytes([0x21, 0xf0, 0x0f, 0, 0, 63, 0, 0x21, 0xf0, 0x0f, 0, 0, 0, 0]) + struct.pack('<h', 0)
lump('GENMIDI', b'#OPL_II#' + (struct.pack('<HBB', 0, 128, 0) + voice * 2) * 175 + bytes(32 * 175))
# Two seconds of a note, over and over. 280 ticks of MUS are two seconds.
mus = bytes([0x40, 0, 5, 0x90, 64 | 128, 127, 0x82, 0x18, 0x80, 64, 0, 0x60])
mus = b'MUS\x1a' + struct.pack('<6H', len(mus), 16, 1, 0, 0, 0) + mus
track = bytes([0, 0xff, 0x51, 3, 0x07, 0xa1, 0x20, 0, 0xc0, 5, 0, 0x90, 69, 127, 0x83, 0x00, 69, 0, 0, 0xff, 0x2f, 0])
midi = b'MThd' + struct.pack('>IHHH', 6, 0, 1, 96) + b'MTrk' + struct.pack('>I', len(track)) + track
lump('D_INTRO', mus)
lump('D_E1M1', mus if 'mus' in sys.argv[2:] else midi)

data = b''
directory = b''
for title, content in lumps:
    directory += struct.pack('<ii', 12 + len(data), len(content)) + name(title)
    data += content
with open(sys.argv[1], 'wb') as out:
    out.write(struct.pack('<4sii', b'IWAD', len(lumps), 12 + len(data)) + data + directory)
