# omaflake catalog

The official catalog of [omaflake](https://github.com/omaflake/omaflake) – disposable NixOS and macOS VMs on Mac and
Linux: **recipes**, the **modules** they are made of, **key bindings** and **looks**. A recipe declares what a VM is –
a platform, its modules, a suggested look and key bindings, what a VM needs and how it runs; omaflake builds an image
from a recipe and starts VMs from that image.

omaflake ships none of it. It knows this repository as its default **source**: the Recipes, Modules and Looks tabs list
what is here, and installing a recipe brings what it is made of. Entries by `omaflake` from this repository are marked
as official and suggested at the first start. Anyone can propose a recipe, a module, key bindings or a look by pull
request (CONTRIBUTING.md); the core team reviews it (REVIEW.md) before it is merged. You can also run a catalog of your
own (FORKING.md).

How recipes work: [Writing recipes](https://omaflake.dev/recipes/) on omaflake.dev.

## Layout

```
catalog.json                        generated – the one file omaflake reads to browse this source
source.toml                         name and description of this source, allowed licenses
tags.toml                           the tags recipes and modules ([tags]) and looks ([looks]) may use
capabilities.toml                   what modules may provide and need (desktop, terminal, editor, …)
recipes/<author>/<platform>/<name>/ one folder per recipe
  recipe.toml                       what is in it, how it looks, which keys, what a VM needs – data only
modules/<author>/<platform>/<name>/ one folder per module
  module.toml                       its version, capabilities, actions with default keys
  default.nix                       a NixOS module (platform nixos) or a nix-darwin module (platform macos)
  …                                 its own files: scripts, configs, icons, assets
keymaps/<author>/<name>/            one folder per key binding set
  keymap.toml                       keys for modules' actions
looks/<author>/<name>/              one folder per look
  look.toml                         its colours and choices (schema look/v1)
  preview.png                       optional: a screenshot
tools/catalog.py                    checks everything (also overlapping keys) and writes catalog.json
.github/                            CI (the same check) and the pull request checklist
```

- `<author>` is the GitHub name of whoever submitted it (`omaflake` for the core team's). The folder is its identity:
  a recipe's ID is `<author>.<platform>.<name>`, a module's too; recipes name modules, key bindings and looks as
  `<author>/<name>` (a module of the recipe's platform).
- `<platform>` is `nixos` or `macos`. A recipe or module for both is two folders.
- A recipe is data; the Nix is in modules, on top of omaflake's platform (guest hardware, the omaflake agent, user,
  keys, locale, the look's files), never a flake of its own.

## Recipes

| Recipe | Modules |
|---|---|
| `omaflake/nixos/neovim-minimal` | hyprland, shell, wezterm, zellij, neovim |
| `omaflake/nixos/neovim-research` | as neovim-minimal + zathura, latex, typst, python-data, pandoc |
| `omaflake/nixos/emacs-minimal` | hyprland, shell, wezterm, emacs |
| `omaflake/macos/minimal` | desktop, shell |
| `omaflake/macos/research` | desktop, shell, wezterm, zellij, neovim, latex, typst, vscode, pandoc, lazygit, homebrew |
| `omaflake/macos/xcode` | desktop, shell, homebrew, xcode |
| `omaflake/macos/microsoft-365` | desktop, shell, microsoft-365 – ephemeral: Office, Teams and OneDrive; you sign in in the VM |
| `omaflake/macos/github-runner` | shell, homebrew, xcode, github-runner – headless, no folders of the Mac: a self-hosted GitHub Actions runner (below) |
| `omaflake/nixos/docker` | shell, docker – headless: the Docker engine for the other VMs of its networks |
| `omaflake/nixos/github-runner` | shell, docker, github-runner – headless, no folders of the Mac: a self-hosted GitHub Actions runner on Linux (below) |
| `omaflake/nixos/lab`, `omaflake/macos/lab` | for developing omaflake itself (shown in developer mode only): + omaflake-dev |

All but `nixos/docker` and the two `github-runner` recipes (headless) with the look `omaflake/omaflake` and the key
bindings `omaflake/default`.

### GitHub Actions runners on macOS and Linux

`omaflake/macos/github-runner` (with Xcode) and `omaflake/nixos/github-runner` (with Docker) are VMs that serve as
self-hosted runners and stay registered. Both run side by side on one Mac – a macOS runner cannot run Linux jobs.

**With omaflake's GitHub App** (omaflake 0.9.4 or later): sign in once under Settings → GitHub (or `omaf github login`) –
omaflake shows a code to type at github.com/login/device – and install the
[app](https://github.com/apps/omaflake) in every organisation that should get runners. The New VM form and the VM's
settings then list your organisations: how many runners each gets in this VM, and in which runner group. On the command
line:

```sh
omaf github login
omaf new <vm> -r macos/github-runner --set runners=<org>:2,<other-org>   # <org>[:<count>[:<group>]]
omaf settings <vm> --set runners=<org>:1                                 # change it later, also while the VM runs
```

omaflake makes the registration tokens on your computer; your sign-in never enters a VM. Runners are named
`<vm>@<host>-<org>`, `-2`, `-3` … for more. Fewer runners in the settings, or removing the VM, deregisters them on GitHub.
On GitHub Free an organisation has only the runner group Default, which serves all its repositories.

**Without a sign-in** (also for a single repository): one runner, with the organisation's or repository's URL and a
registration token (GitHub: Settings → Actions → Runners → New self-hosted runner; the value after `--token`, valid for
an hour). The New VM form asks for both, or:

```sh
omaf new <vm> -r macos/github-runner --set url=https://github.com/<org>   # asks for the token in a terminal
```

The token goes to the VM over SSH and is not kept; the URL is. Another URL or a new registration later: **Settings …**
on the VM's page, or `omaf settings <vm>` (handed to the VM at once while it runs). By hand, from the Mac's Terminal:
`omaf ssh <vm> github-runner-setup https://github.com/<owner>/<repo>`, then paste the token.

From then on the runners start with the VM. Labels: `self-hosted`, `macOS` or `Linux`, `ARM64`, `omaflake` (more
with `--labels`, by hand); a workflow picks one with `runs-on: [self-hosted, macOS]` or `[self-hosted, Linux]`.
`github-runner-remove` unregisters the one registered by hand with a removal token. Jobs run code in the VM with its
user's rights: give the runner only to repositories whose workflows you trust – on a public repository require
approval for outside contributors, and keep it out of `pull_request_target` workflows.

## Modules

| NixOS | |
|---|---|
| `hyprland` | the desktop: Hyprland, Waybar, Fuzzel, Mako, PipeWire, the window following the VM's size |
| `shell` | zsh, Starship, ripgrep, fd, bat, eza, fzf, jq, btop, fastfetch |
| `wezterm` | the terminal |
| `zellij` | the multiplexer with keys that leave the editor's alone (Ctrl+g unlocks) |
| `neovim` | Neovim, preconfigured; the default editor |
| `emacs` | Emacs (pure GTK), preconfigured; the default editor |
| `zathura` | the PDF viewer |
| `latex` | TeX Live (full), texlab; vimtex with Neovim, SyncTeX with zathura |
| `typst` | Typst, tinymist; a live PDF with Neovim |
| `python-data` | numpy, pandas, matplotlib, JupyterLab |
| `pandoc` | pandoc |
| `docker` | the Docker engine with Compose; other VMs of its networks use it on port 2375; starts after the volumes |
| `github-runner` | GitHub's self-hosted Actions runner as a user service; `github-runner-setup` registers it |
| `docker-client` | the docker command, Compose and Buildx for another VM's engine (`DOCKER_HOST=tcp://127.0.0.1:2375` with the port forwarded) |
| `uflosc-machine` | makes the VM a machine of a [uflosc](https://github.com/uflosc/uflosc) cloud: `uflosc-agent` as a user service; the VM's settings ask for the invite |
| `omaflake-dev` | omaflake itself, the omaflake Test app, debug tools (for developing omaflake) |
| `keepassxc` | KeePassXC, the password manager |
| `vlc` | the VLC media player |
| `claude-code` | Anthropic's Claude Code (`claude`), from Nix (not free software) |
| `google-drive` | your Google Drive as ~/GoogleDrive through rclone; `google-drive-setup` signs in once |

| macOS | |
|---|---|
| `desktop` | a minimal Dock, Finder, the look's appearance, no widgets, a quiet menu bar, a private Safari |
| `shell` | git, Neovim, ripgrep, fd, jq, htop |
| `wezterm`, `zellij`, `neovim` | the terminal, the multiplexer, the editor with the look |
| `latex`, `typst` | TeX Live and Typst; vimtex with Neovim, LaTeX Workshop and Tinymist with VS Code |
| `vscode` | VS Code with LTeX+, GitLens, Nix IDE (not free software) |
| `homebrew`, `pandoc`, `lazygit` | one thing each |
| `xcode` | Xcode 27.3, copied to Applications, selected and ready (not free software; download it yourself once) |
| `github-runner` | GitHub's self-hosted Actions runner, started in the user's session; `github-runner-setup` registers it |
| `microsoft-365` | Microsoft's suite installer with Teams and OneDrive, Microsoft AutoUpdate on (a switch turns it off); optional e-mail and tenant ID as sign-in hints (not free software; about 3.3 GB downloaded at the build) |
| `docker-client` | as on NixOS (OPEN: ports of other VMs in macOS VMs, omaflake plan B193 – use the Docker VM's address meanwhile) |
| `uflosc-machine` | as on NixOS, started in the user's session |
| `omaflake-dev` | the omaflake Test app and tools |
| `keepassxc` | KeePassXC, the password manager, from Nix |
| `vlc` | the VLC media player, VideoLAN's release |
| `claude-desktop` | Anthropic's Claude app (not free software) |
| `claude-code` | Anthropic's Claude Code (`claude`), from Nix (not free software) |
| `google-drive` | Google Drive for desktop, the release current at the build, checked to be signed by Google (not free software) |
| `steinberg` | Steinberg's Download Assistant, from which Cubase, Dorico and the rest are installed with a Steinberg ID (not free software) |

Key bindings: `omaflake/default` – omaflake's keys (Super or Ctrl first; Zellij unlocks with Ctrl+g; Neovim's leader
is Space).

## Looks

| Look | |
|---|---|
| `omaflake/omaflake` | omaflake's own – black and high contrast, red and cyan as fine accents |
| `omaflake/catppuccin` | Catppuccin Mocha – soothing pastel on a dark base |
| `omaflake/rose-pine-dawn` | Rosé Pine Dawn – light and mild: cream, rose, iris and gold |
| `omaflake/vanilla` | every program in its own colours (`plain = true`) |

No look is built into omaflake: every one is installed from here and can be removed. omaflake's Doctor recommends
`omaflake/omaflake` and `omaflake/catppuccin` when none is installed (plan B140, B141).

## How omaflake uses `catalog.json`

`catalog.json` (schema `catalog/v5`) lists every recipe (what it is made of, its requirements and how a VM runs),
module (version, capabilities, actions), key binding set, look (title, appearance, main colours for a preview) and the
capabilities, each with its files' sizes and SHA-256 and a content hash. omaflake

1. fetches `catalog.json` from the source's URL – only when you open or refresh the Recipes, Modules or Looks tab,
   never in the background;
2. searches and filters it locally;
3. downloads an entry's files next to `catalog.json` (`<url>/<path>/<file>`) and checks every SHA-256 before it keeps
   them; installing a recipe brings the modules, key bindings and look it is made of that are not there yet, from the
   first source that has each in a version the recipe allows (this catalog last);
4. compares an installed entry's content hash with the catalog's to offer updates.

A public source needs no GitHub API, so it works from any static web server. A private GitHub repository works too:
omaflake reads it over the GitHub API with a fine-grained token (Contents: Read-only), which it checks when you add
the source and keeps in your Keychain. A **local folder** (a checkout of this repository, or any folder laid out like
it) needs no `catalog.json`: omaflake uses its recipes and modules as they are on disk, so a change is built the next
time – that is how they are written and tested. omaflake's spec §11.3 describes sources, installing and updates.

## Checking

```sh
python3 tools/catalog.py           # check everything, write catalog.json
python3 tools/catalog.py --check   # check, and fail if catalog.json is not up to date (CI does this)
```

It needs Python 3.11 or newer; the Python that comes with macOS is older – `nix run nixpkgs#python3 -- tools/catalog.py`.

## License

The repository is MIT licensed (LICENSE). Each recipe, module, key binding set and look states its own license; the
allowed ones are in `source.toml`.
