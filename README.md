# Aquamoon

Arch + river desktop configured with Lua and TOML. The floating WM in `wm/wm.lua` is forked from [tinyrwm](https://codeberg.org/river/tinyrwm); this repo adds TOML keybindings, tags, borders, window rules, themes, and shell/Neovim setup.

## Install

Arch-based system, normal user with `sudo`:

```sh
cd ~/.aquamoon
./install.sh
river
```

`install.sh` installs packages (including an AUR helper), builds LuSH, and runs `sync.lush` to generate dotfiles under `~/.config`. Optional extras: `noctalia-greeter`, `greetd`, `lua-language-server`.

## Configure

Edit `toml/*.toml`, then rerun `./bin/lush sync.lush` to regenerate dotfiles. Palettes and wallpapers live in `palettes/` and `wallpapers/`.

## Utilities

Wrappers in `bin/` are on PATH after setup:

- `aqua-config list|show|get|set|validate` — inspect or edit TOML, e.g. `aqua-config set aquamoon layout.gaps 16`
- `aqua-theme [list|status|palette|wallpaper]` — pick or inspect a theme (random one is applied at login)
- `checkhealth [-q]` — check dependencies and configs
- `aqua-backup save|list|restore` — snapshot and restore `toml/`

General LuSH helpers are in `lua/utils/` (`archive`, `jsontool`, `procs`); run `bin/lush lua/utils/<name>.lush` with no args to see usage. Other entrypoints: `bin/haal` (launcher) and `bin/wm` (river WM).
