# The agent of uflosc, built from its source: github.com/uflosc/uflosc, AGPL-3.0-or-later. The same file in both modules
# (nixos and macos); scripts/pin-omaflake-module.sh in uflosc/uflosc writes the revision and the hashes.
{ lib, rustPlatform, fetchzip }:

let
  rev = "4b280deafc14b6f83410461fc3884d96bf1776047ee97008fe2f5505af368d44";
in
rustPlatform.buildRustPackage {
  pname = "uflosc-agent";
  version = "0-unstable-${lib.substring 0 8 rev}";

  src = fetchzip {
    url = "https://github.com/uflosc/uflosc/archive/${rev}.tar.gz";
    hash = "sha256-r/270H9V7zkWa6GzpYGENcG9Og7ehP+4FGcLfODrwzM=";
  };
  cargoHash = "sha256-KGxLEKNdeTZ9yg7cOWE7hD04xURAYiOdxLKpwmqbYtE=";

  cargoBuildFlags = [ "-p" "uflosc-agent" ];
  # The tests start a whole cloud; uflosc's own CI runs them.
  doCheck = false;

  meta = {
    description = "Makes a virtual machine known to a uflosc cloud and applies its settings";
    homepage = "https://uflosc.org";
    license = lib.licenses.agpl3Plus;
    mainProgram = "uflosc-agent";
  };
}
