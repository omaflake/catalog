# The agent of uflosc on macOS: `uflosc-agent` as a launch agent of the guest user, whom omaflake logs in at every
# start. Which cloud it joins is not in the image: omaflake asks for the invite in the New VM form and the VM's settings
# and hands it to `uflosc-agent --omaflake-setup`, which joins and keeps the agent's key in
# ~/.local/state/uflosc-agent. The agent waits until then and takes a new cloud or a changed switch over by itself.
#
# The link into the networks of the cloud needs root: `uflosc-agent link` is a daemon of its own, which runs wireguard-go
# and keeps the link as the agent writes it down, and the names of the other machines in /etc/hosts.
{ config, lib, pkgs, settings, ... }:

let
  agent = pkgs.callPackage ./agent.nix { };
in
{
  environment.systemPackages = [ agent ];

  launchd.daemons.uflosc-machine-link.serviceConfig = {
    ProgramArguments = [
      "/usr/local/libexec/omaflake" "/bin/sh" "-c"
      "/bin/wait4path /nix/store && exec ${lib.getExe agent} --state /Users/${settings.user}/.local/state/uflosc-agent link"
    ];
    EnvironmentVariables.PATH = "${lib.makeBinPath [ pkgs.wireguard-go pkgs.wireguard-tools ]}:/usr/bin:/bin:/usr/sbin:/sbin";
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 5;
    StandardOutPath = "/var/log/uflosc-machine-link.log";
    StandardErrorPath = "/var/log/uflosc-machine-link.log";
  };

  launchd.user.agents.uflosc-agent.serviceConfig = {
    # Through omaflake's own start, so macOS names the background item "omaflake", not "sh"; the store is a volume of
    # its own and may come later than the login.
    ProgramArguments = [
      "/usr/local/libexec/omaflake" "/bin/sh" "-c"
      "/bin/wait4path /nix/store && exec ${lib.getExe agent} run"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 10;
    StandardOutPath = "/tmp/uflosc-agent.log";
    StandardErrorPath = "/tmp/uflosc-agent.log";
  };
}
