# SPDX-License-Identifier: MIT
# Module: steinberg (macOS) – Steinberg's Download Assistant, from which Cubase, Dorico, Nuendo and the rest are
# installed with a Steinberg ID (their licences are the user's; the apps are big and are not part of the image).
#
# The disk image is fetched by URL and SHA-256 (Steinberg's download, the same as Homebrew's cask
# `steinberg-download-assistant`). It holds an InstallBuilder setup app, not a package: it is run unattended
# (`--mode unattended --unattendedmodeui none`) when the image is built. The Download Assistant updates itself
# from then on; a new version of this module pins the next release. It lands in a folder of its own,
# /Applications/Steinberg Download Assistant/ (with its uninstaller), owned by root – its updater has a helper of its
# own (com.steinberg.SilentInstallHelper). Checked in a VM of a built image (2026-12-17, macOS 27.2.1): installed
# unattended, signed by Steinberg (team 5PMY476BJ6). OPEN: signing in and installing Dorico or Cubase from it.
{ lib, pkgs, ... }:

let
  release = "1.40.2";
  build = "b1489-782da0e7-607f-412b-ae30-cc4ce6e5af5c";
  image = pkgs.fetchurl {
    name = "Steinberg_Download_Assistant_${release}_Installer_mac.dmg";
    url = "https://download.steinberg.net/automated_updates/sda-selfupdate/releases/absolute-downloader-${release}-${build}/mac/Steinberg_Download_Assistant_${release}_Installer_mac.dmg";
    hash = "sha256-VuMpbxVTu5xm/sZn41zlIeNcZfI0lg1j0trNjzYGJkk=";
  };
in
{
  system.defaults.dock.persistent-apps =
    lib.mkAfter [ "/Applications/Steinberg Download Assistant/Steinberg Download Assistant.app" ];

  # Installed once per disk image (noted in /var/db/omaflake-steinberg); activation runs when the image is built
  system.activationScripts.postActivation.text = lib.mkAfter ''
    note=/var/db/omaflake-steinberg
    if [ "$(cat "$note" 2>/dev/null)" != "${image}" ]; then
      echo "Installing the Steinberg Download Assistant ${release}"
      mnt=$(mktemp -d)
      if /usr/bin/hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" ${image} >/dev/null; then
        if "$mnt/Steinberg Download Assistant Setup.app/Contents/MacOS/installbuilder.sh" \
            --mode unattended --unattendedmodeui none; then
          echo "${image}" > "$note"
        else
          echo "The Steinberg Download Assistant was not installed" >&2
        fi
        /usr/bin/hdiutil detach -quiet "$mnt" || true
      fi
      rmdir "$mnt" 2>/dev/null || true
    fi
  '';
}
