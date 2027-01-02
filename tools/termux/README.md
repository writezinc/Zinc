# Building Zinc for a Termux device

This bootstrap path is experimental. It builds and self-verifies the compiler
on the device. It still needs validation on an Android device. It requires a 64-bit Android installation with Termux, Clang,
make, libcurl with WSS support, OpenSSL, coreutils and tar. Termux's package
names for libcurl and OpenSSL include their headers.

On a Linux checkout with a verified compiler, prepare the compiler LLVM IR.

```sh
make compiler
sh tools/termux/prepare.sh build/termux-bootstrap.tar.gz
```

Transfer the archive and a matching copy of the checkout to the phone. Include
local changes you want to test. The archive contains compiler IR and source
checksums. It does not contain your checkout or any bot credentials.

In Termux, from the matching checkout, install the required packages and run:

```sh
pkg install clang make libcurl openssl coreutils tar
sh tools/termux/bootstrap.sh /path/to/termux-bootstrap.tar.gz
sh tools/termux/check.sh
```

The bootstrap checks source hashes and verifies three linked compiler stages
on the phone. It adjusts `bin/zinc` and `bin/zincc` shebangs using Termux's
`termux-fix-shebang`, which changes those files in that checkout. The check
compiles and runs a small program.
