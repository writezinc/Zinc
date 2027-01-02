# WebAssembly status

Zinc has experimental WebAssembly paths that share its typed IR. The `--wasi`
and `--emit-wasm-object` driver options use the LLVM backend. A separate
Zinc-written WebAssembly backend emits Wasm directly and powers the browser
playground. Each path has its own supported runtime and feature boundaries.

## Runnable subset

`--wasi` asks a WASI SDK's Clang to link a `wasm32-wasip1` command module. The
current supported subset includes integer/floating-point, control-flow and
function-call programs; `process.env`; Zinc string and byte helpers;
`io.read_line`, `io.print` (including integer and float interpolation), text and binary
file reads/writes, `fs.copy`, and `fs.exists`/`fs.rename`/
`fs.remove`/`fs.mkdir`/`fs.rmdir`/`fs.list` beneath a preopened directory.
Changing the working directory and process APIs are not linked yet. WASI Preview 1 does not
define a portable process current directory, so programs should use explicit
guest paths under their preopened directories. A small startup adapter passes
Zinc `main()`'s result to the WASI process exit service. Both `fn main [] int`
and `fn main [int argc, ptr str argv] int` are supported; the latter receives
the runner-provided argument vector, including the program name at index zero.

```sh
WASI_SDK_PATH=/path/to/wasi-sdk ./bin/zinc \
  tests/wasm/integer_control_flow.zn --wasi -o build/integer.wasm
```

The output is a WASI Preview 1 command module. You can run it with Wasmtime, or
use Node's WASI Preview 1 API:

```sh
node tests/wasm/run_wasi.mjs build/integer.wasm
WASI_SDK_PATH=/path/to/wasi-sdk make wasi-check
```

If the SDK is not in a standard location, set `WASI_SDK_PATH` or `WASI_CLANG`.
The WASI build links a small wasm32-specific runtime rather than the host LLVM
runtime. The Node test runner maps the module's output directory to guest path
`/sandbox`; other runners must provide an equivalent WASI preopen. Programs
that need unsupported Zinc runtime functions will fail at link time; they are
not silently stubbed. Zinc's i64 allocation sizes are adapted to explicit
`zinc_wasi_malloc_64` / `zinc_wasi_realloc_64` runtime shims, avoiding wasm32
libc signature mismatches for `sys.alloc` and `sys.realloc`. The LLVM backend
checks element counts and byte sizes before calling those shims. Oversized
requests return `null`, and a rejected reallocation leaves the old buffer intact.

## Zinc WebAssembly backend

`compiler/src/backend/wasm/` lowers typed Zinc IR straight to WebAssembly bytes, with
no LLVM involved:

```sh
make wasm-runtime                       # once; needs a WASI SDK at build time
ZINC_BACKEND=wasm bin/zincc app.zn app.wasm
node --experimental-wasi-unstable-preview1 run.mjs app.wasm   # any WASI host
```

- **Runtime and linking.** `build/zinc-runtime.wasm` (94 KiB) is `runtime/zinc_wasi.c`
  plus `runtime/zinc_wasm_glue.c`, built once as a WASI reactor. zincc adds the program's
  types, functions and globals to it. `link.zn` then renumbers the functions and leaves
  out every function, WASI import and math table that `_start` cannot reach. A small
  program takes about 25 KB. Set `ZINC_WASM_RUNTIME` to use a runtime module at another path.
- **Memory.** String literals are one passive data segment copied into the heap at
  `_start`; Zinc globals live in a zeroed heap block. Scalar variables whose address is
  never taken are Wasm locals. Other stack slots use a 1 MiB shadow stack, and a function
  without any needs no frame. A frame that does not fit prints `zinc: stack overflow` and
  traps. Arrays and structs are addressed by their storage; aggregates returned by value
  are copied to the heap.
- **Allocation.** `sys.alloc` and `sys.realloc` return `null` for nonpositive counts and
  for sizes above 2 GiB, which wasm32 cannot represent.
- **Control flow.** `structure.zn` rebuilds nested `block`, `loop` and `if` from the
  dominator tree. Irreducible graphs, which the frontend does not produce, fall back to
  one `loop` with a `br_table` dispatcher over the basic blocks. Set
  `ZINC_WASM_CFG=dispatch` to force that path. Phi inputs are copied on edges.
