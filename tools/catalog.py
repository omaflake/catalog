#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check every recipe, module, key binding set and look in this repository and write catalog.json – the one file
omaflake reads to browse it.

  python3 tools/catalog.py           # check, then write catalog.json
  python3 tools/catalog.py --check   # check, and fail if catalog.json is not up to date (CI)
  python3 tools/catalog.py sign <key> <author> …   # sign the author's entries (writes <folder>.sig beside each)

Needs Python 3.11 or newer (tomllib) and nothing else, so forks and own catalogs can run it anywhere. Without a
recent Python: `nix run nixpkgs#python3 -- tools/catalog.py`. Errors fail the run; warnings are for the reviewers.
The output has no timestamps or commit hashes, so it only changes when something in here changes.
"""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RECIPES = ROOT / "recipes"
MODULES = ROOT / "modules"
KEYMAPS = ROOT / "keymaps"
LOOKS = ROOT / "looks"
CATALOG = ROOT / "catalog.json"
# The JSON Schemas (omaflake/omaflake docs/schema/, published on omaflake.dev): what this catalog is, and what each
# file names in "$schema" – as omaflake's image flake reads it
SCHEMA = "https://omaflake.dev/schema/catalog/v5.json"      # v2: systems; v3: looks; v4: modules, key bindings, recipe v2;
#                                                             v5: module v2 and keymap v2 (modes, after, does)
# v6 (omaflake 0.9.4, plan B211): v5 and an optional author's `signature` per entry. Older omaflakes refuse v6, so
# this catalog writes v5 – without the signatures – until an omaflake that reads v6 is released; then set it True.
# `--v6` writes v6 anyway (to test with a local source).
WRITE_V6 = False
SCHEMA_V6 = "https://omaflake.dev/schema/catalog/v6.json"
# What a signature is made in and over (omaflake's crates/omaflake-core/src/signing.rs `message` – the same text)
SIGNATURE_NAMESPACE = "omaflake"
MAX_SIGNATURE = 4096
RECIPE_SCHEMA = "https://omaflake.dev/schema/recipe/v2.json"
MODULE_SCHEMA = "https://omaflake.dev/schema/module/v2.json"
# module/v3 (omaflake 0.8.3, plan B198): v2 and `[[files]]` – only modules that need files use it, so older omaflakes
# keep reading every other module
MODULE_SCHEMA_V3 = "https://omaflake.dev/schema/module/v3.json"
# module/v4 (omaflake 0.9.0, plan B206): v2 and `[[fields]]` and `[setup]` – what a module asks for: at the build (built
# into the image; v3's `[[files]]` are file fields of the build) or for a VM (handed to a command in the guest); only
# modules that ask for something use it
MODULE_SCHEMA_V4 = "https://omaflake.dev/schema/module/v4.json"
# module/v5 (omaflake 0.9.4, plan B212): v4 and the field type `github-runners` – rows of organisation, runner group and
# count; omaflake mints each organisation's registration token on the host. Only modules with such a field use it
MODULE_SCHEMA_V5 = "https://omaflake.dev/schema/module/v5.json"
FIELD_NAME = re.compile(r"[a-z][a-z0-9_]{0,31}")
FIELD_TYPES = ("text", "secret", "file", "choice", "number", "switch")
FIELD_WHENS = ("build", "create", "always")
COMMAND_NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._+-]{0,63}")
SRI_SHA256 = re.compile(r"sha256-[A-Za-z0-9+/]{43}=")
KEYMAP_SCHEMA = "https://omaflake.dev/schema/keymap/v2.json"
LOOK_SCHEMA = "https://omaflake.dev/schema/look/v1.json"

PLATFORMS = ("nixos", "macos")
# What a recipe of each platform can be built for (Nix system names)
SYSTEMS = {"nixos": ("aarch64-linux", "x86_64-linux"), "macos": ("aarch64-darwin",)}
NAME = re.compile(r"[a-z0-9][a-z0-9-]*")
TAG = re.compile(r"[a-z0-9][a-z0-9+.-]*")
# A reference to a module, look or key binding set: <author>/<name> (a module's platform is the recipe's)
REF = re.compile(r"([a-z0-9][a-z0-9-]*)/([a-z0-9][a-z0-9-]*)")
VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")

# recipe.toml (v2): data only – what is in it, how it looks, which keys, what a VM needs and how it runs
RECIPE_KEYS = {"$schema", "author", "license", "description", "tags", "lab", "homepage", "platform", "systems",
               "modules", "look", "keymaps", "requirements", "vm", "locales"}
REQUIRED = ("$schema", "author", "license", "description", "tags", "platform", "systems", "modules", "requirements", "vm")
REQUIREMENTS = ("cpus", "memory_gb", "disk_gb")
VM_CHOICES = {"network": ("shared", "isolated", "none"), "display": ("none", "window", "gpu")}
VM_BOOLS = ("share", "ephemeral", "audio", "microphone", "clipboard", "camera")
VM_REQUIRED = ("network", "share", "ephemeral")
LANGUAGE = re.compile(r"[a-z]{2,3}")

MAX_FILE = 1024 * 1024           # per file
MAX_FOLDER = 5 * 1024 * 1024     # per module, recipe or look folder
# Files a module never contains: its own flake (a module is a module on omaflake's flake), keys, secrets
FORBIDDEN = re.compile(r"(^|/)(flake\.nix|flake\.lock|\.env|id_[a-z0-9]+|.*\.(pem|key|p12))$|(^|/)local/")
# Worth a reviewer's look, not an error
LINT = [
    (re.compile(r"builtins\.(fetchTarball|fetchGit|fetchurl)\b"), "builtins fetcher – pin it with a hash"),
    (re.compile(r"builtins\.getEnv\b"), "reads the environment of the Mac it is evaluated on"),
    (re.compile(r"(curl|wget)[^\n|]*\|\s*(ba|z)?sh\b"), "downloads and runs a script"),
    (re.compile(r"omaflake-agent|clipboard-agent|camera-agent"), "touches omaflake's guest agents"),
    (re.compile(r"allowUnfree|allowInsecure"), "allows unfree or insecure packages"),
]


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_toml(path: Path, errors: list[str]) -> dict:
    try:
        return tomllib.loads(path.read_text(encoding="utf-8"))
    except (tomllib.TOMLDecodeError, UnicodeDecodeError) as e:
        errors.append(f"{path.relative_to(ROOT)}: {e}")
        return {}


def version_of(text) -> tuple[int, ...] | None:
    m = VERSION.fullmatch(text) if isinstance(text, str) else None
    return tuple(int(x) for x in m.groups()) if m else None


def reference(value, what: str, where, errors: list[str]) -> dict | None:
    """A reference as written – "author/name" or { id, version | min | max } – as {id, version?, min?, max?}"""
    ref = {"id": value} if isinstance(value, str) else dict(value) if isinstance(value, dict) else None
    if ref is None or not isinstance(ref.get("id"), str) or not REF.fullmatch(ref["id"]):
        errors.append(f"{where}: {what} {value!r} – write \"<author>/<name>\" or {{ id = \"<author>/<name>\", min = \"1.0.0\" }}")
        return None
    extra = set(ref) - {"id", "version", "min", "max"}
    if extra:
        errors.append(f"{where}: {what} {ref['id']} has no {', '.join(sorted(extra))} (id, version, min, max)")
    if "version" in ref and ("min" in ref or "max" in ref):
        errors.append(f"{where}: {what} {ref['id']}: an exact version or a minimum and/or maximum, not both")
    for k in ("version", "min", "max"):
        if k in ref and version_of(ref[k]) is None:
            errors.append(f"{where}: {what} {ref['id']}: {k} is a version like \"1.2.0\"")
    if "min" in ref and "max" in ref and version_of(ref["min"]) and version_of(ref["max"]) \
            and version_of(ref["min"]) > version_of(ref["max"]):
        errors.append(f"{where}: {what} {ref['id']}: min is above max")
    return ref


def satisfies(version: str, ref: dict) -> bool:
    v = version_of(version)
    if v is None:
        return False
    if "version" in ref:
        return v == version_of(ref["version"])
    return (("min" not in ref or v >= version_of(ref["min"])) and ("max" not in ref or v <= version_of(ref["max"])))


# What no title or description has: control characters (newline, tab, escape, …; C0, DEL, C1), the Unicode line and
# paragraph separators and the bidirectional controls. Texts end up in comments and strings of configuration files and
# in terminals – omaflake's image flake refuses them too (nix/lib/validate.nix).
CONTROL = re.compile("[\x00-\x1f\x7f-\x9f\u2028\u2029\u202a-\u202e\u2066-\u2069]")


def is_text(value) -> bool:
    """One line of text: a string without control characters"""
    return isinstance(value, str) and not CONTROL.search(value)


def check_texts(where, data: dict, errors: list[str], what: str = "") -> None:
    """Every title and description (also title_de, description_de, …) is one line of text"""
    for key, value in data.items():
        if (key in ("title", "description") or key.startswith(("title_", "description_"))) and not is_text(value):
            errors.append(f"{where}: {what}{key} is one line of text – no line breaks, tabs or other control characters")


def table_of(where, data: dict, key: str, errors: list[str]) -> dict:
    """data[key] when it is a table (none: an empty one); anything else is an error"""
    value = data.get(key, {})
    if isinstance(value, dict):
        return value
    errors.append(f"{where}: {key} is a table")
    return {}


def common(where, data: dict, schema: str, tags: set[str] | None, licenses: list[str], errors: list[str],
           author: str, what: str) -> None:
    """What every module, key binding set and look has: $schema, author, license, title/description, tags"""
    if data.get("$schema") != schema:
        errors.append(f"{where}: {what} needs \"$schema\" = \"{schema}\"")
    if data.get("author") != author:
        errors.append(f"{where}: author = \"{data.get('author')}\" in {what}, but the folder says {author}")
    if licenses and data.get("license") not in licenses:
        errors.append(f"{where}: license \"{data.get('license')}\" is not one of source.toml's licenses")
    if not isinstance(data.get("description", ""), str) or not data.get("description", "").strip():
        errors.append(f"{where}: description is a sentence in English")
    check_texts(where, data, errors)
    if tags is not None:
        given = data.get("tags", [])
        if not isinstance(given, list):
            errors.append(f"{where}: tags is a list")
            given = []
        for tag in given:
            if not isinstance(tag, str) or not TAG.fullmatch(tag):
                errors.append(f"{where}: tag {tag!r} – lowercase letters, digits and -")
            elif tag not in tags:
                errors.append(f"{where}: tag \"{tag}\" is not in tags.toml – add it there in the same pull request")


# ---------- Keys (module.toml's actions, keymap.toml) ----------
# A key is a chord – modifiers and a key joined by "+" ("Super+Shift+Return", "Ctrl+g") – or, for editors, a sequence
# of chords separated by spaces ("Space f f"). Digit and Arrow stand for 1–9 and the four arrows.
MODIFIERS = ("Super", "Ctrl", "Alt", "Shift")
NAMED = {"Return", "Space", "Escape", "Tab", "Backspace", "Left", "Right", "Up", "Down", "PageUp", "PageDown", "Plus",
         "Digit", "Arrow"} \
    | {f"F{i}" for i in range(1, 13)}
# A key that is its own name: a lowercase letter, a digit or one of - = [ ] ; , . / – nothing that means something
# inside a quoted string of the programs' configurations (no quotes, backslash, backtick, blanks, control characters).
# The same as omaflake's image flake takes (nix/lib/validate.nix – it refuses any other key when it builds).
SINGLE = re.compile(r"[a-z0-9=;,./\[\]-]")


def parse_key(key) -> list[tuple[frozenset, str]] | None:
    """A key's chords, None when it is not one. Chords are separated by one space, nothing before or after."""
    if not isinstance(key, str) or not key:
        return None
    out = []
    for chord in key.split(" "):
        parts = chord.split("+")
        mods, name = parts[:-1], parts[-1]
        if any(m not in MODIFIERS for m in mods) or len(set(mods)) != len(mods):
            return None
        if name not in NAMED and not SINGLE.fullmatch(name):
            return None
        out.append((frozenset(mods), name))
    return out


