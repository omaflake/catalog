# SPDX-License-Identifier: MIT
# Module: keepassxc (NixOS) – KeePassXC from nixpkgs (free software); the desktop finds it by its .desktop file.
{ pkgs, ... }:

{
  environment.systemPackages = [ pkgs.keepassxc ];
}