- **Values.** A value used right after it is computed stays on the operand stack instead
  of going through a local. Float literals are rounded correctly at any length.
- **Coverage.** `make wasm-backend-check` compiles every test program with LLVM and with
  both Wasm control-flow modes, then compares output and exit codes. It uses all CPU
  cores; set `JOBS` to limit it. Process spawning does not exist under WASI, so
  `process.exec`, `process.spawn` and `process.wait` return -1.
- **Settings.** `ZINC_WASM_MEMORY_MB` sets the maximum memory (64 by default, 2048 at
  most) and `ZINC_WASM_STACK_KB` the shadow stack (1024 by default).
- **Self-hosting.** The backend compiles the Zinc compiler. `make wasm-selfhost-check`
  runs the result under Node and checks that it reproduces itself byte for byte.
- **Limits.** Indirect calls are not lowered yet.

### Calling C and JavaScript

`extern fn` calls work without a linker. When the runtime's C library has the function,
the call goes there: the usual `math.h`, `string.h`, `stdio.h` and `stdlib.h` functions
listed in `tools/wasm/build-runtime.sh`. They use the wasm32 C ABI, so `long` in a
declaration also fits a 32-bit `size_t` or `long`. Functions with variadic arguments or C
`float` values are not included, and neither are those that exchange structs with the caller.

Any other name becomes a function import from the module `env`, which the host provides:

```zn
extern fn js_add [int a, float b] float
extern fn js_log [str text]
```

```js
const {instance} = await WebAssembly.instantiate(bytes, {
  wasi_snapshot_preview1: wasi.wasiImport,
  env: {
    js_add: (a, b) => a + b,
    js_log: pointer => {
      const memory = new Uint8Array(instance.exports.memory.buffer, pointer);
      console.log(new TextDecoder().decode(memory.slice(0, memory.indexOf(0))));
    },
  },
});
```

`int`, `bool` and pointers arrive as 32-bit numbers, `float` as a number and `long` as a
BigInt. Pointers are offsets into `instance.exports.memory`. The host has to provide every
import the program can reach, or instantiation fails. `link` lines have no effect.

### Functions JavaScript can call

Every `pub fn` in the entry file is exported under its own name, except `main` and functions
that take or return structs or arrays. Values are passed as described above. Call `_start`
once first; it runs `main`. A program with exported functions stays usable after `main`
returns 0, keeps its globals, and shows each printed line at once.

```zn
int calls = 0
pub fn tick [float time] int [
    calls = calls add 1
    = calls
]
```

To pass a string, copy its UTF-8 bytes and a zero byte to memory from the exported `malloc`.
A module that never reads standard input has an empty custom section `zinc.no-input`.

### Drawing in the playground

A program with `pub fn frame [float time]` keeps running after `main`: the browser playground
calls `frame` before every screen refresh with the seconds since the first one, until Stop.
A `frame` that does not return within about 2 seconds ends the program. These functions are
available; declare the ones you use:

```zn
extern fn canvas_size [int width, int height]             # 480 by 360 unless set
extern fn canvas_color [int red, int green, int blue]     # 0 to 255, for what follows
extern fn canvas_rect [float x, float y, float width, float height]
extern fn canvas_circle [float x, float y, float radius]
extern fn canvas_line [float x1, float y1, float x2, float y2, float thickness]
extern fn canvas_text [str text, float x, float y, float size]
extern fn key_down [str key] int                          # 'ArrowLeft', 'a', 'Space'
extern fn pointer_x [] float                              # mouse or finger
extern fn pointer_y [] float
extern fn pointer_down [] int
```

`examples/web/breakout.zn` is a complete game.

## Relocatable object smoke test

`--emit-wasm-object` only checks that Clang can compile Zinc's LLVM IR for
`wasm32-wasip1`; it does not link or run the result. It needs a Clang build with
the Wasm target enabled, but not a WASI sysroot:

```sh
./bin/zinc examples/hello.zn --emit-wasm-object build/hello.o
make wasm-object-check
```

Public deployment verification, full terminal emulation, JavaScript/DOM bindings,
arbitrary packages and current-directory support remain separate work. POSIX
process creation is outside this target's scope.