def expand(seq: list[tuple[frozenset, str]]) -> list[tuple]:
    """Every concrete sequence a key stands for (Digit → 1–9, Arrow → the arrows)"""
    result = [()]
    for mods, name in seq:
        names = [str(i) for i in range(1, 10)] if name == "Digit" else ["Left", "Right", "Up", "Down"] if name == "Arrow" else [name]
        result = [r + ((mods, n),) for r in result for n in names]
    return result


def as_list(value) -> list[str] | None:
    """One key or mode as a string, several as a list (module/v2, keymap/v2)"""
    if isinstance(value, str):
        return [value]
    if isinstance(value, list) and value and all(isinstance(v, str) for v in value):
        return value
    return None


def check_modes(where, modes, errors: list[str]) -> None:
    if not isinstance(modes, dict):
        errors.append(f"{where}: [modes.<name>] tables")
        return
    for name, m in modes.items():
        if not NAME.fullmatch(name) or not isinstance(m, dict):
            errors.append(f"{where}: mode {name!r} – lowercase letters, digits and -, a table")
            continue
        extra = set(m) - {"title", "title_de", "start"}
        if extra:
            errors.append(f"{where}: mode {name} has no {', '.join(sorted(extra))}")
        if not isinstance(m.get("title"), str) or not m["title"].strip():
            errors.append(f"{where}: mode {name} needs a title")
        check_texts(where, m, errors, f"mode {name}: ")
        if "start" in m and not isinstance(m["start"], bool):
            errors.append(f"{where}: mode {name}: start is true or false")
    if modes and sum(1 for m in modes.values() if isinstance(m, dict) and m.get("start")) != 1:
        errors.append(f"{where}: one mode has start = true – the one the program starts in")


def check_actions(where, actions, modes: dict, errors: list[str]) -> None:
    if not isinstance(actions, dict):
        errors.append(f"{where}: [actions.<name>] tables")
        return
    for name, a in actions.items():
        if not NAME.fullmatch(name) or not isinstance(a, dict):
            errors.append(f"{where}: action {name!r} – lowercase letters, digits and -, a table")
            continue
        extra = set(a) - {"title", "title_de", "key", "mode", "after", "does", "own", "desktop", "context"}
        if extra:
            errors.append(f"{where}: action {name} has no {', '.join(sorted(extra))}")
        if not isinstance(a.get("title"), str) or not a["title"].strip():
            errors.append(f"{where}: action {name} needs a title")
        check_texts(where, a, errors, f"action {name}: ")
        keys = as_list(a.get("key"))
        if keys is None or any(parse_key(k) is None for k in keys):
            errors.append(f"{where}: action {name}: key {a.get('key')!r} – e.g. \"Super+Shift+Return\", \"Ctrl+g\", \"Space f f\", or a list")
        for field in ("mode", "after"):
            if field not in a:
                continue
            names = as_list(a[field]) if field == "mode" else [a[field]] if isinstance(a[field], str) else None
            if names is None or any(not NAME.fullmatch(n) for n in names):
                errors.append(f"{where}: action {name}: {field} is a mode's name" + (" or a list" if field == "mode" else ""))
            elif modes and any(n not in modes for n in names):
                errors.append(f"{where}: action {name}: {field} names a mode not in [modes]")
        if "does" in a and (not isinstance(a["does"], str) or not a["does"].strip()):
            errors.append(f"{where}: action {name}: does is the program's command")
        for field in ("own", "desktop"):
            if field in a and not isinstance(a[field], bool):
                errors.append(f"{where}: action {name}: {field} is true or false")
        if "context" in a and (not isinstance(a["context"], str) or not REF.fullmatch(a["context"])):
            errors.append(f"{where}: action {name}: context is a module, \"<author>/<name>\"")


