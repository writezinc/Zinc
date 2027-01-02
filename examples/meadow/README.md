# Meadow

A realistic grass landscape, written entirely in Zinc. No textures, models, images or shader source: every blade is geometry, and the terrain, clouds, light and film grade are computed in `.zn` files. OpenGL only rasterises the triangles through its fixed-function pipeline.

![Rolling lawns under towering cumulus](../../screenshots/meadow.jpg)

The first view takes its framing and colour from the grass scene in the short film *Anemoia*.

## Run

Rendering goes to a file. It needs Linux, an X display for the OpenGL context (Xvfb works), and the libm, libatomic, X11, Xfixes and OpenGL development libraries. From the repository root:

```sh
./bin/zinc build examples/meadow -O3 --native -o build/meadow
./build/meadow --shot 1 --samples 16 --size 2560 1440 --out meadow.ppm
```

For a clip with wind in the grass, drifting and billowing clouds and a slow camera push, render numbered frames and encode them:

```sh
./build/meadow --shot 1 --samples 2 --quality 0.55 --frames 192 --out frame
ffmpeg -framerate 24 -i frame%04d.ppm -pix_fmt yuv420p meadow.mp4
```

| Option | Meaning |
| --- | --- |
| `--shot 1..5` | 1 rolling lawns, 2 long grass, 3 misty hills, 4 clover slope, 5 among the blades |
| `--samples N` | Exposures averaged per frame for lens blur, motion blur and smooth edges |
| `--size W H` | Image size, 1280 720 by default |
| `--frames N` | Render N frames at 24 per second. `--out` becomes the name prefix |
| `--from N` | Resume a sequence at frame N |
| `--quality X` | Scale the number of blades |

## Source

- `shots.zn` holds everything art-directed: camera, sun, turf, clouds and grade.
- `terrain.zn` and `ground.zn` shape the hills and the soil.
- `grass.zn` grows blades in nested tiles, and lights them with reflection, translucency and sheen.
- `sky.zn` integrates scattering through the air and ray-marches the cumulus. In a sequence it computes three skies a second and blends between them along the wind. `cloud_speed` and `cloud_boil` in `shots.zn` set the pace.
- `view.zn` handles the camera, sun shadow maps and sample accumulation.
- `film.zn` adds glow, the filmic curve, vignette and grain.
- `team.zn` shares work between forked processes.
