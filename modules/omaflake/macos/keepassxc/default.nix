# SPDX-License-Identifier: MIT
# Module: keepassxc (macOS) – KeePassXC from nixpkgs (free software), in the Dock. nix-darwin links its app into
# /Applications/Nix Apps; Nix updates it with the image.
{ lib, pkgs, ... }:

{
  environment.systemPackages = [ pkgs.keepassxc ];
  system.defaults.dock.persistent-apps = lib.mkAfter [ "/Applications/Nix Apps/KeePassXC.app" ];
}