def entry_of(value) -> dict | None:
    """A key binding set's entry: a key, several keys, or a table with key and/or after (keymap/v2)"""
    if isinstance(value, dict):
        if not value or set(value) - {"key", "after"}:
            return None
        keys = as_list(value["key"]) if "key" in value else []
        if keys is None or ("after" in value and not (isinstance(value["after"], str) and NAME.fullmatch(value["after"]))):
            return None
        return {"key": keys, "after": value.get("after")}
    keys = as_list(value)
    return {"key": keys, "after": None} if keys is not None else None


def overlaps(bindings: list[dict], modules: dict[str, dict]) -> list[str]:
    """Key bindings of one recipe that can be active at once and collide (the same key, or one a prefix of the other).
    Active at once: the same context and mode; a desktop-wide one with any binding without a mode; a program's binding
    without a mode with one of a program that runs inside it (`runs_in` names a capability the outer one provides)."""
    def provides(ref):
        return set(modules.get(ref, {}).get("provides", []))

    def runs_in(ref):
        return set(modules.get(ref, {}).get("runs_in", []))

    def together(a, b) -> bool:
        if a["modes"] or b["modes"]:
            return a["context"] == b["context"] and bool(set(a["modes"]) & set(b["modes"]))
        if a["context"] == b["context"] or "desktop" in (a["context"], b["context"]):
            return True
        return bool(provides(a["context"]) & runs_in(b["context"])) or bool(provides(b["context"]) & runs_in(a["context"]))

    found = []
    for i, a in enumerate(bindings):
        for b in bindings[i + 1:]:
            if not together(a, b):
                continue
            hit = next(((x, y) for x in a["keys"] for y in b["keys"]
                        if x[:len(y)] == y or y[:len(x)] == x), None)
            if hit:
                found.append(f"{a['module']} {a['action']} ({a['key']}) and {b['module']} {b['action']} ({b['key']})")
    return found


def key_rule(binding: dict, modules: dict[str, dict]) -> str | None:
    """omaflake's key rule: without a mode a key starts with Super or Ctrl – except an editor's own keys"""
    if binding["modes"] or binding["own"] or modules.get(binding["context"], {}).get("own_keys"):
        return None
    for key in binding["key"].split(" / "):
        seq = parse_key(key) or []
        if len(seq) != 1 or not ({"Super", "Ctrl"} & seq[0][0]):
            return f"{binding['module']} {binding['action']} ({key}): without a mode a key starts with Super or Ctrl"
    return None


def bindings_of(platform: str, refs: list[str], keymaps: list[dict], modules: dict[str, dict]) -> list[dict]:
    """A recipe's key bindings: each module's defaults, then its key binding sets in order (a later one wins; never
    for a program's own keys)"""
    out = []
    for ref in refs:
        m = modules.get(f"{platform}:{ref}")
        if not m:
            continue
        for action, a in m.get("actions", {}).items():
            keys = as_list(a.get("key")) or []
            for km in keymaps:
                of_module = km["keys"].get(ref) if isinstance(km.get("keys"), dict) else None
                e = entry_of(of_module.get(action)) if isinstance(of_module, dict) and not a.get("own") else None
                if e and e["key"]:
                    keys = e["key"]
            seqs = [parse_key(k) for k in keys]
            if not keys or any(q is None for q in seqs):
                continue
            context = "desktop" if a.get("desktop") or m.get("desktop") else a.get("context", ref)
            out.append({"module": ref, "action": action, "key": " / ".join(keys),
                        "keys": [x for q in seqs for x in expand(q)], "modes": as_list(a.get("mode")) or [],
                        "own": a.get("own", False), "context": context})
    return out


# A name the Nix store takes (not starting with a dot)
STORE_NAME = re.compile(r"[A-Za-z0-9+_?=-][A-Za-z0-9+._?=-]{0,210}")
SEARCH_ROOTS = ("~/Downloads", "~/Desktop", "~/Applications", "/Applications")


def search_folder(folder: str) -> bool:
    """A folder a module may have searched for the files it needs: one of SEARCH_ROOTS or a folder below"""
    for root in SEARCH_ROOTS:
        if folder == root:
            return True
        if folder.startswith(root + "/"):
            parts = folder[len(root) + 1:].split("/")
            return all(p and p not in (".", "..") and "\\" not in p and not CONTROL.search(p) for p in parts)
    return False


def check_files(where, files, errors: list[str]) -> None:
    """module/v3's [[files]] (plan B198): files the module needs to be built, which nobody may pass on"""
    if not isinstance(files, list):
        errors.append(f"{where}: files is a list of [[files]] tables")
        return
    for i, f in enumerate(files):
        at = f"{where}: files[{i}]"
        if not isinstance(f, dict):
            errors.append(f"{at} is a table")
            continue
        extra = set(f) - {"name", "hash", "mode", "title", "from", "search", "url"}
        for key in sorted(extra):
            errors.append(f"{at} has no {key}")
        if not isinstance(f.get("name"), str) or not STORE_NAME.fullmatch(f["name"]):
            errors.append(f"{at}: name is the requireFile's name (\"Xcode.app\"): letters, digits and +-._?=")
        if not isinstance(f.get("hash"), str) or not SRI_SHA256.fullmatch(f["hash"]):
            errors.append(f"{at}: hash is the requireFile's sha256 in SRI form (sha256-…=)")
        if f.get("mode", "recursive") not in ("recursive", "flat"):
            errors.append(f"{at}: mode is recursive or flat")
        for key in ("from", "search"):
            if not isinstance(f.get(key, []), list) or not all(isinstance(x, str) and x for x in f.get(key, [])):
                errors.append(f"{at}: {key} is a list of names")
        # A module names what to look for, not where on the user's computer to reach (omaflake refuses the same):
        # plain file names, in the folders downloads and apps are in
        for name in f.get("from", []) if isinstance(f.get("from", []), list) else []:
            if isinstance(name, str) and ("/" in name or "\\" in name or name in (".", "..") or CONTROL.search(name)):
                errors.append(f"{at}: from \"{name}\" is a plain file name")
        for folder in f.get("search", []) if isinstance(f.get("search", []), list) else []:
            if isinstance(folder, str) and not search_folder(folder):
                errors.append(f"{at}: search \"{folder}\" is ~/Downloads, ~/Desktop, ~/Applications, /Applications "
                              "or a folder in one of them")
        if not f.get("from") or not f.get("search"):
            errors.append(f"{at}: from and search say what to look for where (omaflake finds it by itself then)")
        if "url" in f and not (isinstance(f["url"], str) and f["url"].startswith("https://")):
            errors.append(f"{at}: url is an https:// address")


