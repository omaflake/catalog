# SPDX-License-Identifier: MIT
# Module: claude-desktop (macOS) – Anthropic's Claude app, unpacked to /Applications/Claude.app and put in the Dock.
#
# The app is fetched by URL and SHA-256 into the Nix store of the computer that builds – Anthropic's download, the same
# as Homebrew's cask `claude` (about 435 MB); not in nixpkgs. Unpacked with ditto (it keeps the code signature's extended
# attributes) when the image is built, owned by the guest user so the app's own updater can replace it; a new version
# of this module pins the next release. Signing in happens in the VM.
{ lib, pkgs, settings, ... }:

let
  release = "19.28495.1";
  build = "be6e82c95ab7bafdada597dc61e8c231289b62a4";
  archive = pkgs.fetchurl {
    name = "Claude-${release}.zip";
    url = "https://downloads.claude.ai/releases/darwin/universal/${release}/Claude-${build}.zip";
    hash = "sha256-YjlFD/+yo126+PsJgJOdoJ9AP9ryEYliY9naF69OByE=";
  };
in
{
  system.defaults.dock.persistent-apps = lib.mkAfter [ "/Applications/Claude.app" ];

  # Unpacked once per archive: noted in /var/db/omaflake-claude, unpacked again only when the module pins another
  # release (activation runs when the image is built); the app updates itself in the VM from then on
  system.activationScripts.postActivation.text = lib.mkAfter ''
    note=/var/db/omaflake-claude
    app=/Applications/Claude.app
    if [ ! -d "$app" ] || [ "$(cat "$note" 2>/dev/null)" != "${archive}" ]; then
      echo "Unpacking Claude ${release} to $app"
      rm -rf "$app"
      if /usr/bin/ditto -x -k ${archive} /Applications; then
        chown -R ${settings.macUser}:staff "$app"
        echo "${archive}" > "$note"
      else
        echo "Claude was not unpacked" >&2
      fi
    fi
  '';
}
