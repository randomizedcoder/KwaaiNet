# MicroVM lifecycle tests: kwaainet as a NixOS service in real VMs, alone and
# in a two- or four-node network. Linux hosts only; not part of
# `nix flake check`, because they need /dev/kvm, a TAP bridge set up with
# sudo, and (for the other architectures) minutes to hours of emulation.
#
#   nix run .#kwaainet-lifecycle-test-x86_64-single-node
#   sudo nix run .#kwaainet-microvm-network-setup     # once, for the next two
#   nix run .#kwaainet-lifecycle-test-x86_64-four-node
#   nix run .#kwaainet-lifecycle-test-aarch64-all
#
# See distrib/nix/README.md.
{
  pkgs,
  lib,
  nixpkgs,
  microvm,
  kwaainet,
  # The flake's cross targets ({ aarch64-linux-gnu = { kwaainet, ... }; ... }).
  crossTargets ? { },
}:
let
  constants = import ./constants.nix;
  hostSystem = pkgs.stdenv.hostPlatform.system;

  # The host's own architecture runs its native build; another runs the cross
  # build for it, where the flake has one.
  kwaainetFor = lib.concatMapAttrs (
    arch: a:
    if a.system == hostSystem then
      { ${arch} = kwaainet; }
    else
      lib.optionalAttrs (a.crossTarget != null && crossTargets ? ${a.crossTarget}) {
        ${arch} = crossTargets.${a.crossTarget}.kwaainet;
      }
  ) constants.architectures;
  arches = builtins.attrNames kwaainetFor;
  hostArch = lib.findFirst (
    arch: constants.architectures.${arch}.system == hostSystem
  ) (throw "no microVM architecture for ${hostSystem}") arches;

  inherit
    (import ./microvm.nix {
      inherit
        pkgs
        lib
        nixpkgs
        microvm
        constants
        kwaainetFor
        ;
    })
    mkVm
    ;

  networkSetup = import ./network-setup.nix { inherit pkgs constants; };

  lifecycle = import ./lifecycle {
    inherit
      pkgs
      lib
      constants
      mkVm
      arches
      hostArch
      ;
    networkCheck = networkSetup.check;
  };
in
{
  # Emulated architectures; see lifecycle/default.nix.
  legacyPackages = lifecycle.foreignPackages;

  packages = lifecycle.packages // {
    kwaainet-microvm-check-host = networkSetup.check;
    kwaainet-microvm-network-setup = networkSetup.setup;
    kwaainet-microvm-network-teardown = networkSetup.teardown;
  };
}