def check_value(f: dict) -> str | None:
    """A field's default as omaflake's ModuleField::check takes it (None: fine)"""
    d, kind = f["default"], f.get("type")
    if kind == "text":
        return None if isinstance(d, str) else "a text"
    if kind == "choice":
        return None if isinstance(d, str) and d in f.get("options", []) else "one of the options"
    if kind == "number":
        if not isinstance(d, int) or isinstance(d, bool):
            return "a whole number"
        if ("min" in f and d < f["min"]) or ("max" in f and d > f["max"]):
            return "within min and max"
        return None
    if kind == "switch":
        return None if isinstance(d, bool) else "true or false"
    return "none – a secret or a file has no default"


def check_fields(where, fields, setup, errors: list[str], v5: bool = False) -> None:
    """module/v4's [[fields]] and [setup] (plan B206) – the same rules as omaflake's module_fields::problem"""
    if not isinstance(fields, list):
        errors.append(f"{where}: fields is a list of [[fields]] tables")
        return
    if setup is not None:
        if not isinstance(setup, dict):
            errors.append(f"{where}: setup is a table")
            setup = None
        else:
            for key in sorted(set(setup) - {"command"}):
                errors.append(f"{where}: setup has no {key}")
            if not isinstance(setup.get("command"), str) or not COMMAND_NAME.fullmatch(setup["command"]):
                errors.append(f"{where}: setup.command is one word of a–z, A–Z, 0–9 and ._+- (a command on the guest's PATH)")
    file_keys = {"store", "hash", "mode", "from", "search", "url"}
    seen = set()
    for i, f in enumerate(fields):
        at = f"{where}: fields[{i}]"
        if not isinstance(f, dict):
            errors.append(f"{at} is a table")
            continue
        known = {"name", "type", "when", "title", "title_de", "help", "help_de", "placeholder", "placeholder_de",
                 "required", "default", "options", "min", "max", "step", "accept", "keep"} | file_keys
        for key in sorted(set(f) - known):
            errors.append(f"{at} has no {key}")
        name, kind, when = f.get("name"), f.get("type"), f.get("when")
        if not isinstance(name, str) or not FIELD_NAME.fullmatch(name):
            errors.append(f"{at}: name is 1–32 characters a–z, 0–9, _ starting with a letter")
        elif name in seen:
            errors.append(f"{at}: {name} twice")
        else:
            seen.add(name)
        if kind == "github-runners":
            if not v5:
                errors.append(f"{at}: type = \"github-runners\" needs \"$schema\" = \"{MODULE_SCHEMA_V5}\"")
            if when == "build":
                errors.append(f"{at}: runners belong to a VM, never to an image – when = \"create\" or \"always\"")
        elif kind not in FIELD_TYPES:
            errors.append(f"{at}: type is one of {', '.join(FIELD_TYPES)}, github-runners (module/v5)")
        if when not in FIELD_WHENS:
            errors.append(f"{at}: when is build, create or always")
        if not isinstance(f.get("title"), str) or not f["title"].strip():
            errors.append(f"{at}: title is what the user is asked for")
        for key in ("title_de", "help", "help_de", "placeholder", "placeholder_de"):
            if key in f and not isinstance(f[key], str):
                errors.append(f"{at}: {key} is text")
        for key in ("required", "keep"):
            if key in f and not isinstance(f[key], bool):
                errors.append(f"{at}: {key} is true or false")
        if kind == "secret" and when == "build":
            errors.append(f"{at}: a secret is never built into an image – when = \"create\" or \"always\"")
        if kind == "file" and when == "build":
            if "store" not in f or "hash" not in f:
                errors.append(f"{at}: a file for the build needs store (the requireFile's name) and hash")
            check_files(at, [{("name" if k == "store" else k): v for k, v in f.items() if k in file_keys | {"title"}}], errors)
        elif set(f) & file_keys:
            errors.append(f"{at}: store, hash, mode, from, search and url are for a file of the build")
        if kind in ("secret", "file", "github-runners") and "default" in f:
            errors.append(f"{at}: a {kind} has no default")
        elif "default" in f and (why := check_value(f)):
            errors.append(f"{at}: the default is {why}")
        if f.get("keep") and kind != "secret":
            errors.append(f"{at}: keep is for secrets")
        if "accept" in f and (kind != "file" or not isinstance(f["accept"], list)
                              or not all(isinstance(e, str) and e.isalnum() for e in f["accept"])):
            errors.append(f"{at}: accept is a file field's list of extensions without the dot")
        if kind == "choice" and not (isinstance(f.get("options"), list) and f["options"]
                                     and all(isinstance(o, str) and o for o in f["options"])):
            errors.append(f"{at}: a choice needs options (a list of texts)")
        if kind != "choice" and "options" in f:
            errors.append(f"{at}: options are for a choice")
        for key in ("min", "max", "step"):
            if key in f and (kind != "number" or not isinstance(f[key], int) or isinstance(f[key], bool)):
                errors.append(f"{at}: {key} is a whole number of a number field")
        if isinstance(f.get("min"), int) and isinstance(f.get("max"), int) and f["min"] > f["max"]:
            errors.append(f"{at}: min is above max")
        if isinstance(f.get("step"), int) and f["step"] < 1:
            errors.append(f"{at}: step is 1 or more")
        if when in ("create", "always") and setup is None:
            errors.append(f"{at}: a field for a VM needs the module's [setup] command to take it")


def check_module(folder: Path, data: dict, tags: set[str], licenses: list[str], capabilities: dict,
                 errors: list[str]) -> None:
    where = folder.relative_to(ROOT)
    author, platform, name = folder.relative_to(MODULES).parts
    if not NAME.fullmatch(author) or not NAME.fullmatch(name):
        errors.append(f"{where}: author and name use lowercase letters, digits and -")
    if platform not in PLATFORMS:
        errors.append(f"{where}: the platform folder is nixos or macos, not {platform}")
    v5 = data.get("$schema") == MODULE_SCHEMA_V5
    v4 = v5 or data.get("$schema") == MODULE_SCHEMA_V4
    v3 = data.get("$schema") == MODULE_SCHEMA_V3
    schema = MODULE_SCHEMA_V5 if v5 else MODULE_SCHEMA_V4 if v4 else MODULE_SCHEMA_V3 if v3 else MODULE_SCHEMA
    common(where, data, schema, tags, licenses, errors, author, "module.toml")
    extra = set(data) - {"$schema", "version", "author", "license", "title", "description", "tags", "homepage",
                         "provides", "needs", "enhances", "runs_in", "desktop", "own_keys", "unfree", "modes", "actions",
                         *(["files"] if v3 else []), *(["fields", "setup"] if v4 else [])}
    if "files" in data and not v3:
        errors.append(f"{where}: files needs \"$schema\" = \"{MODULE_SCHEMA_V3}\" (v4: a file field of the build)")
    for key in ("fields", "setup"):
        if key in data and not v4:
            errors.append(f"{where}: {key} needs \"$schema\" = \"{MODULE_SCHEMA_V4}\"")
    check_files(where, data.get("files", []) if v3 else [], errors)
    if v4:
        check_fields(where, data.get("fields", []), data.get("setup"), errors, v5)
    for key in sorted(extra):
        if not key.startswith("description_"):
            errors.append(f"{where}: module.toml has no {key}")
    if version_of(data.get("version")) is None:
        errors.append(f"{where}: version is a version like \"1.0.0\" – raise it with every change")
    if not isinstance(data.get("title"), str) or not data.get("title", "").strip():
        errors.append(f"{where}: title is a short name")
    for key in ("provides", "needs", "runs_in"):
        for c in data.get(key, []):
            if c not in capabilities:
                errors.append(f"{where}: {key} {c!r} is not in capabilities.toml")
    for ref in data.get("enhances", []):
        if not isinstance(ref, str) or not REF.fullmatch(ref):
            errors.append(f"{where}: enhances {ref!r} – write <author>/<name>")
    for key in ("desktop", "own_keys", "unfree"):
        if key in data and not isinstance(data[key], bool):
            errors.append(f"{where}: {key} is true or false")
    check_modes(where, data.get("modes", {}), errors)
    check_actions(where, data.get("actions", {}), data.get("modes", {}) if isinstance(data.get("modes"), dict) else {},
                  errors)
    if not (folder / "default.nix").is_file():
        errors.append(f"{where}: default.nix is missing")


