# The agent of uflosc on NixOS: `uflosc-agent` as a user service, from the start of the VM on. Which cloud it joins is
# not in the image: omaflake asks for the invite in the New VM form and the VM's settings and hands it to
# `uflosc-agent --omaflake-setup`, which joins and keeps the agent's key in ~/.local/state/uflosc-agent. The service
# waits until then and takes a new cloud or a changed switch over by itself.
#
# A user service with lingering, not a system service: the agent needs no more rights than the guest user, and what it
# changes belongs to them. Only the link into the networks of the cloud needs root: `uflosc-agent link` keeps it as the
# agent writes it down, and the names of the other machines in /etc/hosts – a file for that, not a link into the store.
{ config, lib, pkgs, settings, ... }:

let
  agent = pkgs.callPackage ./agent.nix { };
in
{
  environment.systemPackages = [ agent ];

  users.users.${settings.user}.linger = true;

  # The keys of the cloud are in ~/.ssh/authorized_keys, in a part of their own.
  services.openssh.authorizedKeysInHomedir = true;

  environment.etc.hosts.mode = "0644";
  boot.kernelModules = [ "wireguard" ];
  networking.networkmanager.unmanaged = [ "interface-name:uflosc-wg" ];
  systemd.services.uflosc-machine-link = {
    description = "The link of this machine into its networks of uflosc";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];
    path = [ pkgs.iproute2 pkgs.wireguard-tools ];
    serviceConfig = {
      ExecStart = "${lib.getExe agent} --state ${config.users.users.${settings.user}.home}/.local/state/uflosc-agent link";
      StateDirectory = "uflosc-machine";
      StateDirectoryMode = "0755";
      Restart = "always";
      RestartSec = 5;
      CapabilityBoundingSet = [ "CAP_NET_ADMIN" "CAP_DAC_READ_SEARCH" ];
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectHome = "read-only";
      ProtectSystem = true;
      RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_NETLINK" "AF_UNIX" ];
    };
  };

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
