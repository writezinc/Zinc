# Black hole

An interactive Schwarzschild or Kerr black hole with a thin orbiting disk or a magnetized volume. The ray tracer, animation, star field, camera controls and frame exporter are all written in Zinc. CPU ray tracing works with either X11 or optional OpenGL presentation.

![Live view of the disk with the frame-time graph and renderer timings](../../screenshots/black-hole.jpg)

## Run

From the repository root on Linux with the Zinc compiler built, run

```sh
./bin/zinc build examples/black-hole --release --offline
./examples/black-hole/build/black-hole
```

The example uses the local `zinc-math`, `zinc-time` and `zinc-x11` packages. Linking requires libm, libatomic, X11, Xfixes and OpenGL development libraries. The interactive window uses X11 or XWayland. The physics checks and frame exports work without a display.

Resize or maximize the window to fit the entire 16∶9 view. The camera, controls and screenshots retain a 1280×720 reference frame. Margins keep the projection circular at other aspect ratios. X11 bilinearly scales the final frame with one reusable buffer capped at 3840×2160. OpenGL scales it in the viewport. Enlarging the window does not add ray samples.

Hold **H** for the controls panel. Start with `--gpu` to upload the CPU framebuffer to OpenGL for a textured full-screen quad and buffer swaps. In **Q** mode it also scales the scene using linear filtering and composites a native-resolution HUD. The grid and help panel use CPU composition. The geodesics, gas and spectral transport remain on the CPU. The driver may provide software GL. If context creation fails the app keeps X11.

On a busy laptop, try `./examples/black-hole/build/black-hole --workers 4 --spin 90`. This leaves more CPU time for other applications at the cost of slower camera updates. The default leaves two logical CPUs available and uses at most 12 workers.

Press **K** to start at spin +0.90. Watch the three markers in the upper right, then press **V** to reverse the spin. The inner marker changes direction and moves faster than the outer two. Press **D** to see the shadow without the disk, then **V** to compare its displacement. Press **R** to reset.

Try **3** to look almost along the disk. The upper and lower arcs are light from the far side taking different paths to the camera. Pause with **Space** and press **B** to see how much of the left-right brightness difference comes from the motion of the gas. Press **2** to look down the rotation axis, where the approaching and receding asymmetry disappears. Press **D** to isolate the lensed sky and the capture shadow.

| Control | Action |
| --- | --- |
| Hold H | Show controls, release to close |
| T | Toggle the volumetric torus |
| M | Cycle magnetic support through beta 1, off and beta 10 |
| N | Cycle 400–720 nm and composite, entering volume mode |
| L | Overlay, isolated 3D space grid, lensed celestial grid, off. The overlay shows the curvature funnel in orbit and lensed space wires in free fall. |
| F / I | Start or replay an inclined / equatorial Kerr free fall. Left/right or horizontal drag looks around. Presets 1–7 exit. |
| K | Switch from zero spin to +0.90 or return to zero |
| A / Z | Tap to decrease / increase spin by 0.05, or hold for 0.01 steps at 60 Hz within ±0.95 |
| V | Reverse the spin while keeping the disk orbit direction fixed |
| G | Show or hide the frame-dragging diagram independently of F3 |
| F3 | Hide or show the live performance overlay, visible at startup |
| Q | Switch between full resolution and fast mode |
| P | Save the displayed frame, including the overlay if visible, to the next available `black-hole-N.ppm` in the working directory |
| Left drag or arrow keys | Tilt the view vertically and roll it horizontally |
| Wheel or W / S | Zoom in or out |
| 1 / 2 / 3 / 4 / 5 | Oblique, polar, nearly edge-on, close-up, sky only |
| Hold E / C | Move closer / farther at a fixed field of view, between 12 and 240 rg |
| 6 / 7 | Near / far lensing at 12 / 120 rg, both with a 90° horizontal field of view |
| Space | Pause or resume the disk and markers while keeping the camera active |
| Comma / period | Halve or double the simulation rate |
| Minus / equals | Lower or raise exposure |
| B / D | Toggle frequency shifts and beaming / toggle the disk |
| R / Esc | Reset / quit |

