# SPDX-License-Identifier: MIT
# Module: google-drive (macOS) – Google Drive for desktop, installed when the image is built.
#
# Google publishes it under one URL whose content changes with each release, so it cannot be pinned by a hash: the
# disk image is downloaded during activation (the build VM has the network) and its package installed only when
# Apple's installer checks it is signed by Google (Developer ID Installer: Google LLC, team EQHXZ8M8AV – seen on
# the package of 2026-12-01) and notarized. Google Drive updates itself from then on. Activation runs when the image
# is built; a later build installs the then current release. Checked in a VM of a built image (2026-12-17): installed
# (with Google's Docs, Sheets and Slides shortcuts), in the Dock. OPEN: signing in, the Drive in the Finder.
{ lib, ... }:

let
  url = "https://dl.google.com/drive-file-stream/GoogleDrive.dmg";
  signer = "Developer ID Installer: Google LLC (EQHXZ8M8AV)";
in
{
  system.defaults.dock.persistent-apps = lib.mkAfter [ "/Applications/Google Drive.app" ];

  system.activationScripts.postActivation.text = lib.mkAfter ''
    if [ ! -d "/Applications/Google Drive.app" ]; then
      echo "Installing Google Drive"
      work=$(mktemp -d)
      if /usr/bin/curl -fsSL --retry 3 -o "$work/GoogleDrive.dmg" "${url}" \
          && /usr/bin/hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$work/mnt" "$work/GoogleDrive.dmg" >/dev/null; then
        pkg="$work/mnt/GoogleDrive.pkg"
        if /usr/sbin/pkgutil --check-signature "$pkg" | grep -qF "1. ${signer}" \
            && /usr/sbin/pkgutil --check-signature "$pkg" | grep -q "Notarization: trusted"; then
          /usr/sbin/installer -pkg "$pkg" -target / || echo "Google Drive was not installed" >&2
        else
          echo "Google Drive was not installed: the package is not signed by ${signer}" >&2
        fi
        /usr/bin/hdiutil detach -quiet "$work/mnt" || true
      else
        echo "Google Drive was not downloaded" >&2
      fi
      rm -rf "$work"
    fi
  '';
}
