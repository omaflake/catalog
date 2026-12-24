# SPDX-License-Identifier: MIT
# GitHub's runner in the version of this file: nixpkgs' package (its patches for the Nix store, its install check) with
# the release's source and NuGet packages. GitHub stops giving jobs to a runner some weeks after a newer release, and
# this one cannot update itself (it is in the Nix store) – the nixpkgs in omaflake's image flake may be older than that.
# When it has this version or a newer one, that is taken. The same files, runner.nix and deps.json, are in both modules
# (nixos and macos).
#
# A new release: set `version`, put lib.fakeHash into `hash` and take the one Nix names; then write deps.json with the
# script `nix build --impure --expr 'with import <nixpkgs> { }; (callPackage ./runner.nix { }).fetch-deps'` makes
# (`./result "$PWD/deps.json"`).
#
# No cache has it, so building the image compiles it (about two minutes). Its tests are left out (GitHub's CI runs
# them; nixpkgs skips dozens that do not work in its build). Checked 2026-12-25 with omaflake 0.9.7's nixpkgs: built on
# aarch64-darwin and aarch64-linux. OPEN: built on x86_64-linux (only evaluated).
{ lib, github-runner, buildDotnetModule, fetchFromGitHub }:

let
  version = "2.339.1";
in
if lib.versionAtLeast github-runner.version version then github-runner else
github-runner.override {
  # Through the function's argument, not overrideAttrs: that does not reach nugetDeps
  buildDotnetModule = package: buildDotnetModule (finalAttrs: package finalAttrs // {
    inherit version;
    src = fetchFromGitHub {
      owner = "actions";
      repo = "runner";
      tag = "v${version}";
      hash = "sha256-3PG+rNz7YefXhp/O8AJDP2UOdRJ2RxPBBOidb56qXaA=";
      leaveDotGit = true;
      postFetch = ''
        git -C $out rev-parse HEAD > $out/.git-revision
        rm -rf $out/.git
      '';
    };
    nugetDeps = ./deps.json;
    doCheck = false;
  });
}
