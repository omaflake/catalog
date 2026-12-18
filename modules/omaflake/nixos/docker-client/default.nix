# SPDX-License-Identifier: MIT
# Module: docker-client (NixOS) – the docker command, Compose and Buildx, for the Docker engine of another VM (module docker).
#
# The engine is reached on this VM's localhost: an omaflake tunnel (omaflake plan B224) puts port 2375 of the Docker VM
# there – on the Networks page "New Tunnel …", or `omaf tunnels add <this VM> <docker VM> 2375`; both VMs must be in one
# omaflake network. Bind mounts name paths on the Docker VM: give both VMs the same volume under the
# same name, then /Volumes/<name>/… is the same path in both (omaflake plan B187).
{ pkgs, ... }:

{
  environment.systemPackages = [ pkgs.docker-client pkgs.docker-compose pkgs.docker-buildx ];
  environment.sessionVariables.DOCKER_HOST = "tcp://127.0.0.1:2375";
}
