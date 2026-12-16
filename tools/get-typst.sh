#!/bin/sh
# Fetches the Typst CLI the API server uses to render PDF documents (reports/*.typ).
# No pip, no npm, no system install: a single pinned binary, fetched once from the official
# GitHub release and verified against a sha256 pinned here. Usage: ./tools/get-typst.sh
set -e
HERE=$(cd "$(dirname "$0")/.." && pwd)
V=0.13.1
BIN="$HERE/.bin/typst-$V"

if [ ! -x "$BIN" ]; then
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)              T=aarch64-apple-darwin;       SHA=541e4f9eaca3f34ee865f81fc663e4839cb84d6253f71a372cd855b0a7283213 ;;
    Darwin-x86_64)             T=x86_64-apple-darwin;        SHA=4dabfe647f7f01ed9cc13ad8196a6c7f5e16f0732821b522d50740d3a9f5207b ;;
    Linux-x86_64)              T=x86_64-unknown-linux-musl;  SHA=7d214bfeffc2e585dc422d1a09d2b144969421281e8c7f5d784b65fc69b5673f ;;
    Linux-aarch64|Linux-arm64) T=aarch64-unknown-linux-musl; SHA=4f5b7ee6e57fb639019ee0f6bffcf940edad228ede6ff5269a9f05a1544ceed4 ;;
    *) echo "Unsupported platform $(uname -s)-$(uname -m): put the typst v$V binary at $BIN yourself."; exit 1 ;;
  esac
  echo "Fetching typst v$V ($T)..."
  mkdir -p "$HERE/.bin"
  curl -fsSL -o "$BIN.tar.xz" "https://github.com/typst/typst/releases/download/v$V/typst-$T.tar.xz"
  GOT=$(shasum -a 256 "$BIN.tar.xz" 2>/dev/null || sha256sum "$BIN.tar.xz"); GOT=${GOT%% *}
  [ "$GOT" = "$SHA" ] || { rm -f "$BIN.tar.xz"; echo "Checksum mismatch for typst-$T (got $GOT); refusing to run it."; exit 1; }
  tar -xJf "$BIN.tar.xz" -C "$HERE/.bin" "typst-$T/typst"
  mv "$HERE/.bin/typst-$T/typst" "$BIN" && chmod +x "$BIN"
  rmdir "$HERE/.bin/typst-$T" && rm -f "$BIN.tar.xz"
fi

"$BIN" --version
