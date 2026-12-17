# Your own catalog

omaflake reads recipes, modules, key bindings and looks from **sources**. A source is a URL where a `catalog.json`
lives, with their folders next to it – nothing more. A source may offer any of them. This repository is the default
source; you can add others in omaflake's settings
(Settings → Sources) and switch each one on or off. Use your own source for recipes your team shares, for
recipes you do not want to publish, or to run a curated catalog of your own.

Entries from other sources are **not reviewed by the omaflake team**. Their modules' Nix code runs on your computer when
you build – add only sources you trust. omaflake marks recipes as official only when they are by `omaflake` *and* come
from this repository; an author name alone is not enough.

## Option 1: fork this repository

You get everything: the official recipes, the checks, the CI and the pull request checklist.

1. Fork `omaflake/catalog` on GitHub.
2. Edit `source.toml`: your source's `name`, `description` and `homepage`, and the `licenses` you accept.
3. Add recipes under `recipes/<author>/<platform>/<name>/`, modules under `modules/<author>/<platform>/<name>/`, key
   bindings under `keymaps/<author>/<name>/` and looks under `looks/<author>/<name>/` (CONTRIBUTING.md) – remove the
   ones you do not want. A recipe may use the official modules without copying them: omaflake falls back to the
   official catalog for a reference your source does not have.
4. Run `python3 tools/catalog.py`, commit `catalog.json` with your changes, push.
5. In omaflake, add the source – Settings → Sources, or `omaf sources add https://github.com/<you>/catalog`
   (another branch: `…/tree/<branch>`, or `--branch`).

To pick up new official recipes, use GitHub's "Sync fork" (or `git pull upstream main`) and run the tool again. If
you keep the official recipes in your fork, omaflake shows them from your source without the official mark – the
copy in this repository keeps it.

## Option 2: a repository of your own

Start from the template in this repository, the folder [`template/`](template/):

```
omaf catalog init my-catalog --author <you>
```

writes it into a new folder with your name in it, together with this repository's `tools/catalog.py`,
`capabilities.toml` and `tags.toml`: `source.toml`, an example recipe on the official modules, and the workflows
`check`, `sign` and `update-tools` (it keeps `tools/catalog.py` and `capabilities.toml` as they are here). Without
omaf, copy that folder and those three files yourself. Then run `python3 tools/catalog.py`, commit, push to a new,
empty repository and add it as above (on another host: the HTTPS URL of your `catalog.json`). The template's
README says the rest.

Two things to know: GitHub may make a repository with SHA-256 object IDs – a clone made with plain `git init` (SHA-1)
cannot push there, so clone it or use `git init --object-format=sha256`; and a token can push workflows only with
the `workflow` scope (Workflows: Read and write).

## Signatures

Signed entries show as verified in omaflake (plan B211). `omaf catalog keygen <you>` makes an Ed25519 key just for
signing; with its private part as the secret `SIGNING_KEY` of the environment `catalog-signing`, the template's
workflow `sign` signs your entries after every push. By hand: `python3 tools/catalog.py sign <key file> <you>`, then
`python3 tools/catalog.py`. omaflake learns an author's key from the first valid signature it sees – keep the key.

## Hosting elsewhere

omaflake fetches `catalog.json` and then each recipe file at `<folder of catalog.json>/<path>/<file>`, and checks
every file's SHA-256 against the catalog. Any HTTPS server that serves the files as they are in the repository works:
GitHub Pages, Codeberg, GitLab, your own web server or bucket. Only HTTPS URLs are accepted.

## Testing with a local folder

A source can also be a local folder – a checkout of your repository. omaflake uses its recipes as they are on
disk (no `catalog.json` needed), so a change is built the next time. That is the quickest way to try a recipe before
you push or open a pull request.

## Private sources

A private GitHub repository works as a source: in Settings → Sources tick "Private repository" and enter a
fine-grained token that has **Contents: Read-only** on that repository (nothing else). omaflake checks it against the
repository and the catalog before it keeps the source, stores it in your Keychain (never in a file) and reads the
repository over the GitHub API with it. On the command line: `omaf sources add https://github.com/<you>/catalog
--private` reads the token from stdin. Other private hosts: OPEN – use a local clone meanwhile.

## Status

omaflake reads recipe sources since plan B107 (its spec §11.3). The format here – `catalog.json` (`catalog/v5`), the folder
layouts, `recipe.toml` (`recipe/v2`), `module.toml` (`module/v2`), `keymap.toml` (`keymap/v2`) and `look.toml`
(`look/v1`; schemas on omaflake.dev/schema) – is what it reads (looks install since omaflake 0.6.0); before omaflake
1.0 it can still change.
