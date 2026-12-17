# An omaflake catalog

Your own recipes for [omaflake](https://github.com/omaflake/omaflake): a catalog is a repository with a `catalog.json`
and the recipes (and, if you like, modules, key bindings and looks) next to it. Recipes here may use everything of the
official catalog ([omaflake/catalog](https://github.com/omaflake/catalog)) – omaflake falls back to it for every
module, look and key binding set this catalog does not have.

## Start

On your computer:

```
omaf catalog init my-catalog --author <you>
```

writes this catalog with your name in it – the folder `template/` of omaflake/catalog, with the catalog's
`tools/catalog.py`, `capabilities.toml` and `tags.toml`. Without omaf: copy that folder and those three files
yourself, rename `recipes/example` to your name, and set `author` in the recipe and `AUTHORS` in
`.github/workflows/sign.yml`. Then:

1. `source.toml`: your catalog's `name`, `description` and `homepage`.
2. Your recipes: `recipes/<you>/<platform>/<name>/recipe.toml` – start from the example `nixos/hello`. The fields:
   omaflake/catalog's [CONTRIBUTING.md](https://github.com/omaflake/catalog/blob/main/CONTRIBUTING.md).
3. `python3 tools/catalog.py` checks everything and writes `catalog.json` (Python 3.11 or newer; without one:
   `nix run nixpkgs#python3 -- tools/catalog.py`). Commit `catalog.json` with your changes.
4. On GitHub: a new, empty repository; push this folder to it ("Good to know" below has two snags).
5. In omaflake: Settings → Sources → Add, or `omaf sources add https://github.com/<you>/<repository>`. While you work,
   add the local folder instead – omaflake then builds the recipes as they are on disk.

## Signatures

Signed recipes show as **verified** in omaflake; unsigned ones as unverified (they still build). omaflake learns an
author's key from the first valid signature it sees, so use one key for good – and keep it safe.

1. `omaf catalog keygen <you>` makes an Ed25519 key just for signing (in `~/.ssh/`) and says what comes next.
2. On GitHub: Settings → Environments → New environment `catalog-signing`, with the secret `SIGNING_KEY` – the private
   key file's content.
3. Every push to main then runs the workflow `sign`: it signs the entries of the authors in its `AUTHORS` and commits
   the `.sig` files and `catalog.json`. By hand instead: `python3 tools/catalog.py sign <key file> <you>`, then
   `python3 tools/catalog.py`.

Put the public key in this README, so people can compare it with what omaflake shows (`omaf authors list`).

## Keeping the tool current

`tools/catalog.py` and `capabilities.toml` are copies from omaflake/catalog. The workflow `update-tools` fetches them
every week, checks this catalog with them and commits them when they changed. Delete it to keep your copies as they
are.

## Good to know

- A GitHub repository may use SHA-256 object IDs (chosen when it is made). A clone made with plain `git init` uses
  SHA-1 and cannot push there ("does not support this repository's hash algorithm"): clone the repository, or
  `git init --object-format=sha256`.
- Workflows can only be pushed with a token that may change workflows (the `workflow` scope, or Workflows: Read and
  write for a fine-grained token).
- Modules are Nix code that runs on the computer that builds: people add your catalog only when they trust it.

Licence: MIT.
