# SPDX-License-Identifier: MIT
# Module: vlc (NixOS) – VideoLAN's VLC from nixpkgs (free software); the desktop finds it by its .desktop file.
{ pkgs, ... }:

{
  environment.systemPackages = [ pkgs.vlc ];
}
