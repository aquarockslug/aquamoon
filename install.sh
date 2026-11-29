#!/usr/bin/env bash

set -euo pipefail

# Change to the directory containing this script
cd "$(dirname "$0")"

echo "=== Aquamoon Desktop Installer ==="
echo ""

if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
    echo "Error: run install.sh as a normal user, not root." >&2
    exit 1
fi

if ! command -v pacman >/dev/null 2>&1; then
    echo "Error: pacman not found. Aquamoon currently supports Arch-based systems." >&2
    exit 1
fi

PACMAN_PKGS=(
    river base-devel wayland-protocols noctalia neovide television bat ripgrep git
    wl-clipboard tree-sitter-cli cosmic-files cosmic-player cosmic-viewer starship
    tombi upower eza dust duf fish meson ninja rust lua
)

# aurora, streamtube
AUR_PKGS=(
    tofi serein-bin flectar-mail-bin apple_cursor
)

echo "Step 1: Installing pacman dependencies..."
sudo pacman -S --needed --noconfirm "${PACMAN_PKGS[@]}"

echo ""
echo "Step 2: Ensuring an AUR helper is available..."
if ! command -v paru >/dev/null 2>&1 && ! command -v yay >/dev/null 2>&1; then
    echo "No AUR helper found; bootstrapping paru-bin..."
    tmpdir="$(mktemp -d)"
    trap 'rm -rf "$tmpdir"' EXIT
    git clone --depth 1 https://aur.archlinux.org/paru-bin.git "$tmpdir/paru-bin"
    (cd "$tmpdir/paru-bin" && makepkg -si --noconfirm)
    rm -rf "$tmpdir"
    trap - EXIT
fi

AUR_HELPER=""
if command -v paru >/dev/null 2>&1; then
    AUR_HELPER="paru"
elif command -v yay >/dev/null 2>&1; then
    AUR_HELPER="yay"
fi

if [[ -z "$AUR_HELPER" ]]; then
    echo "Error: no AUR helper available. Install paru or yay, then rerun install.sh." >&2
    exit 1
fi

echo ""
echo "Step 3: Installing AUR dependencies..."
"$AUR_HELPER" -S --needed --noconfirm "${AUR_PKGS[@]}"

echo ""
echo "Step 4: Building lush..."
./bin/build-lush.sh

echo ""
echo "Step 5: Running setup..."
./bin/lush ./sync.lush
echo "AQUAMOON" > ~/.config/haal/logo.txt

echo ""
echo "=== Installation complete ==="
