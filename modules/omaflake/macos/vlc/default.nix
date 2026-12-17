# SPDX-License-Identifier: MIT
# Module: vlc (macOS) – VideoLAN's VLC (free software), copied to /Applications/VLC.app and put in the Dock. nixpkgs
# builds VLC for Linux only, so the disk image of VideoLAN's release is fetched by URL and SHA-256 (the same as
# Homebrew's cask `vlc`) and copied out when the image is built – owned by the guest user, so VLC's own updater can
# replace it. A new version of this module pins the next release. Checked in a VM of a built image (2026-12-17): in
# Applications and the Dock, its signature valid. OPEN: playing a file with sound.
{ lib, pkgs, settings, ... }:

let
  release = "3.0.24";
  image = pkgs.fetchurl {
    name = "vlc-${release}-arm64.dmg";
    url = "https://get.videolan.org/vlc/${release}/macosx/vlc-${release}-arm64.dmg";
    hash = "sha256-ZKidk83TCw6XExdD4kY3PbgtaCbqiC0mXUbXSxNtorc=";
  };
in
{
  system.defaults.dock.persistent-apps = lib.mkAfter [ "/Applications/VLC.app" ];

  # Copied once per disk image (noted in /var/db/omaflake-vlc); activation runs when the image is built
  system.activationScripts.postActivation.text = lib.mkAfter ''
    note=/var/db/omaflake-vlc
    if [ ! -d /Applications/VLC.app ] || [ "$(cat "$note" 2>/dev/null)" != "${image}" ]; then
      echo "Copying VLC ${release} to /Applications"
      mnt=$(mktemp -d)
      if /usr/bin/hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" ${image} >/dev/null; then
        rm -rf /Applications/VLC.app
        /usr/bin/ditto "$mnt/VLC.app" /Applications/VLC.app && chown -R ${settings.macUser}:staff /Applications/VLC.app \
          && echo "${image}" > "$note"
        /usr/bin/hdiutil detach -quiet "$mnt" || true
      else
        echo "VLC was not copied" >&2
      fi
      rmdir "$mnt" 2>/dev/null || true
    fi
  '';
}
