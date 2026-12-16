#!/bin/sh
# Compiles the client's CSS (src/input.css -> public/assets/app.css) with Tailwind's standalone CLI.
# No node, no npm, no node_modules: a single pinned binary, fetched once from the official release
# and verified against its published sha256. Usage: ./build.sh [--watch]
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
V=3.4.17
BIN="$HERE/.bin/tailwindcss-$V"

if [ ! -x "$BIN" ]; then
  case "$(uname -s)-$(uname -m)" in
    Darwin-arm64)              T=macos-arm64; SHA=a1d0c7985759accca0bf12e51ac1dcbf0f6cf2fffb62e6e0f62d091c477a10a3 ;;
    Darwin-x86_64)             T=macos-x64;   SHA=6cbdad74be776c087ffa5e9a057512c54898f9fe8828d3362212dfe32fc933a3 ;;
    Linux-x86_64)              T=linux-x64;   SHA=7d24f7fa191d2193b78cd5f5a42a6093e14409521908529f42d80b11fde1f1d4 ;;
    Linux-aarch64|Linux-arm64) T=linux-arm64; SHA=69b1378b8133192d7d2feb12a116fa12d035594f58db3eff215879e4ad8cf39b ;;
    *) echo "Unsupported platform $(uname -s)-$(uname -m): put the tailwindcss v$V standalone binary at $BIN yourself."; exit 1 ;;
  esac
  echo "Fetching tailwindcss v$V standalone ($T)..."
  mkdir -p "$HERE/.bin"
  curl -fsSL -o "$BIN.tmp" "https://github.com/tailwindlabs/tailwindcss/releases/download/v$V/tailwindcss-$T"
  GOT=$(shasum -a 256 "$BIN.tmp" 2>/dev/null || sha256sum "$BIN.tmp"); GOT=${GOT%% *}
  [ "$GOT" = "$SHA" ] || { rm -f "$BIN.tmp"; echo "Checksum mismatch for tailwindcss-$T (got $GOT); refusing to run it."; exit 1; }
  mv "$BIN.tmp" "$BIN" && chmod +x "$BIN"
fi

exec "$BIN" -c "$HERE/tailwind.config.js" -i "$HERE/src/input.css" -o "$HERE/public/assets/app.css" --minify "$@"
