# SPDX-License-Identifier: MIT
# Module: microsoft-365 (macOS) – Microsoft 365: Microsoft's suite installer "with Teams" (Word, Excel, PowerPoint,
# Outlook, OneNote, Teams, OneDrive and Microsoft AutoUpdate; the Defender and Copilot shims come with it) installed
# when the image is built, the apps in the Dock (omaflake plan B214).
#
# The package is fetched by URL and SHA-256 into the Nix store of the computer that builds – the URL of Microsoft's
# update history for Office for Mac (learn.microsoft.com/officeupdates/update-history-office-for-mac, "Office suite
# (with Teams)"), the same as Homebrew's cask `microsoft-office-businesspro`. About 3.3 GB; Microsoft's licence does not
# let anyone pass it on, so no cache has it. A new version of this module pins Microsoft's next release; in the VM
# Microsoft AutoUpdate updates from the image's version (its switch below).
#
# Signing in stays in the VM: Office, Teams and OneDrive sign in themselves (Microsoft's library, the guest's
# Keychain) – omaflake cannot hand them an account. The optional fields fill in what can be filled in beforehand,
# written as the guest user's preferences by `microsoft-365-setup` (JSON on standard input, omaflake's module fields,
# plan B206):
# - email: Office's sign-in sheet (`com.microsoft.office` OfficeActivationEmailAddress, OfficeAutoSignIn – Microsoft:
#   "CFPreferences-compatible")
# - tenant: OneDrive syncs only this organisation's accounts (`com.microsoft.OneDrive` AllowTenantList)
# - known_folders (with tenant): Desktop and Documents into OneDrive (KFMSilentOptIn)
# - autoupdate: `com.microsoft.autoupdate2` HowToCheck AutomaticDownload, or Manual (no updates offered)
# OPEN: whether OneDrive and AutoUpdate read their keys from the user's domain too, not only from /Library/Preferences
# or a configuration profile (Microsoft's pages describe profiles and plists, not the user's domain).
#
# Checked in a VM of a built image (2026-12-17, macOS 27.2.1): every app installed and in the Dock; email, tenant and
# known_folders written as above. Found there: a switch's false was lost (jq's `//`), fixed since. OPEN: signing in,
# a Teams call, whether AutoUpdate honours Manual from the user's domain.
{ lib, pkgs, ... }:

