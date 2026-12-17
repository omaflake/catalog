# SPDX-License-Identifier: MIT
# Module: google-drive (NixOS) – Google Drive as ~/GoogleDrive through rclone (free software; Google has no Drive app
# for Linux). `google-drive-setup` makes rclone's remote "google-drive" (Google's sign-in in the browser, rclone's
# own OAuth client – shared by all rclone users and rate-limited; rclone's docs say how to use one's own) and starts
# the user service that mounts it, at every login from then on. The remote's token lives in the user's
# ~/.config/rclone/rclone.conf – in an ephemeral VM it is gone after a start, like any sign-in.
{ pkgs, ... }:

let
  mountpoint = "%h/GoogleDrive";
  setup = pkgs.writeShellApplication {
    name = "google-drive-setup";
    runtimeInputs = [ pkgs.rclone pkgs.systemd ];
    text = ''
      if rclone listremotes | grep -qx 'google-drive:'; then
        echo "Google Drive is set up already – rclone config reconnect google-drive: signs in again."
      else
        echo "Google's sign-in opens in the browser."
        rclone config create google-drive drive scope=drive
      fi
      systemctl --user restart google-drive
      echo "Your Drive is at ~/GoogleDrive."
    '';
  };
in
{
  programs.fuse.enable = true;
  environment.systemPackages = [ pkgs.rclone setup ];

  systemd.user.services.google-drive = {
    description = "Google Drive at ~/GoogleDrive (rclone)";
    wantedBy = [ "default.target" ];
    after = [ "network-online.target" ];
    unitConfig.ConditionPathExists = "%h/.config/rclone/rclone.conf";
    serviceConfig = {
      Type = "notify";
      ExecStartPre = "${pkgs.coreutils}/bin/mkdir -p ${mountpoint}";
      ExecStart = "${pkgs.rclone}/bin/rclone mount google-drive: ${mountpoint} --vfs-cache-mode full";
      ExecStop = "/run/wrappers/bin/fusermount3 -u ${mountpoint}";
      Environment = [ "PATH=/run/wrappers/bin" ];
      Restart = "on-failure";
      RestartSec = 10;
    };
  };
}