The title shows inclination from the disk normal, image width in gravitational radii (`rg`) and simulated gravitational time units per real second (`tg/s`). For a mass M, **rg = GM/c²** and **tg = GM/c³**. The same dimensionless simulation applies to different masses. At zero spin and the initial rate of 24 tg/s, one orbit at the disk's inner edge takes about 3.85 seconds on screen.

## Reading the overlay

**FPS** counts new frames submitted to X11 over intervals of at least half a second. **MS** is the mean time between those submissions, including camera changes, presentation and frame pacing. These measurements do not track when the monitor finishes scanning out a frame. The graph shows the last 108 frame intervals, clipped at 50 ms. Its guides mark 16.7 and 33.3 ms. The grayscale labels and frame graph draw directly over the view. Both overlays have transparent backgrounds. Counting stops when the view is static, including when paused.

**Disk**, **glow** and **color** report mean milliseconds spent animating the gas, spreading light and combining pixels, including any upscaling. **Disk hits** counts cached surface samples, including subpixel samples. During movement **Mesh** shows the longest worker time for tracing and shading, and **Disk hits** counts ray samples hitting the disk. X11 transfer and frame pacing are outside the stage timings.

**Spin** shows the signed dimensionless angular momentum a = cJ/(GM²). **ISCO** shows the radius of the innermost stable circular orbit in rg. Negative spin means the disk orbits against the spin.

**Frame dragging** shows a separate top view of three zero-angular-momentum observers (ZAMOs) held at fixed equatorial radii of 3, 4.5 and 6 rg. Their angular velocity relative to infinity is ω = 2a / [r³ + a²(r + 2)]. At zero spin they stand still. The markers keep their angles through spin changes. R resets them together. The markers use the simulation clock and depict local inertial frame rotation independently of the orbiting gas.

## Interactive rendering

![Live 1280×720 mesh while spin and inclination change](../../screenshots/black-hole-motion.jpg)

The renderer targets 60 FPS, allowing about 16.7 ms per frame. Hold **A** or **Z** while dragging the camera, then release both to see the refined image. **F3** shows the frame-time history. The actual rate depends on the processor, view, system load and display server.

- **Motion** uses a [1280×720 adaptive mesh](src/motion.zn). A grid of Kerr geodesics maps the screen to the disk and sky. The solver also handles zero spin. Smooth patches interpolate log radius, azimuth, orbital rate, delay and flux, then sample the moving plasma at each screen pixel. Discontinuous patches subdivide down to 2×2 pixels. Selected boundaries get two rays per pixel along the local gradient. Refinement depends on the view and ray endpoints, so a slow frame cannot change the sample pattern. In smooth disk regions, new midpoint samples gradually correct the existing interpolation as the patch subdivides. At silhouettes, the filter averages paired samples in linear light. The sky filter also follows the direction of greatest projected stretch.
- **Accuracy during motion** depends on the mesh and integration step. Motion uses a step parameter of 0.125 versus 0.055 for settled Kerr views. Both paths use the same tone mapping. Free fall omits simulated camera glow in both paths. The motion path filters compressed disk features along their steepest projected direction and blends partial coverage at silhouettes. It samples the procedural stars directly under strong magnification and integrates up to four samples along the major axis of a compressed sky footprint. The settled path adds outer-rim sky blending and finer ray sampling. Extremely thin arcs and stars can still differ as the view resolves.
- **After 100 ms without input** the renderer builds an independent detailed ray map while the last completed preview remains visible. New input cancels the build. Full mode settles at 1280×720. Q selects a 640×360 settled view with bilinear upscaling. Both modes use native resolution during movement.
- **Parallel work** uses up to 12 persistent Zinc processes. Linux supplies process creation, local sockets and shared memory. For ordinary views the workers share an 81×46 grid of primary rays. With space wires enabled, they share the rays along the edges of the 64×48 blocks instead. Workers publish completed bands with libatomic and trace any missing rays locally without waiting. A counter assigns 64×48 blocks starting near the shadow. Two buffers let the next view trace while the previous one passes through glow and tone mapping. In a settled view those workers animate the cached disk on interleaved rows. The main process owns the X11 display. It resolves lighting before waiting for the presentation deadline while workers trace the next view.

