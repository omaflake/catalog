# CLAUDE.md – project rules for Claude Code

## Context

`omaflake/catalog`: the official catalog of omaflake – recipes, modules, key bindings and looks (plan B140, B142; it
replaces the former `omaflake/recipes`, deleted 2026-11-27) – and the template for other sources. omaflake itself (app, CLI, guest modules, the image flake
that builds images and turns looks into configuration) lives in `omaflake/omaflake`, checked out next to this one as
`../omaflake`; its design for sources is `../omaflake/docs/spec.md` §11.3, the catalog decision plan B140.

## Working rules

- **Language:** everything in this repository is English. Talk to the maintainer in German.
- **Public from day one:** no personal data in tracked files (names, home paths, host names, keys).
- **The format is an interface.** `catalog.json` (`$schema` catalog/v5), the folder layouts
  `recipes/<author>/<platform>/<name>/`, `modules/<author>/<platform>/<name>/`, `keymaps/<author>/<name>/` and
  `looks/<author>/<name>/`, the fields of `recipe.toml` (recipe/v2), `module.toml` (module/v2–v5; v5 – the field type `github-runners`, omaflake 0.9.4), `keymap.toml`
  (keymap/v2), `look.toml` (look/v1) and `capabilities.toml`, and the module arguments (`omaflake.keys`, `bindings`, `modes`, `has`, …) are
  what omaflake and its image flake read; the JSON Schemas live in omaflake's
  `docs/schema/`. Change them only together with omaflake, and raise the version in `tools/catalog.py` for changes an
  older omaflake would misread.
- **After every change:** `python3 tools/catalog.py` (or `nix run nixpkgs#python3 -- tools/catalog.py`) and commit
  `catalog.json` with the change; `--check` must pass.
- **Recipes, key bindings and looks are data, modules are code.** A recipe is recipe.toml only; Nix goes in a module.
  `tools/catalog.py` checks every field, references and versions, capabilities (warnings), overlapping keys and the
  key rule (errors). omaflake's own look is generated in omaflake/omaflake (`brand/tokens.py`, copied here).
- **Signatures (omaflake plan B211):** `<folder>.sig` beside an entry's folder is its author's signature
  (`tools/catalog.py sign`); every run checks it against the content and copies valid ones into catalog.json – from
  catalog v6 on. `WRITE_V6` is True since omaflake 0.9.4 (the first that reads catalog v6) was released; 0.9.3 and
  older refuse v6 – their users update omaflake. After a change to a signed entry, its author signs again (a stale `.sig` is only a warning).
- **The template (omaflake plan B216):** `template/` is what `omaf catalog init` copies for a new catalog, with this
  repository's `tools/catalog.py`, `capabilities.toml` and `tags.toml` beside it – never copies of them in
  `template/`. Its `.github/workflows/` are the new catalog's and do not run here; the workflow `check` runs the tool
  on the template put together.
- **Versions:** raise a module's, key binding set's or look's `version` with every change.
- **Testing:** omaflake's own entries are under `*/omaflake/`. A change is tested in omaflake with this checkout as a
  local source (`omaf recipes show`, a build; CONTRIBUTING.md, "Testing"); omaflake's image flake is checked with
  `nix flake check "path:<omaflake>/nix" --override-input omaflake-catalog "path:$PWD"`.
- **Never delete (your own actions):** move files to `_to_delete/` (git-ignored) instead.
- **Verified before claimed:** mark what is not verified as `OPEN`.
