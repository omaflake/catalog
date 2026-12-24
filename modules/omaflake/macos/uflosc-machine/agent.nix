# The agent of uflosc, built from its source: github.com/uflosc/uflosc, AGPL-3.0-or-later. The same file in both modules
# (nixos and macos); scripts/pin-omaflake-module.sh in uflosc/uflosc writes the revision and the hashes.
{ lib, rustPlatform, fetchzip }:

let
  rev = "3731e6b4a93a9d9ae4b857c24d5d892950be14749fe9423737862ecc1bcfd884";
in
rustPlatform.buildRustPackage {
  pname = "uflosc-agent";
  version = "0-unstable-${lib.substring 0 8 rev}";

  src = fetchzip {
    url = "https://github.com/uflosc/uflosc/archive/${rev}.tar.gz";
    hash = "sha256-ZYRtfe456uyQM/BMDKr+LuLUs/FWwlmsI86FU0T6yz4=";
  };
  cargoHash = "sha256-5SSjaPufyzGO0q2J4j0WPNB5cOyNflaL5gpMHrdu3wU=";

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
