# Zinc vs Doom

A Doom-format engine written from scratch in Zinc. Give it a Doom-format WAD file and it plays
the levels in it: 3D view, monsters, weapons, doors, lifts, secrets, sound, music and automap. It is not
a port; none of id Software's source code is used.

![A shotgun fight in Freedoom's first level](screenshot.png)

## Play

No game data is included. [Freedoom](https://freedoom.github.io) is free and works well:

```sh
sudo apt install freedoom          # or download freedoom1.wad and pass --iwad
bin/zinc install --offline examples/doom
bin/zinc build examples/doom -O3 -o build/doom
build/doom
```

Linux only, with the X11 and Xfixes development libraries. Sound goes through whichever of
`pacat`, `aplay` or `pw-cat` is installed; without one the game is silent.

| Key | Action |
| --- | --- |
| Mouse, left and right arrows | Turn |
| W A S D, up and down arrows | Move (hold Shift to walk) |
| Left button, Ctrl | Fire |
| Space, E | Open doors, press switches, restart after dying |
| 1 to 7, wheel | Choose a weapon |
| Tab, then - and = | Automap and its zoom |
| Esc | Menu, and frees the mouse |

The old cheats `iddqd`, `idkfa` and `idclip` work.

`--warp 1 3` starts at E1M3 and `--warp 0 7` at MAP07. `--skill 1` to `--skill 5`, `--file` for
extra WADs, `--size` and `--scale` do what they say; `--help` lists the rest.

## Not there yet

- Music, saved games, demos and multiplayer
- Looking up and down (aiming is automatic, as in the original)
- Exact original timing: movement, monsters and damage follow the original's numbers closely, but
  a recorded demo would drift
- Level formats that need newer engines, such as Boom or UDMF

## How it is put together

`wad` reads files, `gfx` turns lumps into textures and sprites, `level` loads maps, `render` draws
walls, floors and sprites into a pixel array. `things`, `move`, `combat`, `world`, `monsters` and
`player` are the game, and `game` runs them 35 times a second. Only `main` (window, clock) and
`sfx` (sound) talk to the desktop, and `wad` reads its files through one function, so the rest can move
to another system. `hear` works out how loud a sound is and from which side.

The music needs no sound font. `tune` plays the MUS and MIDI songs of the WAD, `songs` knows which
one belongs where, and `fm` imitates the OPL2 chip of 1990s sound cards, set up by the WAD's own
`GENMIDI` instruments. `--no-music` leaves only the effects.

## Test

`make doom-check` generates a tiny level, plays it from start to exit and checks the results. Set
`DOOM_WAD=/path/to/freedoom1.wad` to add random play on every map of a real game.

`--play` runs a script with no window: letters are actions, numbers are how many tics to hold them.
`f b a d` move (capitals run), `l r` turn two degrees a tic, `x` fires, `u` uses, `.` waits, `w3` picks a
weapon, `g1 g2 g3` are the cheats and `m` toggles the map.

```sh
build/doom --warp 1 1 --play "g2 w3 F60 x20" --shot picture.ppm
```

The screenshot shows artwork from Freedoom, copyright its contributors, under the
[BSD 3-Clause licence](https://github.com/freedoom/freedoom/blob/master/COPYING.adoc).