def check_keymap(folder: Path, data: dict, licenses: list[str], modules: dict[str, dict], errors: list[str],
                 warnings: list[str]) -> None:
    where = folder.relative_to(ROOT)
    author, name = folder.relative_to(KEYMAPS).parts
    if not NAME.fullmatch(author) or not NAME.fullmatch(name):
        errors.append(f"{where}: author and name use lowercase letters, digits and -")
    common(where, data, KEYMAP_SCHEMA, None, licenses, errors, author, "keymap.toml")
    if version_of(data.get("version")) is None:
        errors.append(f"{where}: version is a version like \"1.0.0\" – raise it with every change")
    extra = set(data) - {"$schema", "version", "author", "license", "title", "description", "tags", "homepage", "keys"}
    for key in sorted(extra):
        if not key.startswith("description_"):
            errors.append(f"{where}: keymap.toml has no {key}")
    if not isinstance(data.get("title"), str) or not data.get("title", "").strip():
        errors.append(f"{where}: title is a short name")
    for ref, keys in table_of(where, data, "keys", errors).items():
        if not REF.fullmatch(ref) or not isinstance(keys, dict):
            errors.append(f"{where}: [keys.\"<author>/<name>\"] tables, not {ref!r}")
            continue
        here = [m for k, m in modules.items() if k.split(":", 1)[1] == ref]
        if not here:
            warnings.append(f"{where}: {ref} is not a module of this catalog – its actions are not checked")
        for action, value in keys.items():
            e = entry_of(value)
            if not NAME.fullmatch(action):
                errors.append(f"{where}: {ref}: action {action!r} – lowercase letters, digits and -")
            elif e is None or any(parse_key(k) is None for k in e["key"]):
                errors.append(f"{where}: {ref} {action}: {value!r} – a key, a list of keys, or {{ key, after }}")
            elif here and not any(action in m.get("actions", {}) for m in here):
                errors.append(f"{where}: {ref} has no action {action}")
            elif here and any(m.get("actions", {}).get(action, {}).get("own") for m in here):
                errors.append(f"{where}: {ref} {action} is the program's own key – a set does not change it")
            elif e["after"] and here and not any(e["after"] in m.get("modes", {}) for m in here):
                errors.append(f"{where}: {ref} {action}: after {e['after']!r} is not a mode of the module")


def check_recipe(folder: Path, data: dict, tags: set[str], licenses: list[str], catalog: dict, errors: list[str],
                 warnings: list[str]) -> None:
    where = folder.relative_to(ROOT)
    author, platform, name = folder.relative_to(RECIPES).parts
    if not NAME.fullmatch(author) or not NAME.fullmatch(name):
        errors.append(f"{where}: author and name use lowercase letters, digits and -")
    if platform not in PLATFORMS:
        errors.append(f"{where}: the platform folder is nixos or macos, not {platform}")
    if data.get("author") != author:
        errors.append(f"{where}: author = \"{data.get('author')}\" in recipe.toml, but the folder says {author}")
    for key in REQUIRED:
        if key not in data:
            errors.append(f"{where}: recipe.toml needs {key}")
    for key in data:
        if key not in RECIPE_KEYS and not key.startswith("description_"):
            errors.append(f"{where}: recipe.toml has no {key} (a VM's values go in [requirements] and [vm])")
    if "$schema" in data and data["$schema"] != RECIPE_SCHEMA:
        errors.append(f"{where}: \"$schema\" = {data['$schema']!r} – recipe.toml names \"{RECIPE_SCHEMA}\"")
    if data.get("platform") != platform:
        errors.append(f"{where}: platform = {data.get('platform')!r}, but the folder says {platform}")
    allowed = SYSTEMS.get(platform, ())
    systems = data.get("systems", [])
    if not isinstance(systems, list) or not systems or any(s not in allowed for s in systems):
        errors.append(f"{where}: systems lists some of {', '.join(allowed)}")
    req = table_of(where, data, "requirements", errors)
    for key in REQUIREMENTS:
        v = req.get(key)
        if not isinstance(v, int) or isinstance(v, bool) or v < 1:
            errors.append(f"{where}: requirements.{key} is a whole number of at least 1")
    for key in set(req) - set(REQUIREMENTS):
        errors.append(f"{where}: requirements has no {key}")
    vm = table_of(where, data, "vm", errors)
    for key in VM_REQUIRED:
        if key not in vm:
            errors.append(f"{where}: vm.{key} is needed")
    for key, choices in VM_CHOICES.items():
        if key in vm and vm[key] not in choices:
            errors.append(f"{where}: vm.{key} is one of {', '.join(choices)}")
    for key in VM_BOOLS:
        if key in vm and not isinstance(vm[key], bool):
            errors.append(f"{where}: vm.{key} is true or false")
    for key in set(vm) - set(VM_CHOICES) - set(VM_BOOLS):
        errors.append(f"{where}: vm has no {key}")
    if platform == "macos" and vm.get("network") == "isolated":
        errors.append(f"{where}: network = \"isolated\" exists for NixOS only")
    if "lab" in data and not isinstance(data["lab"], bool):
        errors.append(f"{where}: lab is true or false")
    loc = table_of(where, data, "locales", errors)
    for key in set(loc) - {"rtl", "languages"}:
        errors.append(f"{where}: locales has no {key} (rtl, languages)")
    if "rtl" in loc and not isinstance(loc["rtl"], bool):
        errors.append(f"{where}: locales.rtl is true or false")
    if "languages" in loc and (not isinstance(loc["languages"], list)
                               or not all(isinstance(x, str) and LANGUAGE.fullmatch(x) for x in loc["languages"])):
        errors.append(f"{where}: locales.languages lists language codes, e.g. [\"en\", \"de\"]")
    common(where, {**data, "$schema": MODULE_SCHEMA}, MODULE_SCHEMA, tags, licenses, errors, author, "recipe.toml")

    # What it references: modules of its platform, a look, key binding sets – in this catalog, or (a warning) elsewhere
    modules = catalog["modules"]
    refs = []
    for value in data.get("modules", []) if isinstance(data.get("modules"), list) else []:
        ref = reference(value, "module", where, errors)
        if not ref:
            continue
        refs.append(ref["id"])
        m = modules.get(f"{platform}:{ref['id']}")
        if m is None:
            warnings.append(f"{where}: module {ref['id']} ({platform}) is not in this catalog – the user needs a source that has it")
        elif not satisfies(m["version"], ref):
            errors.append(f"{where}: module {ref['id']} is {m['version']} here, which the recipe's version does not allow")
    if len(set(refs)) != len(refs):
        errors.append(f"{where}: a module is listed twice")
    if not refs:
        errors.append(f"{where}: modules lists at least one module")
    if "look" in data:
        ref = reference(data["look"], "look", where, errors)
        if ref and ref["id"] not in catalog["looks"]:
            warnings.append(f"{where}: look {ref['id']} is not in this catalog")
        elif ref and not satisfies(catalog["looks"][ref["id"]], ref):
            errors.append(f"{where}: look {ref['id']} is {catalog['looks'][ref['id']]} here, which the recipe does not allow")
    keymaps = []
    for value in data.get("keymaps", []) if isinstance(data.get("keymaps", []), list) else []:
        ref = reference(value, "key bindings", where, errors)
        if not ref:
            continue
        km = catalog["keymaps"].get(ref["id"])
        if km is None:
            warnings.append(f"{where}: key bindings {ref['id']} are not in this catalog")
        else:
            keymaps.append(km)
            if not satisfies(km["version"], ref):
                errors.append(f"{where}: key bindings {ref['id']} are {km['version']} here, which the recipe does not allow")

    # Capabilities: what a module needs, exclusive ones twice (warnings – a recipe stays buildable)
    present = [modules[f"{platform}:{r}"] for r in refs if f"{platform}:{r}" in modules]
    provided = [c for m in present for c in m.get("provides", [])]
    for m in present:
        for c in m.get("needs", []):
            if c not in provided:
                warnings.append(f"{where}: {m['ref']} needs a {c} – no module of the recipe provides one")
    for c, info in catalog["capabilities"].items():
        if info.get("exclusive") and provided.count(c) > 1:
            who = [m["ref"] for m in present if c in m.get("provides", [])]
            warnings.append(f"{where}: {' and '.join(who)} both provide {c} – incompatible")
    # Keys: overlaps and the key rule
    bindings = bindings_of(platform, refs, keymaps, modules)
    by_ref = {m["ref"]: m for m in present}
    for o in overlaps(bindings, by_ref):
        errors.append(f"{where}: keys overlap – {o}")
    for b in bindings:
        problem = key_rule(b, by_ref)
        if problem:
            errors.append(f"{where}: {problem}")


