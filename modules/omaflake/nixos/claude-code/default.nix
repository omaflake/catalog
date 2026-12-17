# SPDX-License-Identifier: MIT
# Module: claude-code (nixos) – Anthropic's Claude Code (`claude`) from nixpkgs; nixpkgs' wrapper turns its own updater
# off, so it changes with the image. Not free software: allowed by name in `omaflake.unfree` (omaflake 0.9.5, plan
# B215). Nobody gets it unasked: module.toml says `unfree`, so omaflake shows it.
{ pkgs, ... }:

{
  omaflake.unfree = [ "claude-code" ];
  environment.systemPackages = [ pkgs.claude-code ];
}
