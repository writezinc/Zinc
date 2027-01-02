# Windows seed transition

On 2026-12-17 the Linux x86-64 seed was run in a network-disabled Debian Linux
guest under QEMU on Windows. The seed's SHA-256 matched `TRANSITION.md`:

`ab0a887581b3cb6788ddb88c01ec4e570b3e8dd326d801a450f6a39c08510ac4`

The compiler source was assembled from `compiler/sources.list` at checkout
commit `a7e38c7cf1e78ec5872ac67523ae0f91c49091be`, with the Windows port
changes present in the working tree. The assembled source SHA-256 was
`af8d9ff0d8a3e3c2eab2b0937ed55895b393aaa9cd929551d2c77b0bf0fa3742`.
The seed emitted IR with SHA-256
`c8f181a9a7d42ed10abd3dd584bce99ae8287ce4970c9c39ddd25ea871defb49`.
That hash was independently computed in the guest and on the transferred IR.

MSYS2 CLANG64 Clang 23.1.8 linked the IR with the Windows runtime to produce
the transition compiler, SHA-256
`1baf7292dd881276e874b5bf59f5adff7044736468cc1bac31ea9564424ac6fc`.
The transition compiler then bootstrapped the Windows compiler and driver;
stage 2, 3 and 4 IR matched byte-for-byte. After the process argument quoting
fix, the bootstrap was repeated and its compiler was used as the seed for a
second build in a separate source copy. That build also passed the stage 2, 3
and 4 comparisons. The compiler executables from the two Windows builds differ
only in their PE header and debug-directory timestamps.

The exported `zinc-windows-x86_64.exe` is the compiler from the first of these
two Windows builds, SHA-256
`3ed267069ae8b859f08f718f7b8d1f8746ae0bbb9653d34fbc876c9f345cd75e`.
It was copied without modification. Native compilation and Windows runtime
checks passed. These records support review of the transition; self-host
equality does not establish an independent trust root.
