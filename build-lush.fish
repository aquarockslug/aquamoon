#!/usr/bin/env fish

# Change to the directory containing this script
cd (dirname (status -f))

echo "Ensuring lush submodule exists..."

# Initialize and update the lush submodule if needed
if not test -d lib/lush/.git
    echo "Initializing lush submodule..."
    git submodule init lib/lush
    or exit 1
    git submodule update lib/lush
    or exit 1
else
    echo "Lush submodule already present."
end

echo "Building lush..."

# Build in release mode
cargo build --release --manifest-path lib/lush/Cargo.toml
or exit 1

echo "Installing lush binary to ./bin..."

# Create bin directory if it doesn't exist
mkdir -p bin

# Copy the built binary
cp lib/lush/target/release/lush bin/lush

# Make it executable
chmod +x bin/lush

echo "Done! Lush installed to ./bin/lush"
