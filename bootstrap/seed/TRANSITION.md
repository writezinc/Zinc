# Seed transition provenance

The previous bundled seed could not parse `extern fn` in the current compiler.
The replacement was produced through the following chain on Linux x86-64:

1. The previous bundled seed (SHA-256 `f0951ebf74d996f2085318ef4a7c4aa03cfeb1222383c7c145104e0c4bdecf5b`)
   built commit `6e2eef99e04a5f54e7562ec6c96c13da60ba44f3` in an isolated
   directory. Its stage 2, 3 and 4 LLVM IR matched byte-for-byte. The resulting
   transition compiler SHA-256 was `9af13c4c6a09d4d4e8c135d9408b6d7e270d281a713574040b99e002d3c8e766`.
2. That transition compiler built the current working-tree compiler. Its
   assembled source SHA-256 was `74cccfd4f9ad9ee33c11430e55149a9b8ed7f985026cc01dbbe3ce3d3aac978b`;
   the working tree included uncommitted changes. Stages 2, 3 and 4 matched.
3. The repository seed exporter published the verified compiler. The new seed
   SHA-256 is `ab0a887581b3cb6788ddb88c01ec4e570b3e8dd326d801a450f6a39c08510ac4`.
   A separate source copy without build artifacts completed `make compiler`
   using the new bundled seed; its resulting compiler matched the seed byte
   for byte and stages 2, 3 and 4 matched.

These hashes identify the artifacts used for this transition; they do not
replace review of the source changes or establish an independent trust root.