# look.toml (schema look/v1): a look is data – colours and a few choices; omaflake's image flake turns it into each
# program's configuration, so a look runs no code
COLOR = re.compile(r"#[0-9a-fA-F]{6}")
LOOK_META = {"$schema", "version", "author", "license", "title", "description", "tags", "homepage", "appearance", "plain"}
LOOK_REQUIRED = ("$schema", "version", "author", "license", "title", "description", "tags")
# A look that sets colours (not plain = true, Vanilla) needs these too
LOOK_COLORED = ("appearance", "colors", "terminal")
LOOK_COLORS = ("background", "surface", "selection", "text", "subtext", "muted", "accent", "urgent")
LOOK_TABLES = {"colors", "terminal", "desktop", "neovim", "emacs", "macos"}
# macOS guests: only values checked in a guest (plan BM22 in omaflake/omaflake)
MACOS = {"accent": ("multicolor", "graphite"), "icons": ("default", "clear"), "folders": ("default", "graphite"),
         "wallpaper": ("default", "black")}
GTK = ("adw-gtk3", "adw-gtk3-dark")
CURSORS = tuple(f"Bibata-{a}-{b}" for a in ("Modern", "Original") for b in ("Classic", "Ice", "Amber"))
# Editor themes omaflake's image flake knows (nixpkgs), with their options; without one the theme comes from the colours
EDITOR_THEMES = {
    "neovim": {"catppuccin": {"flavour": ("latte", "frappe", "macchiato", "mocha")},
               "rose-pine": {"variant": ("main", "moon", "dawn")},
               "modus": {"style": ("modus_vivendi", "modus_operandi")}},
    "emacs": {"catppuccin": {"flavour": ("latte", "frappe", "macchiato", "mocha")},
              "modus": {"style": ("modus-vivendi", "modus-operandi")}},
}
LOOK_FILES = {"look.toml", "preview.png"}


def check_look(folder: Path, data: dict, tags: set[str], licenses: list[str], errors: list[str]) -> None:
    where = folder.relative_to(ROOT)
    author, name = folder.relative_to(LOOKS).parts
    if not NAME.fullmatch(author) or not NAME.fullmatch(name):
        errors.append(f"{where}: author and name use lowercase letters, digits and -")
    if data.get("author") != author:
        errors.append(f"{where}: author = \"{data.get('author')}\" in look.toml, but the folder says {author}")
    plain = data.get("plain", False)
    if not isinstance(plain, bool):
        errors.append(f"{where}: plain is true or false")
    for key in LOOK_REQUIRED + (() if plain else LOOK_COLORED):
        if key not in data:
            errors.append(f"{where}: look.toml needs {key}")
    if version_of(data.get("version")) is None:
        errors.append(f"{where}: version is a version like \"1.0.0\" – raise it with every change")
    if "$schema" in data and data["$schema"] != LOOK_SCHEMA:
        errors.append(f"{where}: \"$schema\" = {data['$schema']!r} – look.toml names \"{LOOK_SCHEMA}\"")
    for key in data:
        if key not in LOOK_META and key not in LOOK_TABLES and not key.startswith("description_"):
            errors.append(f"{where}: look.toml has no {key}")
    if data.get("appearance") not in (None, "dark", "light"):
        errors.append(f"{where}: appearance is dark or light")
    for key in ("title", "description"):
        if not isinstance(data.get(key, ""), str) or not data.get(key, "x").strip():
            errors.append(f"{where}: {key} is text in English")
    check_texts(where, data, errors)
    if "homepage" in data and not is_text(data["homepage"]):
        errors.append(f"{where}: homepage is an address")
    if licenses and data.get("license") not in licenses:
        errors.append(f"{where}: license \"{data.get('license')}\" is not one of source.toml's licenses")
    look_tags = data.get("tags", [])
    if not isinstance(look_tags, list) or not look_tags:
        errors.append(f"{where}: tags is a list of at least one word")
        look_tags = []
    for tag in look_tags:
        if not isinstance(tag, str) or tag not in tags:
            errors.append(f"{where}: tag {tag!r} is not in tags.toml's [looks] – add it there in the same pull request")
    if plain:
        # Everything above holds for a plain look too; it only sets no colours
        for key in sorted(LOOK_TABLES & set(data)):
            errors.append(f"{where}: a plain look sets no colours – no [{key}]")
        return

    def color(value, what: str) -> None:
        if not isinstance(value, str) or not COLOR.fullmatch(value):
            errors.append(f"{where}: {what} is a colour \"#RRGGBB\", not {value!r}")

    def colors(value, what: str, counts: tuple[int, ...]) -> None:
        if not isinstance(value, list) or len(value) not in counts:
            errors.append(f"{where}: {what} is a list of {' or '.join(map(str, counts))} colours")
            return
        for i, c in enumerate(value):
            color(c, f"{what}[{i}]")

    c = table_of(where, data, "colors", errors)
    for key in LOOK_COLORS:
        color(c.get(key), f"colors.{key}")
    for key in set(c) - set(LOOK_COLORS) - {"cursor"}:
        errors.append(f"{where}: colors has no {key}")
    if "cursor" in c:
        color(c["cursor"], "colors.cursor")
    t = table_of(where, data, "terminal", errors)
    colors(t.get("normal"), "terminal.normal", (8,))
    colors(t.get("bright"), "terminal.bright", (8,))
    for key in set(t) - {"normal", "bright"}:
        errors.append(f"{where}: terminal has no {key}")
    d = table_of(where, data, "desktop", errors)
    for key, value in d.items():
        if key == "border":
            colors(value, "desktop.border", (1, 2))
        elif key == "split":
            colors(value, "desktop.split", (2,))
        elif key in ("inactive_border", "clock"):
            color(value, f"desktop.{key}")
        elif key == "prompt":
            if not isinstance(value, dict) or set(value) - {"ok", "error", "directory"}:
                errors.append(f"{where}: desktop.prompt has ok, error and directory")
            else:
                for k, v in value.items():
                    color(v, f"desktop.prompt.{k}")
        elif key == "gtk":
            if value not in GTK:
                errors.append(f"{where}: desktop.gtk is one of {', '.join(GTK)}")
        elif key == "cursor_theme":
            if value not in CURSORS:
                errors.append(f"{where}: desktop.cursor_theme is one of {', '.join(CURSORS)}")
        else:
            errors.append(f"{where}: desktop has no {key}")
    for key, value in table_of(where, data, "macos", errors).items():
        if key not in MACOS:
            errors.append(f"{where}: macos has no {key}")
        elif value not in MACOS[key]:
            errors.append(f"{where}: macos.{key} is one of {', '.join(MACOS[key])}")
    for editor, themes in EDITOR_THEMES.items():
        e = data.get(editor)
        if e is None:
            continue
        theme = e.get("theme") if isinstance(e, dict) else None
        if theme not in themes:
            errors.append(f"{where}: {editor}.theme is one of {', '.join(themes)} (or leave {editor} out: the theme comes from the colours)")
            continue
        for key, value in e.items():
            if key == "theme":
                continue
            if key not in themes[theme] or value not in themes[theme][key]:
                choices = "; ".join(f"{k}: {', '.join(v)}" for k, v in themes[theme].items())
                errors.append(f"{where}: {editor} with theme {theme} takes {choices}")


