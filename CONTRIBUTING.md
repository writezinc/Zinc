# Contributing to Zinc

## Report a bug

Open an issue with the smallest program that shows the problem, what you
expected, what happened, your operating system and the commit you built.

## Set up

Follow [Building Zinc](docs/BUILDING.md), then run the tests:

```sh
make compiler
make test
```

The tests need Clang/LLVM, Python 3, Node.js, Bubblewrap, and the libcurl and
OpenSSL development files.

## Send a pull request

1. Fork the repository and create a branch from `main`.
2. Keep the change focused and add a test under `tests/`.
3. Update the documentation when behavior changes.
4. Run `make test`.
5. Describe what changed and why.

Do not replace the files in `bootstrap/seed/`. See
[self-hosting](docs/SELF_HOSTING.md) for how the seed is verified.

Only add code or assets you have the right to share. List third-party files in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Contributions are licensed
under the [MIT License](LICENSE).
