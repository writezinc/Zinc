#!/bin/sh
# Install the latest Zinc release for Linux x86-64 into ~/.zinc.
#
#   curl -fsSL https://raw.githubusercontent.com/writezinc/Zinc/main/install.sh | sh
#
# ZINC_VERSION=v0.1.0 picks a release, ZINC_HOME and ZINC_BIN_DIR change
# where it goes. Run it again to update.
set -eu

main() {
    home=${ZINC_HOME:-$HOME/.zinc}
    bin=${ZINC_BIN_DIR:-$HOME/.local/bin}
    name=zinc-linux-x86_64
    releases=https://github.com/writezinc/Zinc/releases
    if [ -n "${ZINC_VERSION:-}" ]; then
        url=${ZINC_DOWNLOAD_URL:-$releases/download/$ZINC_VERSION}
    else
        url=${ZINC_DOWNLOAD_URL:-$releases/latest/download}
    fi

    [ "$(uname -s)-$(uname -m)" = Linux-x86_64 ] ||
        fail 'releases are Linux x86-64 only; see docs/BUILDING.md to build from source'
    for tool in curl tar sha256sum; do
        command -v "$tool" >/dev/null || fail "please install $tool"
    done

    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    echo "Downloading Zinc..."
    curl -fsSL -o "$work/$name.tar.gz" "$url/$name.tar.gz" || fail "could not download $url/$name.tar.gz"
    curl -fsSL -o "$work/$name.tar.gz.sha256" "$url/$name.tar.gz.sha256" || fail 'could not download the checksum'
    (cd "$work" && sha256sum -c "$name.tar.gz.sha256" >/dev/null) || fail 'checksum does not match'
    tar -xzf "$work/$name.tar.gz" -C "$work"
    "$work/$name/bin/zinc" version >/dev/null || fail 'this release does not run here (it needs glibc 2.34 or newer)'

    mkdir -p "$home" "$bin"
    rm -rf "$home/toolchain"
    mv "$work/$name" "$home/toolchain"
    # A script, not a symlink: the launcher finds its files from its own path.
    printf '#!/bin/sh\nexec "%s/toolchain/bin/zinc" "$@"\n' "$home" >"$bin/zinc"
    chmod +x "$bin/zinc"

    echo "Zinc is installed: $bin/zinc"
    case ":$PATH:" in
        *":$bin:"*) ;;
        *) echo "Add it to your PATH:  export PATH=\"$bin:\$PATH\"" ;;
    esac
    clang=$(clang -dumpversion 2>/dev/null | cut -d. -f1)
    if [ "${clang:-0}" -lt 15 ]; then
        echo 'Zinc needs Clang 15 or newer to build programs.'
        echo 'On Ubuntu 22.04: sudo apt install clang-15, then put /usr/lib/llvm-15/bin first in PATH.'
    fi
    command -v bwrap >/dev/null || echo 'zinc run also needs Bubblewrap.'
}

fail() {
    echo "install.sh: $*" >&2
    exit 1
}

main
