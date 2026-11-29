#!/usr/bin/env bash

set -e

# Change to the directory containing this script
cd "$(dirname "$0")"

# Get the repository root (parent of bin/)
REPO_ROOT="$(cd .. && pwd)"
cd "$REPO_ROOT"

echo "Ensuring lush submodule exists..."

# Initialize and update the lush submodule if needed
if [ ! -d lib/lush/.git ]; then
    echo "Initializing lush submodule..."
    git submodule init lib/lush
    git submodule update lib/lush
else
    echo "Lush submodule already present."
fi

echo "Building lush..."

# Build in release mode with dynamic symbol export for C module loading
RUSTFLAGS="-C link-args=-Wl,--export-dynamic" cargo build --release --manifest-path lib/lush/Cargo.toml

echo "Installing lush binary to ./bin..."

# Create bin directory if it doesn't exist
mkdir -p bin

# Copy the built binary
cp lib/lush/target/release/lush bin/lush

# Make it executable
chmod +x bin/lush

echo "Done! Lush installed to ./bin/lush"
