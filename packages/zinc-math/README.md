# zinc-math

Floating point math from the C library, fast pseudo-random numbers and smooth noise.

## Installation

Building a consumer requires a native Zinc toolchain and the C math library (`libm`).

This package ships with Zinc. In your project directory:

```sh
zinc add zinc-math
zinc install
zinc build
```

## Usage

```zn
use 'zinc-math' as math

float d = math.sqrt [x mul x add y mul y]
int cell = math.floor_int 3.7          # 3
math.seed 42
float r = math.rand_unit []             # 0 <= r < 1
float h = math.noise2 x, z, 16.0, 7     # smooth 2D noise in 0..1
```

- `sqrt`, `sin`, `cos`, `tan`, `atan2`, `floor`, `ceil`, `fabs`, `pow`, `exp`, `log` (libm)
- `pi`, `to_float`, `floor_int`, `clamp`, `clamp_int`, `min`, `max`, `lerp`, `smoothstep`
- `seed`, `rand`, `rand_unit` (xorshift32)
- `hash3`, `hash_unit` (repeatable hashes of three ints), `noise2` (value noise)
