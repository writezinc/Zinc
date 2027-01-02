# zinc-x11

A window with a pixel framebuffer, keyboard and mouse, on X11 (XWayland works). Needs
`libX11` and `libXfixes`, which every Linux desktop has.

## Installation

Use a native Zinc compiler that supports `link` declarations. On Debian or Ubuntu, install the linker dependencies with `sudo apt install libx11-dev libxfixes-dev`. Headless execution still needs these libraries to build.

This package ships with Zinc. In your project directory:

```sh
zinc add zinc-x11
zinc install
zinc build
```

## Usage

```zn
use 'zinc-x11' as x11

x11.open 320, 180, 3, 'Demo'     # 320x180 pixels, shown 3x larger
ptr int px = x11.pixels []       # 0xRRGGBB, row by row
while [x11.poll []] [
    px[0] = 16711680             # top-left pixel red
    if [x11.key_hit x11.key_escape] [ x11.release [] ]
    x11.present []
]
x11.close []
```

- Keys: `key_down`, `key_hit` with character codes (`119` is `w`) or `key_escape`,
  `key_shift`, `key_enter`, `key_tab`, `key_arrow_left/right/up/down`.
- Mouse: `mouse_down`, `mouse_hit` (1 left, 2 middle, 3 right, 4 and 5 the wheel),
  `grab` and `release` for mouse look, then `mouse_dx` and `mouse_dy` per frame.
- `set_title`, `snapshot path` (writes a PPM image), `close`.
- `ZINC_X11_HEADLESS=1` runs without a display, for tests and screenshots.
