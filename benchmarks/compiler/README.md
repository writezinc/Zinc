# Compiler benchmark (experimental)

Run from the repository root with an already built compiler:

```sh
python3 benchmarks/compiler/runner.py --runs 20 --warmups 1
```

Use `--functions 10 100`, `--modes zinc-native zinc-llvm zinc-scg gcc clang`,
`--eligibility 0 50 100`, and `--profiles default optimized` to narrow a run.
Pass `--scg-native-batch 64` to measure the experimental compiler-produced
multi-function objects. SCG inspection verifies the expected batch count outside
the timed trial. A zero batch size uses the existing one-function objects.
Results are written to `benchmarks/results/` as environment metadata, raw JSON
and HTML. Missing tools are reported. Build and execution failures are retained
in raw data and the report. Every executable must return 42 without output.
The runner exits nonzero if an attempted inspection, build, or execution fails;
missing optional compilers are reported as unavailable without failing the run.
`complete` indicates that the run finished, not that every workload succeeded.

Measure the Zinc package cache separately:

```sh
python3 benchmarks/compiler/incremental.py --runs 20 --functions 100
```

`incremental.json` and `incremental.html` report fresh package builds, cache
hits, and rebuilds after a comment-only source change, for LLVM and SCG.
Each trial uses a new package directory, verifies the cache outcome and executes
each result. OS and compiler caches are not cleared; fresh refers to package
artifacts, not a cold machine. This uses the repository's built compiler and
driver rather than a custom compiler passed to the scalar runner.

To investigate compiler stages on Linux, run
`python3 benchmarks/compiler/profile_stages.py --compiler build/zincc SOURCE.zn`.
It builds a disposable instrumented compiler and reports process CPU time in
microseconds. Parse time includes IR validation, optimization and lowering; do
not add those nested values to it. The instrumentation uses libc `clock()` and
is intended for short diagnostic runs, not final benchmark measurements.

The generated scalar fixture uses a function call chain in each language.
The C definitions are in reverse order to satisfy C declaration rules. Compiler
optimizations, runtimes and stack behavior can still differ between languages;
SCG's mixed fixtures also include float conversions to force LLVM ownership.
Results generated before `scalar-call-chain-v2` used a different call graph for
C, Rust and Go; they must not be compared as if they were the same workload.
Percentages describe the
requested native-compatible function bodies. A separate, unmeasured SCG compile
records actual classification, output route and object count; `main` ownership
is recorded separately. The 0-function case provides
an empty entry, not a printed Hello World. All trials start fresh output files,
but OS caches are warm; this is not a cold-cache or incremental measurement.
Trials rotate the starting compiler; partial JSON and HTML are saved throughout
the run and marked incomplete until all scheduled jobs finish.
Zinc native emits an executable directly. Other adapters include their linker;
Zinc LLVM records its linker phase separately, SCG currently records it together.
RSS is the peak reported by Linux wait4 for each measured command, not a
measurement of simultaneous process-tree memory. Runtime is one process launch per compiled artifact, so it
is not a throughput benchmark. Different language runtimes and compiler flags
make comparisons illustrative rather than equivalent optimization guarantees.

Zig, Odin and V adapters, real projects, module/struct/control-flow fixtures,
cold-machine builds, richer incremental edits, and separate SCG link timing remain future work. Never
interpret missing cases as successful runs.
