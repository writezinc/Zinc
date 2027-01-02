# zinc-time

A monotonic millisecond clock and sleeping.

## Installation

Use the native Zinc toolchain on Linux x86-64. The first `now_ms []` call returns `0`.

This package ships with Zinc. In your project directory:

```sh
zinc add zinc-time
zinc install
zinc build
```

## Usage

```zn
use 'zinc-time' as time

int start = time.now_ms []
time.sleep_ms 16
int elapsed = time.now_ms [] sub start
```
