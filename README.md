# Aquamoon (unkernel/wland branch, Alpine/minimal)

Aquamoon config for running inside an [unkernel](./unkernel/) Linux guest (Alpine) with app windows shown by the **wland** browser compositor.

This branch intentionally does **not** run `wm/wm.lua` (River). It only launches guest Wayland apps via `wland`.

## Packages

`install.sh` supports `pkg`, `apk`, or `apt-get` (no pacman/paru). It installs the essentials except cosmic packages.

```sh
cd /path/to/aquamoon
./install.sh
```

Manual install examples:

```sh
# pkg / apk-based systems
sudo pkg add build-base git neovide television bat ripgrep wl-clipboard tree-sitter-cli starship tombi eza dust duf fish meson ninja rust lua foot

# apt-based systems (package names may vary)
sudo apt-get update && sudo apt-get install -y build-essential git neovide bat ripgrep wl-clipboard starship eza dust duf fish meson ninja-build cargo lua5.4 foot
```

## Run

```sh
./bin/aqua-session start          # starts neovide
./bin/aqua-session run editor     # neovide
./bin/aqua-session run terminal   # foot
./bin/aqua-session list
```

Direct (no wland wrapper, for local testing outside unkernel):

```sh
AQUAMOON_WLAND=0 ./bin/aqua-session run neovide
```

## Configure

Edit `toml/*.toml` (especially `toml/wland.toml`), then rerun:

```sh
./bin/lush sync.lush
```

Palettes and wallpapers live in `palettes/` and `wallpapers/`.

## Utilities

- `aqua-config list|show|get|set|validate` — inspect or edit TOML
- `aqua-theme [list|status|palette|wallpaper]` — pick or inspect a theme
- `checkhealth [-q]` — check dependencies and configs
- `aqua-backup save|list|restore` — snapshot and restore `toml/`
- `aqua-session [start|run|list|print]` — launch guest apps for wland/unkernel

General LuSH helpers are in `lua/utils/` (`archive`, `jsontool`, `procs`); run `bin/lush lua/utils/<name>.lush` with no args to see usage.