def folder_files(folder: Path, errors: list[str], warnings: list[str]) -> list[dict]:
    where = folder.relative_to(ROOT)
    files, total = [], 0
    for path in sorted(folder.rglob("*")):
        rel = path.relative_to(folder).as_posix()
        if path.is_symlink():
            errors.append(f"{where}/{rel}: no symbolic links")
            continue
        if path.is_dir() or path.name == ".DS_Store":
            continue
        if FORBIDDEN.search(rel):
            errors.append(f"{where}/{rel}: does not belong here (own flake, keys, secrets, local/)")
        data = path.read_bytes()
        total += len(data)
        if len(data) > MAX_FILE:
            errors.append(f"{where}/{rel}: {len(data)} bytes – at most {MAX_FILE} per file")
        if path.suffix in (".nix", ".sh", ".py", ".lua", ".toml", ".json"):
            text = data.decode("utf-8", errors="replace")
            for pattern, why in LINT:
                for m in pattern.finditer(text):
                    line = text.count("\n", 0, m.start()) + 1
                    warnings.append(f"{where}/{rel}:{line}: {why}")
        files.append({"path": rel, "size": len(data), "sha256": sha256(data)})
    if total > MAX_FOLDER:
        errors.append(f"{where}: {total} bytes in all – at most {MAX_FOLDER} per folder")
    return files


def content_hash(files: list[dict]) -> str:
    """Changes whenever any file changes: how omaflake sees that what it installed has an update"""
    return sha256("".join(f"{f['path']}\0{f['sha256']}\n" for f in files).encode())


def descriptions_of(data: dict) -> dict:
    return {k.removeprefix("description_"): v for k, v in data.items() if k.startswith("description_")}


def build() -> tuple[dict, list[str], list[str]]:
    errors, warnings = [], []
    source = load_toml(ROOT / "source.toml", errors)
    for key in ("name", "description"):
        if not source.get(key):
            errors.append(f"source.toml needs {key}")
    all_tags = load_toml(ROOT / "tags.toml", errors)
    tags = set(all_tags.get("tags", {}).keys())
    look_tags = set(all_tags.get("looks", {}).keys())
    licenses = source.get("licenses", [])
    capabilities = load_toml(ROOT / "capabilities.toml", errors).get("capabilities", {})
    for c, info in capabilities.items():
        if not NAME.fullmatch(c) or not isinstance(info.get("exclusive"), bool) or not info.get("description"):
            errors.append(f"capabilities.toml: {c} needs exclusive (true or false) and a description")

    modules, module_rows = {}, []
    for toml in sorted(MODULES.rglob("module.toml")) if MODULES.is_dir() else []:
        folder = toml.parent
        if len(folder.relative_to(MODULES).parts) != 3:
            errors.append(f"{toml.relative_to(ROOT)}: modules live in modules/<author>/<platform>/<name>/")
            continue
        data = load_toml(toml, errors)
        check_module(folder, data, tags, licenses, capabilities, errors)
        files = folder_files(folder, errors, warnings)
        author, platform, name = folder.relative_to(MODULES).parts
        row = {
            "id": f"{author}.{platform}.{name}",
            "ref": f"{author}/{name}",
            "author": author,
            "platform": platform,
            "name": name,
            "path": folder.relative_to(ROOT).as_posix(),
            "version": data.get("version", ""),
            "title": data.get("title", ""),
            "description": data.get("description", ""),
            "descriptions": descriptions_of(data),
            "tags": data.get("tags", []),
            "license": data.get("license", ""),
            "homepage": data.get("homepage", ""),
            "provides": data.get("provides", []),
            "needs": data.get("needs", []),
            "enhances": data.get("enhances", []),
            "runs_in": data.get("runs_in", []),
            "desktop": data.get("desktop", False),
            "own_keys": data.get("own_keys", False),
            "unfree": data.get("unfree", False),
            "modes": data.get("modes", {}),
            "actions": data.get("actions", {}),
            "hash": content_hash(files),
            "files": files,
        }
        modules[f"{platform}:{author}/{name}"] = row
        module_rows.append(row)

    keymaps, keymap_rows = {}, []
    for toml in sorted(KEYMAPS.rglob("keymap.toml")) if KEYMAPS.is_dir() else []:
        folder = toml.parent
        if len(folder.relative_to(KEYMAPS).parts) != 2:
            errors.append(f"{toml.relative_to(ROOT)}: key bindings live in keymaps/<author>/<name>/")
            continue
        data = load_toml(toml, errors)
        check_keymap(folder, data, licenses, modules, errors, warnings)
        files = folder_files(folder, errors, warnings)
        for f in files:
            if f["path"] != "keymap.toml":
                errors.append(f"{folder.relative_to(ROOT)}/{f['path']}: key bindings are keymap.toml only")
        author, name = folder.relative_to(KEYMAPS).parts
        row = {
            "id": f"{author}.keymap.{name}",
            "ref": f"{author}/{name}",
            "author": author,
            "name": name,
            "path": folder.relative_to(ROOT).as_posix(),
            "version": data.get("version", ""),
            "title": data.get("title", ""),
            "description": data.get("description", ""),
            "descriptions": descriptions_of(data),
            "license": data.get("license", ""),
            "keys": data.get("keys", {}),
            "hash": content_hash(files),
            "files": files,
        }
        keymaps[f"{author}/{name}"] = row
        keymap_rows.append(row)

    looks, look_rows = {}, []
    for toml in sorted(LOOKS.rglob("look.toml")) if LOOKS.is_dir() else []:
        folder = toml.parent
        if len(folder.relative_to(LOOKS).parts) != 2:
            errors.append(f"{toml.relative_to(ROOT)}: looks live in looks/<author>/<name>/")
            continue
        data = load_toml(toml, errors)
        check_look(folder, data, look_tags, licenses, errors)
        files = folder_files(folder, errors, warnings)
        for f in files:
            if f["path"] not in LOOK_FILES:
                errors.append(f"{folder.relative_to(ROOT)}/{f['path']}: a look has look.toml and maybe preview.png only")
        author, name = folder.relative_to(LOOKS).parts
        # check_look has named what is not a table or a list; the row is made all the same
        c, t = (v if isinstance(v, dict) else {} for v in (data.get("colors", {}), data.get("terminal", {})))
        looks[f"{author}/{name}"] = data.get("version", "")
        look_rows.append({
            "id": f"{author}.look.{name}",
            "ref": f"{author}/{name}",
            "author": author,
            "name": name,
            "path": folder.relative_to(ROOT).as_posix(),
            "version": data.get("version", ""),
            "title": data.get("title", ""),
            "description": data.get("description", ""),
            "descriptions": descriptions_of(data),
            "tags": data.get("tags", []),
            "license": data.get("license", ""),
            "appearance": data.get("appearance"),   # null for a plain look
            "plain": data.get("plain", False),
            "homepage": data.get("homepage", ""),
            # For a preview without downloading: the main colours and the terminal's
            "swatches": None if data.get("plain") else {"background": c.get("background", ""), "surface": c.get("surface", ""),
                         "text": c.get("text", ""), "accent": c.get("accent", ""), "urgent": c.get("urgent", ""),
                         "terminal": [x for k in ("normal", "bright") for x in (t.get(k) if isinstance(t.get(k), list) else [])]},
            "hash": content_hash(files),
            "files": files,
        })

    context = {"modules": modules, "keymaps": keymaps, "looks": looks, "capabilities": capabilities}
    recipes = []
    for toml in sorted(RECIPES.rglob("recipe.toml")):
        folder = toml.parent
        if len(folder.relative_to(RECIPES).parts) != 3:
            errors.append(f"{toml.relative_to(ROOT)}: recipes live in recipes/<author>/<platform>/<name>/")
            continue
        data = load_toml(toml, errors)
        check_recipe(folder, data, tags, licenses, context, errors, warnings)
        files = folder_files(folder, errors, warnings)
        for f in files:
            if f["path"] != "recipe.toml":
                errors.append(f"{folder.relative_to(ROOT)}/{f['path']}: a recipe is recipe.toml only – Nix goes in a module")
        author, platform, name = folder.relative_to(RECIPES).parts
        recipes.append({
            "id": f"{author}.{platform}.{name}",
            "author": author,
            "kind": platform,
            "name": name,
            "path": folder.relative_to(ROOT).as_posix(),
            "description": data.get("description", ""),
            "descriptions": descriptions_of(data),
            "tags": data.get("tags", []),
            "license": data.get("license", ""),
            "lab": data.get("lab", False),
            "systems": data.get("systems", []),
            "homepage": data.get("homepage", ""),
            "modules": [m if isinstance(m, dict) else {"id": m} for m in data.get("modules", [])],
            "look": (data["look"] if isinstance(data["look"], dict) else {"id": data["look"]}) if "look" in data else None,
            "keymaps": [k if isinstance(k, dict) else {"id": k} for k in data.get("keymaps", [])],
            "requirements": data.get("requirements", {}),
            "vm": data.get("vm", {}),
            "locales": data.get("locales", {}),
            "version": content_hash(files),
            "files": files,
        })
    catalog = {
        "$schema": SCHEMA,
        "source": {k: source.get(k, "") for k in ("name", "description", "homepage")},
        "capabilities": capabilities,
        "recipes": recipes,
        "modules": module_rows,
        "keymaps": keymap_rows,
        "looks": look_rows,
    }
    return catalog, errors, warnings


