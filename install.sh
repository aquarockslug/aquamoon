#!/usr/bin/env sh
set -eu

cd "$(dirname "$0")"

echo "=== Aquamoon (unkernel/wland) ==="
echo ""

if [ "$(id -u)" -eq 0 ]; then
  SUDO=""
else
  SUDO="sudo"
fi

install_pkgs() {
  if command -v pkg >/dev/null 2>&1; then
    $SUDO pkg add "$@"
  elif command -v apk >/dev/null 2>&1; then
    $SUDO apk add --no-cache "$@"
  elif command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update
    # Install individually so one missing package doesn't block the rest.
    for p in "$@"; do
      $SUDO apt-get install -y "$p" || echo "warning: could not install $p"
    done
  else
    echo "Error: no supported package manager found (need pkg, apk, or apt-get)." >&2
    exit 1
  fi
}

# No cosmic packages.
if command -v apt-get >/dev/null 2>&1 && ! command -v pkg >/dev/null 2>&1 && ! command -v apk >/dev/null 2>&1; then
  PKGS="build-essential git neovide bat ripgrep wl-clipboard starship eza dust duf fish meson ninja-build cargo lua5.4 foot television tree-sitter-cli tombi"
else
  PKGS="build-base git neovide television bat ripgrep wl-clipboard tree-sitter-cli starship tombi eza dust duf fish meson ninja rust lua foot"
fi

echo "Installing packages: $PKGS"
install_pkgs $PKGS

echo ""
echo "Done."
echo "Launch with: ./bin/aqua-session start"
