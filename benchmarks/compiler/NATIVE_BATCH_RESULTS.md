# Experimental compiler-produced object batching

Exploratory Linux x86-64 result using `scalar-call-chain-v2`, 10,000 generated
functions, 90% native candidates, LLVM/Clang `-O2`, and a single source file.
The same compiler executable built both variants; three trials alternated the
order. The executable returned 42 in every trial. OS caches were warm and the
machine was not isolated or pinned to a CPU.

| Native functions per object | Native object files | Median build + link | Median wait4 peak RSS |
| ---: | ---: | ---: | ---: |
| 1 | 9,000 | 14.32 s | 462,824 KiB |
| Up to 64 | 141 | 12.85 s | 147,348 KiB |

The wait4 peak is the maximum reported for an individual measured process or
its reaped children, not the simultaneous process-tree total. Three trials and
one synthetic fixture are insufficient for a broad performance claim. Results
will vary with filesystem, linker, compiler, cache state, and function mix.
The generated function count excludes `main`, which is LLVM-owned in the mixed
case. Function calls within a batch, across batches and across the LLVM/native
boundary are covered by `tests/scg_batch.sh`.

Example, after building a compatible compiler:

```sh
python3 benchmarks/compiler/runner.py --modes zinc-scg --functions 10000 \
  --eligibility 90 --profiles optimized --runs 20 --scg-native-batch 64
```

Native batching remains experimental and opt-in; it is limited to 64 functions
per object and does not use an extra partial-link process. The separate
`--batch-objects` option performs relocatable linking after per-function objects
are written and has different time/memory costs.

## Default-profile scaling check

On 2026-12-08, a newly self-hosted compiler (SHA-256
`ab0a887581b3cb6788ddb88c01ec4e570b3e8dd326d801a450f6a39c08510ac4`)
ran the same 10,000-function fixture at four requested eligibility levels.
The host was Linux 6.18 x86-64, Intel Core i5-1235U; each cell is the median
of three runs, with the default (`-O0`) profile and no explicit warmups.
Every executable returned 42. Batch settings were run in order 0, 16, 32, 64,
without CPU isolation or interleaving, so timing differences can include
machine and cache drift. In particular the 0% and 100% rows involve no mixed
native object batches and should not be interpreted as batching speedups.

| Eligible | Batch | Native objects | Median compile + link | Median wait4 peak |
| ---: | ---: | ---: | ---: | ---: |
| 0% | 0 / 16 / 32 / 64 | 0 / 0 / 0 / 0 | 15.38 / 11.51 / 11.19 / 11.18 s | 220 / 221 / 221 / 220 MiB |
| 50% | 0 / 16 / 32 / 64 | 5000 / 313 / 157 / 79 | 10.52 / 7.19 / 7.49 / 7.24 s | 259 / 175 / 175 / 175 MiB |
| 90% | 0 / 16 / 32 / 64 | 9000 / 563 / 282 / 141 | 6.41 / 4.72 / 4.79 / 4.73 s | 453 / 140 / 140 / 140 MiB |
| 100% | 0 / 16 / 32 / 64 | 0 / 0 / 0 / 0 | 4.81 / 3.96 / 4.07 / 4.07 s | 126 / 126 / 126 / 126 MiB |

The 100% route is direct native ELF; the 0% route has no native objects.
The raw samples and environment metadata are in
`results/scg-10000-default/batch-{0,16,32,64}.json`. These three-sample
exploratory results do not justify changing the opt-in default; a stronger
comparison needs interleaved settings, warmups and more repetitions.
