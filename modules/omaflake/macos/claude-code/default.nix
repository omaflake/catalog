# SPDX-License-Identifier: MIT
# Module: claude-code (macos) – Anthropic's Claude Code (`claude`) from nixpkgs; nixpkgs' wrapper turns its own updater
# off, so it changes with the image. Its unfree licence is taken out of its meta (as the xcode module does) rather than
# allowed by a predicate in nixpkgs.config: it is merged with recursiveUpdate, so a second predicate (vscode
# has one) would silently replace the first. Nobody gets it unasked: module.toml says `unfree`, so omaflake shows it.
{ pkgs, ... }:

{
  environment.systemPackages = [
    (pkgs.claude-code.overrideAttrs (old: { meta = removeAttrs old.meta [ "license" ]; }))
  ];
}
