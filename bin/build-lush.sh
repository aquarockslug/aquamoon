#!/usr/bin/env bash
set -e
cd "$(dirname "$0")"
REPO_ROOT="$(cd .. && pwd)"
cd "$REPO_ROOT"

if [ ! -d lib/lush/.git ]; then
  echo "Initializing lush submodule..."
  git submodule init lib/lush
  git submodule update lib/lush
fi

if ! command -v cargo >/dev/null 2>&1; then
  echo "Error: cargo is not installed. Install Rust/Cargo with your system package manager (pkg) if you need LuSH." >&2
  exit 1
fi

RUSTFLAGS="-C link-args=-Wl,--export-dynamic" cargo build --release --manifest-path lib/lush/Cargo.toml
mkdir -p bin
cp lib/lush/target/release/lush bin/lush
chmod +x bin/lush
echo "Done: ./bin/lush"
