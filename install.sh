#!/usr/bin/env bash

set -e

# Change to the directory containing this script
cd "$(dirname "$0")"

echo "=== Aquamoon Desktop Installer ==="
echo ""

# Step 1: Build lush
echo "Step 1: Building lush..."
./bin/build-lush.sh

echo ""
echo "Step 2: Running setup..."

# Step 2: Run sync.lush with the newly built lush binary
./bin/lush ./sync.lush

echo ""
echo "=== Installation complete ==="
