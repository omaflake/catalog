# The agent of uflosc, built from its source: github.com/uflosc/uflosc, AGPL-3.0-or-later. The same file in both modules
# (nixos and macos); scripts/pin-omaflake-module.sh in uflosc/uflosc writes the revision and the hashes.
{ lib, rustPlatform, fetchzip }:

let
  rev = "bfe7ae3ecc4766d867f008f6b4d138df65a3cdda8f683f2d271ae5b049650465";
in
rustPlatform.buildRustPackage {
  pname = "uflosc-agent";
  version = "0-unstable-${lib.substring 0 8 rev}";

  src = fetchzip {
    url = "https://github.com/uflosc/uflosc/archive/${rev}.tar.gz";
    hash = "sha256-CxwCNyKCUlrC/pdXmSyaHm59phWlohniGH5J3DdDpDM=";
  };
  cargoHash = "sha256-WNdfy3iaX+rUkvsITWbuHB2HCsTUEuBnOJ9a6M6Qh8o=";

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