let
  release = "16.115.26112915";
  installer = pkgs.fetchurl {
    name = "Microsoft_365_and_Office_${release}_BusinessPro_Installer.pkg";
    url = "https://res.public.onecdn.static.microsoft/mro1cdnstorage/C1297A47-86C4-4C1F-97FA-950631F94777/MacAutoupdate/Microsoft_365_and_Office_${release}_BusinessPro_Installer.pkg";
    hash = "sha256-AWOTTODeFrmo0eJvYM8LYJWzBluEweJ/XXoiGXM+MHk=";
  };

  setup = pkgs.writeShellApplication {
    name = "microsoft-365-setup";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      usage() {
        cat <<'EOF'
      Usage: microsoft-365-setup --omaflake-setup < values.json

      Writes the hints of omaflake's module fields as this user's preferences – e-mail address and
      tenant ID for the sign-in, Desktop and Documents in OneDrive, Microsoft AutoUpdate on or off.
      omaflake calls it with the VM's values (the New VM form, the VM's settings, omaf settings <vm>):

        {"email": "name@example.com", "tenant": "<tenant ID>", "known_folders": false, "autoupdate": true}

      Signing in stays yours: open Outlook, Word or Teams and sign in with your Microsoft 365 account.
      EOF
      }
      [ "''${1:-}" = --omaflake-setup ] || { usage; [ "''${1:-}" = -h ] || [ "''${1:-}" = --help ]; exit $?; }
      json=$(cat)
      # Not `.[$k] // empty`: jq's // takes false for missing, and a switch's false would be lost
      value() { jq -r --arg k "$1" 'if .[$k] == null then empty else .[$k] | tostring end' <<<"$json"; }
      email=$(value email)
      tenant=$(value tenant)
      known=$(value known_folders)
      auto=$(value autoupdate)
      failed=0

      office=com.microsoft.office
      if [ -z "$email" ]; then
        /usr/bin/defaults delete "$office" OfficeActivationEmailAddress 2>/dev/null || true
        /usr/bin/defaults delete "$office" OfficeAutoSignIn 2>/dev/null || true
      elif [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]]; then
        /usr/bin/defaults write "$office" OfficeActivationEmailAddress -string "$email"
        /usr/bin/defaults write "$office" OfficeAutoSignIn -bool true
        echo "Office's sign-in suggests $email."
      else
        echo "microsoft-365-setup: not an e-mail address: $email" >&2; failed=1
      fi

      onedrive=com.microsoft.OneDrive
      /usr/bin/defaults delete "$onedrive" AllowTenantList 2>/dev/null || true
      /usr/bin/defaults delete "$onedrive" KFMSilentOptIn 2>/dev/null || true
      if [ -n "$tenant" ]; then
        tenant=$(tr '[:upper:]' '[:lower:]' <<<"$tenant")
        if [[ "$tenant" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]; then
          /usr/bin/defaults write "$onedrive" AllowTenantList -dict "$tenant" -bool true
          echo "OneDrive syncs only accounts of tenant $tenant."
          if [ "$known" = true ]; then
            /usr/bin/defaults write "$onedrive" KFMSilentOptIn -string "$tenant"
            echo "OneDrive moves Desktop and Documents into OneDrive after you sign in."
          fi
        else
          echo "microsoft-365-setup: a tenant ID looks like 00000000-0000-0000-0000-000000000000: $tenant" >&2; failed=1
        fi
      elif [ "$known" = true ]; then
        echo "microsoft-365-setup: Desktop and Documents in OneDrive need the tenant ID" >&2; failed=1
      fi

      if [ "$auto" = false ]; then
        /usr/bin/defaults write com.microsoft.autoupdate2 HowToCheck -string Manual
        echo "Microsoft AutoUpdate offers no updates."
      else
        /usr/bin/defaults write com.microsoft.autoupdate2 HowToCheck -string AutomaticDownload
        echo "Microsoft AutoUpdate downloads and installs updates."
      fi
      exit "$failed"
    '';
  };
in
{
  environment.systemPackages = [ setup ];

  # Calls in Teams: in unchained guests apps get the microphone and the camera only when omaflake names them
  # (omaflake plan B210, the image flake's option since 0.9.4); elsewhere Teams asks as usual
  omaflake.privacy.microphone = [ "com.microsoft.teams2" ];
  omaflake.privacy.camera = [ "com.microsoft.teams2" ];

  # Teams does not start with AMFI out of the way (`amfi_get_out_of_my_way=1`, which unchained images set for omaflake's
  # FSKit volumes): dyld refuses its wv2_preload_fix.dylib – "Process violates library's library load constraint".
  # This file asks omaflake to keep AMFI on in an unchained image (omaflake plan B220, from omaflake 0.9.6; older
  # versions ignore it – there `sudo nvram -d boot-args` in the VM and a restart). Unchained stays: SIP off and
  # omaflake's camera; the volumes are in /Volumes, not under Locations. Checked 2026-12-18 in a macOS 27.3 VM: Teams
  # crashed at launch with the argument and started without it.
  environment.etc."omaflake/keep-amfi/microsoft-365".text = ''
    Microsoft Teams (its library load constraint)
  '';

  system.defaults.dock.persistent-apps = lib.mkAfter [
    "/Applications/Microsoft Outlook.app"
    "/Applications/Microsoft Teams.app"
    "/Applications/Microsoft Word.app"
    "/Applications/Microsoft Excel.app"
    "/Applications/Microsoft PowerPoint.app"
  ];

  # Installed once per package: noted in /var/db/omaflake-microsoft-365, installed again only when the module pins
  # another release (activation runs when the image is built). Microsoft AutoUpdate updates the apps in the VM.
  system.activationScripts.postActivation.text = lib.mkAfter ''
    note=/var/db/omaflake-microsoft-365
    if [ ! -d "/Applications/Microsoft Word.app" ] || [ "$(cat "$note" 2>/dev/null)" != "${installer}" ]; then
      echo "Installing Microsoft 365 ${release} (a few minutes)"
      if /usr/sbin/installer -pkg ${installer} -target /; then
        echo "${installer}" > "$note"
      else
        echo "Microsoft 365 was not installed" >&2
      fi
    fi
  '';
}