The reference orbit arrays pack just the computed portion of each row. The motion workers discard intermediate tiles after shading. The settled hit cache budgets two records per pixel on average in each worker. If a lane runs out, it traces the remaining pixels during shading with the same sample pattern. This bounds memory at the cost of extra work in densely supersampled views.

## Curvature funnel

![Kerr equatorial embedding](../../screenshots/black-hole-funnel.png)

In orbit, press **L** once to overlay the wireframe embedding on the live scene. It shows the exterior equatorial slice at constant Boyer–Lindquist time. The vertical axis is an auxiliary embedding dimension. The inner rim corresponds to the outer horizon. The overlay follows the spin, tilt and roll while the simulation continues. The overlay uses the camera settings published with the finished rays, even while the next frame is being calculated. Its orthographic scale is capped at 48 pixels per rg. The drawing is a reference diagram and its rim does not trace the optical shadow.

With G = c = M = 1, the [equatorial Kerr metric](https://www.nature.com/articles/s41598-024-69871-w) gives cylindrical radius ρ = √(r² + a² + 2a²/r). The height satisfies (dz/dr)² = r²/Δ − (dρ/dr)². Simpson integration in q = √(r − r₊) keeps the height derivative finite at the rim. At zero spin this gives [Flamm’s paraboloid](https://web.math.utk.edu/~afreire/teaching/m568s12/m568s12Schwarzschild.pdf), z² = 8(r − 2). The shape depends on spin magnitude. Reversing spin leaves this spatial metric unchanged.

Adjacent circles are **one gravitational radius apart in proper radial distance** along this slice. Perspective and inclination affect the apparent spacing. Integrating dℓ = r dr/√Δ from the outer horizon gives ℓ = √Δ + acosh((r − 1)/√(1 − a²)). The renderer solves for each requested ℓ with Newton iteration. The first circle is at ℓ = 0 and the last at ℓ = 26. This does not assign proper distances to screen pixels.

The geometry checks sweep 39 signed spins between −0.95 and +0.95, test every ring and intermediate mesh row against the integrated distance formula, and compare heights at ℓ = 1, 12 and 26 against independent quadrature using r = 1 + √(1 − a²) cosh(t). The reported errors cover that numerical calculation, before projection and rasterization.

## Space grid

![Lensed space grid](../../screenshots/black-hole-space.jpg)

**L → F** or **L → I** switches the exterior diagram to a lensed grid over the falling camera’s view. Pressing **L** once during a fall gives the same overlay. Turn with the left and right arrows or drag horizontally, even while paused. The wires follow the same rays as the scene. A thin disk hit ends the wire trace. With a volume, the diagnostic is drawn over the transferred color. Presets **1–7** return to orbit and restore the funnel if the first grid view is selected. **R** clears all grids.

Press **L** twice from the normal view to isolate a transparent reference lattice. It has **4 rg coordinate spacing** along the Cartesian Kerr–Schild axes. The camera traces null geodesics through these wires. They are a coordinate aid and their gaps have varying proper length. Wire intensity and thickness serve only to make the grid visible. The diagnostic covers r > 2 and fades out at Cartesian radius 24 rg. Inside the horizons you can still see exterior wires along incoming light paths. The overlay uses 48% of the isolated grid brightness to keep the scene legible when a wire is strongly magnified. Press **L** again for the celestial grid and once more to return.

The [ingoing Kerr transformation](https://arxiv.org/pdf/1208.3034#page=9) gives x + iy = (r + ia) exp(iψ) sin θ and z = r cos θ. Exterior rays use ψ = φ + a ln((r − r₊)/(r − r₋))/(r₊ − r₋), with zero offset at infinity. Free-fall rays already carry ψ. Both views therefore use one coordinate convention. The renderer estimates the closest approach to each wire over short straight segments between numerical geodesic samples. The interactive preview uses coarser sampling than the settled view.

## Volume and magnetic pressure

![Magnetized torus and lensed celestial grid](../../screenshots/black-hole-volume.jpg)

Press **T** or start with `--volume --spin 90`. This replaces the orbiting surface with a finite, axisymmetric torus. Try preset 3 to see its vertical extent, then 2 to see the central cavity. **M** cycles the central ratio of gas pressure to magnetic pressure. Beta 1 gives equal pressures, beta 10 a weaker field, and off removes magnetic support. **N** steps through nine observed wavelengths in 40 nm intervals and returns to the composite. Single-band images show the gas in grayscale with the illustrative sky removed.

[torus.zn](src/torus.zn) implements the stationary ideal GRMHD solution of [Komissarov (2006), equations 29–32](https://arxiv.org/abs/astro-ph/0601678). Circular flow has constant specific angular momentum equal to the Keplerian value at 16 rg. The outer surface is at 30 rg. The two polytropic indices are 4/3. The code solves W − Wsurface + 4(p + pₘ)/w = 0 for the enthalpy density w, with pₘ = b²/2 for a toroidal field. The field changes the pressure, density and prescribed electron temperature. This equilibrium has no radial inflow. It does not evolve magnetic induction, turbulence or a time-dependent GRMHD grid.

The solver samples three-dimensional fluid positions along each null geodesic using axial symmetry. Each step accumulates thermal emission and attenuation in the fluid rest frame. For each observed wavelength λ, the local wavelength is gλ. The observed source function is g⁵ Bλ(gλ,T), equivalent to Bλ(λ,gT). The opacity follows the thermal free-free wavelength dependence, with a constant Gaunt factor and a tunable normalization in gravitational units. The formal solution weights each segment by the preceding transmission and 1 − exp(−Δτ). See [Younsi, Wu and Fuerst (2012)](https://arxiv.org/abs/1207.4234). The temperature scale, optical depth and RGB responses are illustrative. Scattering, polarization, synchrotron radiation and a calibrated eye response are omitted.

A moving volume view interpolates radiance and sky coordinates on an adaptive screen mesh. The preview uses the central wavelength for background attenuation. After movement stops each pixel gets an independent ray and color-dependent attenuation. This can take seconds on a laptop. A stationary equilibrium holds its image until a setting changes. Select **Q** for a faster settled view.

## Independent image check

The built-in `--check` compares the thin-disk geodesic solver to a [reference radius image](src/reference.zn) generated separately with [Andrew Chael’s kgeo](https://doi.org/10.5281/zenodo.8092968), [revision ac02ddd](https://github.com/achael/kgeo/tree/ac02ddd1b843efd078761c9e701a23c065c4fb07). The executable needs no external scientific packages.

To reproduce the fixture, sample 64 × 36 pixel centers with α = 0.625(x − 31.5), β = 0.625(17.5 − y), spin 0.9 and polar angle 65°. Call kgeo's `equatorial_lensing.r_equatorial` from infinity for crossing orders 0 through 5. Take the first radius strictly between 2.32088304176 and 36 rg, or zero for an empty pixel. Round to millionths of rg. The test compares hit masks, RMS and maximum radius errors on shared hits, and an 8-bit grayscale image mapping 0–36 rg to 0–255. This validates the exterior ray geometry for one view. It leaves the plasma solution, displayed RGB and interior geometry outside the independent comparison.

## Free fall through both Kerr horizons

Choose a signed spin with A/Z or V, then press **F** for a 65° fall or **I** for the equatorial path toward the ring singularity. Zero selects +0.90 for this mode. The trajectory begins at 6 rg, already moving inward on a zero-angular-momentum geodesic from rest at infinity. The metric stays fixed during the fall. Exit with 1–7 to change spin. Use left/right or drag horizontally to turn from the shadow toward incoming light. Space pauses, comma and period change playback speed, and F3 toggles the radius and crossing indicator.

Playback slows within 0.75 rg of the outer horizon and further as the remaining radial scale shrinks. The HUD switches its reference radius from the outer horizon to the inner one after crossing. The readout distinguishes OUTSIDE, BETWEEN and BELOW INNER. Radii below 0.1 rg display six decimal places. The camera pauses at min(0.02, r₋/4) in gravitational units. You can still look around. Only the equatorial path approaches the singularity at Σ = r² + a² cos²θ = 0.

This is an ideal stationary Kerr solution. [Mass inflation](https://arxiv.org/abs/2402.14913) makes the inner horizon unstable under perturbations. The program does not evolve those perturbations or predict what an observer would see inside an astrophysical black hole. It traces light from the modeled exterior sky and disk only. Unresolved rays and directions without modeled sources appear dark.

The observer has E = 1, Lz = Q = 0 and Σ dr/dτ = −√(2r(r²+a²)). Midpoint substeps limit the predicted radial change to 1%. For light, the [separated Kerr equations](https://arxiv.org/abs/2208.11906) give R = (r²+a²−aλ)² − Δ[Q+(λ−a)²]. In free fall the code evolves u = 1/(1+r) in Mino time using (du/dγ)² = u⁴ R(1/u−1). This avoids the pole of 1/r near the ring. A negative R between the observer and all emitters rules out a light path before tracing.

[The solver](src/kerr.zn) uses ingoing Kerr time and azimuth, integrates the observer trajectory in proper time, and launches past-directed light in a radially boosted local frame. The camera orientation follows the local frame. For background on horizon-penetrating Kerr coordinates see [Doran](https://arxiv.org/abs/gr-qc/9910099). This is an idealized view. Rays without positive conserved energy are treated as dark, so emission from within the ergosphere can be incomplete. The sky is illustrative and the display does not simulate a human eye’s spectral response.

### Checking the bands at r = 0.02

Run `--check` to compare direct geodesics at spin +0.90, bypassing the mesh, synthetic stars, exposure and glow. At screen-plane y = 0.006, yaw 180°, moving one pixel horizontally changes the source direction about 93.4 times as much as moving one pixel vertically. The ratio persists as the integration parameter drops from 0.125 to 0.0078125. This measures directional stretch at one point, not the aspect ratio of every star.

Near the inward direction the thin image can be much brighter. A separate direct scan at screen-plane y = 0.006020833 and yaw 0.004 radians gave a frequency ratio g ≈ 86.17. The bolometric intensity scales as g⁴. Spreading that light through the fixed display glow kernel produced a broad saturated rectangle. Free fall now shows the direct, tone-mapped flux and samples up to 32 horizontal subpixel positions near that boundary. The band itself is retained. Its precise displayed width depends on resolution and exposure.

At the same height as the stretch test, scanning yaw 167°–172° in 0.1° increments finds a disk image at 169°–170.6° for both steps. Its brightness and texture depend on the disk model. Very long rays near the ring previously exceeded the integration budget and appeared black. The deep solver now allows longer paths and adjusts the step for slowly varying radial motion. The budget is still finite. These convergence checks test this implementation of ideal Kerr geometry, not the behavior of an accreting interior.

## Testing gravitational lensing

Start with **7**, hold **E** to approach and **C** to retreat. Hold **A** or **Z** at the same time to change spin. The title shows the observer radius and horizontal field of view. Travel eases in and out. From presets 1–5 the first travel input switches from infinity to 120 rg with the current image-plane width. This switch can change the framing. Use **7** for a wide view throughout the approach.

In views 1–5 the camera uses parallel rays. At wide zoom the sky near the edges samples a small range of directions. Spin also shifts the high-magnification region. For a perspective view use 7. During movement, the outer disk blends in sky samples from escaping rays, with less star detail than the settled view.

E/C travel samples a series of locally nonrotating observers at different radii. It does not simulate a falling spacecraft or include Doppler shifts from radial flight. Spin changes likewise compare stationary Kerr solutions.

Press **6** for a nearby observer or **7** for a distant observer. Both start at the same inclination and horizontal field of view with the disk hidden. Watch the background star clouds bend around the shadow. Press **K** to compare spin, **V** to reverse it and **D** to add the disk. The wheel changes field of view at the selected radius.

![Left column at 12 rg and right at 120 rg. Top row without spin and bottom at +0.90](../../screenshots/black-hole-lensing.jpg)

The camera uses a local zero-angular-momentum observer at a fixed Boyer–Lindquist radius. [The ray launch](src/kerr.zn) converts local pinhole directions to conserved energy and angular momentum and starts integration at the observer. The disk frequency shift includes the local observer energy correction. The simulation clock still measures coordinate time. Presets 1–5 retain the original observer at infinity.

At zero spin, the [analytic angular radius](https://arxiv.org/abs/2105.07101) satisfies sin α = 3√3 √(1 − 2/r) / r outside the photon sphere. The checks bracket the shadow using rays 0.1% inside and outside the predicted image radius at 12, 36 and 120 rg.

## Physics

[physics.zn](src/physics.zn) uses units with G = c = M = 1 and a stationary observer at infinity for presets 1–5. At zero spin the horizon is at r = 2, the unstable circular photon orbit is at r = 3 and the innermost stable circular orbit (ISCO) is at r = 6. With the disk hidden, the apparent shadow has radius b = 3√3 on the image plane.

- **Schwarzschild light bending.** For impact parameter b and angle φ in the photon's orbital plane, set w = b/r. The solver starts with w = 0, w′ = 1 and evolves w″ = 3w²/b − w using fourth-order Runge–Kutta. It follows rays until capture, escape or five half-turns. A nonuniform lookup table concentrates samples near 3√3. [render.zn](src/render.zn) checks successive disk crossings in order and samples the outgoing sky direction for escaping rays.
- **Schwarzschild time delays.** The solver integrates τ′ = b/(1 + w′), where τ = t + r + 2 ln(r/2 − 1) and t increases along the backward ray. Subtracting the common flight time from infinity keeps relative delays finite. Each image samples the disk at its own emission time.
- **Kerr light bending.** [kerr.zn](src/kerr.zn) traces null geodesics backward in Mino time using the [separated Kerr equations](https://arxiv.org/pdf/1910.12881). It evolves inverse radius and direction with fourth-order Taylor steps and integrates the radial azimuth correction and time delay by midpoint quadrature. Rays reach the opaque disk, escape or fall through the horizon at r₊ = 1 + √(1 − a²). A finite integration limit and pixel sampling restrict detail near the shadow boundary.
- **Orbiting gas.** The disk extends from the ISCO to 36 rg. The ISCO solves r² − 6r + 8a√r − 3a² = 0 outside the horizon. The gas moves at Ω = 1/(r³ᐟ² + a). For λ = −x sin i, the observed frequency ratio is g = √[r³ᐟ²(r³ᐟ² − 3√r + 2a)] / (r³ᐟ² + a − λ). The renderer multiplies bolometric intensity by g⁴ before tone mapping.
- **Emission model.** The mean brightness follows the zero-torque [Page–Thorne flux integral](https://arxiv.org/pdf/1909.10322#page=5) sampled over 6,000 radial intervals. It peaks near 9.55 rg at zero spin. The renderer tapers the last 10 rg and compensates exposure when the ISCO moves inside 6 rg. [light.zn](src/light.zn) normalizes the procedural texture around each annulus and advects it at the local orbital rate. The radial texture coordinate stays fixed in rg while spin changes, so the moving ISCO reveals or hides material without rescaling the entire disk. The star clouds, warm color scale and [optical glow](src/glare.zn) are illustrative. Changing spin switches between stationary solutions. The simulation omits evolving gas dynamics, magnetic fields and spectral radiative transfer.

The viewing angle stops at 89.5° to avoid the degenerate projection of a disk with zero thickness.

## Verify and export

```sh
cd examples/black-hole/build
./black-hole --spin 90
./black-hole --gpu --volume --spin 90
./black-hole --spin -95 --snapshot retrograde.ppm 3
./black-hole --check
./black-hole --bench
./black-hole --sweep
./black-hole --flight
./black-hole --spin 90 --plunge
./black-hole --spin 90 --ring
./black-hole --snapshot disk.ppm
./black-hole --snapshot polar.ppm 2
./black-hole --sequence orbit- 60 3
```

Place optional `--gpu`, `--volume` and `--workers N` before `--spin` and specify hundredths of the spin parameter as an integer from −95 to 95.

[The checks](src/checks.zn) bracket the capture threshold, compare three scattering orbits and the disk flux against independent integrals, and test the turning radius, secondary image delay, inner disk boundary, orbital period and frequency shifts. Kerr tests include the zero-spin limit, frame dragging, ISCO radii, asymmetric shadow edges and step convergence. A failed check returns a nonzero exit status.

`--bench` exercises 120 frames each at full and fast resolution plus a 16-frame camera sweep and a 32-frame spin-and-camera sweep. Use `--spin 90 --bench` to measure a rotating view. It excludes X11, the debug overlay, frame pacing and file output. Use it to compare builds on the same machine. The live overlay gives the interactive frame rate.

Use `--overlay --plunge` and `--overlay --equator` for inclined and equatorial grid benchmarks with yaw. Replace `--overlay` with `--lattice` to test the isolated space grid. Both paths sweep 180 radii across the two horizons and exclude window presentation. In equatorial free fall the thin disk overlay and isolated lattice reuse reflection-symmetric ray paths and recalculate sky coordinates for the other hemisphere. The inclined path has no such symmetry. Neither test enables Q mode.

`--ring` rotates the equatorial camera through a full turn at the endpoint. `--plunge` benchmarks 180 views through both horizons at approximately equal radius intervals while sweeping the viewing direction. `--flight` tests a round trip from 240 to 12 rg and back with simultaneous spin, tilt and roll changes at a fixed 90° field of view. `--sweep` times 180 pipelined native-resolution frames with simultaneous spin, tilt, roll and zoom changes. It reports the mean, median, 95th percentile, maximum and count over 16 ms. Measurements use a millisecond clock and exclude X11 and pacing.

Command-line exports use full-resolution binary PPM without the overlay. The optional last number selects a view from 1 to 7. The sequence example writes `orbit-0.ppm` through `orbit-59.ppm` at a fixed 30 frames per second of playback. Allow about 2.8 MB per frame. Existing output files with matching names are replaced.

## References

- [Eric Bruneton, *Real-time High-Quality Rendering of Non-Rotating Black Holes*](https://ebruneton.github.io/black_hole_shader/paper.pdf) covers orbit tables, disk intersections, retarded time and frequency shifts. The paper uses the Schwarzschild radius as its length unit, equal to two gravitational radii here.
- [Jean-Pierre Luminet, *Image of a Spherical Black Hole with Thin Accretion Disk*](https://articles.adsabs.harvard.edu/pdf/1979A%26A....75..228L) derives the observed brightness of an orbiting disk.
- [NASA Goddard, *Black Hole Accretion Disk Visualization*](https://science.nasa.gov/svs/black-hole-accretion-disk-visualization/) illustrates the dependence on viewing angle.
