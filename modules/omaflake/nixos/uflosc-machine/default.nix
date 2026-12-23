# The agent of uflosc on NixOS: `uflosc-agent` as a user service, from the start of the VM on. Which cloud it joins is
# not in the image: omaflake asks for the invite in the New VM form and the VM's settings and hands it to
# `uflosc-agent --omaflake-setup`, which joins and keeps the agent's key in ~/.local/state/uflosc-agent. The service
# waits until then and takes a new cloud or a changed switch over by itself.
#
# A user service with lingering, not a system service: the agent needs no more rights than the guest user, and what it
# changes belongs to them.
{ config, lib, pkgs, settings, ... }:

let
  agent = pkgs.callPackage ./agent.nix { };
in
{
  environment.systemPackages = [ agent ];

  users.users.${settings.user}.linger = true;

  # The keys of the cloud are in ~/.ssh/authorized_keys, in a part of their own.
  services.openssh.authorizedKeysInHomedir = true;

  systemd.user.services.uflosc-agent = {
    description = "uflosc agent";
    wantedBy = [ "default.target" ];
    unitConfig.ConditionUser = settings.user;
    serviceConfig = {
      ExecStart = "${lib.getExe agent} run";
      Restart = "always";
      RestartSec = 10;
    };
  };
}
