#!/usr/bin/env sh
set -eu

cd "$(dirname "$0")"

echo "=== Aquamoon (unkernel/wland, Alpine) ==="
echo ""

if [ "${EUID:-$(id -u)}" -eq 0 ]; then
    echo "Error: run install.sh as a normal user, not root." >&2
    exit 1
fi

if ! command -v pkg >/dev/null 2>&1; then
    echo "Error: pkg not found. This branch expects a system with the pkg package manager." >&2
    exit 1
fi

# Essential packages (no cosmic packages).
PKGS="build-base git neovide television bat ripgrep wl-clipboard tree-sitter-cli starship tombi eza dust duf fish meson ninja rust lua foot"

echo "Installing packages: $PKGS"
sudo pkg add $PKGS

echo ""
echo "Done."
echo "Launch with: ./bin/aqua-session start"
