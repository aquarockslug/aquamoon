# Aquamoon

Arch + river 0.5, configured with Lua and TOML.

The vendored `wm/wm.lua` is a floating window manager forked from [tinyrwm](https://codeberg.org/river/tinyrwm). Aquamoon layers on TOML keybindings, tags, borders, window rules, and startup commands.

## Install

Aquamoon currently targets Arch-based systems with `pacman` and `sudo`.

From the repo:

```sh
cd ~/.aquamoon
./install.sh
river
```

`install.sh` is the only command needed for a first-time install. It installs required pacman packages (including `rust` and `lua`), ensures an AUR helper (`paru`/`yay`, bootstrapping `paru-bin` if needed), installs required AUR packages, builds the LuSH interpreter (`bin/build-lush.sh`), and runs `sync.lush`. No luarocks required.

Optional packages you may want afterwards: `noctalia-greeter` + `greetd`, `lua-language-server`, `firefox`, `gimp`, `mpv`, `qutebrowser`, `loupe`.

## Config
All configuration is done by editing files in the toml directory.

## LuSH utilities

The Aquamoon-specific helpers are LuSH scripts in `lua/aquamoon/`, exposed by small wrappers in `bin/` (which is on PATH):

| Command | Purpose |
| --- | --- |
| `aqua-config list` | list files in `toml/` |
| `aqua-config show <file>` | print all keys in a TOML file |
| `aqua-config get <file> <key.path>` | print one value |
| `aqua-config set <file> <key.path> <toml-value>` | set one value without dropping comments |
| `aqua-config validate [file]` | parse configs and check their includes |
| `aqua-theme` | pick a random palette and wallpaper (runs at session start) |
| `aqua-theme list / status / palette <name> / wallpaper <name>` | inspect or select a theme |
| `aqua-doctor [-q]` | check commands, installed helpers and TOML configs |
| `aqua-backup save / list / restore <archive> [--dry-run]` | snapshot and restore `toml/` |

`<file>` accepts a path, a name, or a name without `.toml`. Values passed to `aqua-config set` use TOML syntax, so strings need quotes: `aqua-config set aquamoon layout.gaps 16`, `aqua-config set theme theme.custom_palette '"Zephyr"'`.

Shared helpers for these scripts live in `lua/aquamoon/util.lush`; wrappers pass `--` so script flags are not intercepted by LuSH's CLI.

### General utilities

General-purpose LuSH scripts live directly in `lua/`. Run them with `bin/lush` (or execute them directly if `lush` is on PATH):

| Script | Purpose |
| --- | --- |
| `lua/archive.lush` | `pack <archive.zip|archive.tar.zst> <path>...` and `unpack <archive> [destination]` |
| `lua/jsontool.lush` | `show`, `get`, `set`, `validate` JSON files |
| `lua/fetch.lush` | download a URL with `net.wget` |
| `lua/notes.lush` | `add`, `list`, `path`, `clear` for a timestamped note file |
| `lua/procs.lush` | list processes by name; `procs <filter> exe`, or `procs names` |
| `lua/sysinfo.lush` | system overview; `sysinfo short` prints one line |

For example:

```sh
bin/lush lua/jsontool.lush show palettes/Aquarium.json
bin/lush lua/archive.lush pack backup.zip toml wallpapers
bin/lush lua/fetch.lush https://example.com/file.txt
bin/lush lua/notes.lush add "renew the SSL certificate"
bin/lush lua/procs.lush river exe
bin/lush lua/sysinfo.lush short
```

These scripts use word commands (such as `short` and `names`) instead of `-` flags so they can be invoked directly through `lush` without a `--` separator.