def signed_message(kind: str, row: dict) -> bytes:
    """The text an author signs: the kind, the id, the version (a recipe's is its content hash) and the content hash"""
    hash_ = row["version"] if kind == "recipe" else row["hash"]
    return f"omaflake signature v1\n{kind}\n{row['id']}\n{row['version']}\n{hash_}\n".encode()


def entries(catalog: dict):
    """(kind, row) of every entry"""
    for kind, key in (("recipe", "recipes"), ("module", "modules"), ("keymap", "keymaps"), ("look", "looks")):
        for row in catalog[key]:
            yield kind, row


def signature_file(row: dict) -> Path:
    return ROOT / (row["path"] + ".sig")


def check_signature(text: str, message: bytes) -> str | None:
    """None when `text` is a valid Ed25519 signature of `message` in omaflake's namespace, else why not"""
    import tempfile
    with tempfile.NamedTemporaryFile("w", suffix=".sig", delete=False) as f:
        f.write(text)
        name = f.name
    try:
        r = subprocess.run(["ssh-keygen", "-Y", "check-novalidate", "-n", SIGNATURE_NAMESPACE, "-s", name],
                           input=message, capture_output=True)
    finally:
        Path(name).unlink()
    out = (r.stdout + r.stderr).decode(errors="replace")
    if r.returncode != 0:
        return "not a valid signature of this content – sign it again"
    if "ED25519" not in out:
        return "omaflake checks Ed25519 signatures only"
    return None


def attach_signatures(catalog: dict, v6: bool, warnings: list[str]):
    """Each entry's <folder>.sig, checked against its content now: valid ones go into catalog.json (v6 only)"""
    found = [(kind, row, signature_file(row)) for kind, row in entries(catalog) if signature_file(row).is_file()]
    if found and not shutil.which("ssh-keygen"):
        warnings.append("signatures are left out: ssh-keygen (OpenSSH) is needed to check them")
        return
    for kind, row, file in found:
        text = file.read_text(encoding="utf-8")
        where = file.relative_to(ROOT).as_posix()
        why = "larger than 4 KiB" if len(text.encode()) > MAX_SIGNATURE else check_signature(text, signed_message(kind, row))
        if why:
            warnings.append(f"{where}: {why} (left out)")
        elif v6:
            row["signature"] = text
    if found and not v6:
        warnings.append(f"{len(found)} signature(s) left out: catalog v5 has none – WRITE_V6 once omaflake reads v6")


def sign(args: list[str]) -> int:
    """sign <private key> <author> …: an SSH signature (Ed25519) beside each of the authors' entries"""
    if len(args) < 2:
        print("usage: tools/catalog.py sign <private key> <author> …")
        return 2
    key, authors = args[0], set(args[1:])
    catalog, errors, _ = build()
    if errors:
        for e in errors:
            print(f"error: {e}")
        return 1
    signed = 0
    for kind, row in entries(catalog):
        if row["author"] not in authors:
            continue
        file = signature_file(row)
        r = subprocess.run(["ssh-keygen", "-Y", "sign", "-q", "-n", SIGNATURE_NAMESPACE, "-f", key],
                           input=signed_message(kind, row), capture_output=True)
        if r.returncode != 0:
            print(f"error: {row['id']}: {r.stderr.decode(errors='replace').strip()}")
            return 1
        file.write_bytes(r.stdout)
        signed += 1
    print(f"ok: {signed} signed – run tools/catalog.py and commit the .sig files with catalog.json")
    return 0


def counts(catalog: dict) -> str:
    return ", ".join(f"{len(catalog[k])} {k}" for k in ("recipes", "modules", "keymaps", "looks"))


def main() -> int:
    if sys.argv[1:2] == ["sign"]:
        return sign(sys.argv[2:])
    check = "--check" in sys.argv[1:]
    v6 = WRITE_V6 or "--v6" in sys.argv[1:]
    catalog, errors, warnings = build()
    if v6:
        catalog["$schema"] = SCHEMA_V6
    attach_signatures(catalog, v6, warnings)
    for w in warnings:
        print(f"warning: {w}")
    for e in errors:
        print(f"error: {e}")
    if errors:
        return 1
    text = json.dumps(catalog, indent=2, ensure_ascii=False) + "\n"
    if check:
        if not CATALOG.is_file() or CATALOG.read_text(encoding="utf-8") != text:
            print("error: catalog.json is not up to date – run python3 tools/catalog.py and commit it")
            return 1
        print(f"ok: {counts(catalog)}, catalog.json up to date")
    else:
        CATALOG.write_text(text, encoding="utf-8")
        print(f"ok: {counts(catalog)} written to catalog.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
