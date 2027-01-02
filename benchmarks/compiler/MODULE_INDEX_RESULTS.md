# Module function index comparison

Exploratory measurement on Linux x86-64, Intel Core i5-1235U, with warm OS
caches. Each compiler emitted LLVM IR from the same generated Zinc scalar call
chain. Three sequential trials alternated the order of the two compiler builds;
reported time is wall time around each compiler process, and RSS is Linux
`wait4` maximum RSS. This is not a full benchmark and three samples do not
establish a p95 or rule out smaller regressions.

| Functions | Previous index median | Module index median | Previous peak RSS median | Module index peak RSS median |
| ---: | ---: | ---: | ---: | ---: |
| 5,000 | 8.30 s | 8.23 s | 58,160 KiB | 58,624 KiB |
| 10,000 | 36.52 s | 36.32 s | 223,892 KiB | 115,884 KiB |

All runs exited successfully; emitted IR SHA-256 hashes matched between the two
compilers and all trials for each fixture. Previous and current compiler
executables were built from the same working tree before and after the module
function index change. Measurements were taken on a shared machine without CPU
affinity or controlled clock frequency, so they should not be presented as a
portable performance claim.

For the synthetic 10,000-function fixture, a separate model of the hash inputs
for the module-function, return-type, argument-count and first-parameter entries
contained 40,000 entries in 8,006 of 8,192 buckets. The largest bucket had 10
entries; this is a fixture-specific estimate, not runtime collision telemetry.
The result does not establish that hash collisions are the main remaining cost.

The frontend still has quadratic scaling elsewhere: the measured 10,000-function
case took about 4.4 times the 5,000-function case. Further work should profile
the module loader, source scanning, IR and backend separately before changing
other data structures.
