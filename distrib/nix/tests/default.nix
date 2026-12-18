# Test orchestration — exposes checks (sandboxed) and runnable test scripts.
{
  pkgs,
  kwaainet,
  containers ? { },
  crossTests ? { },
  # The flake's nixosModules.default; null skips the VM test.
  nixosModule ? null,
}:

let
  lib = pkgs.lib;
  smoke = import ./smoke.nix { inherit pkgs kwaainet; };
  twoNode = import ./two-node.nix { inherit pkgs kwaainet; };
  containerTest = import ./containers.nix { inherit pkgs containers; };

  # The NixOS VM test. On Linux the VM runs under KVM. On darwin the guest is
  # the matching Linux system, built by a Linux builder, and runs under QEMU
  # with Apple's hypervisor (the `apple-virt` system feature).
  nixosModuleTest = lib.optionalAttrs (nixosModule != null) {
    test-nixos-module = import ./nixos-module.nix { inherit pkgs nixosModule; };
  };
in
{
  # Sandboxed checks — run via `nix flake check`
  checks = {
    kwaainet-smoke = smoke;
  }
  # In `nix flake check` on Linux only: on darwin it needs a Linux builder.
  // lib.optionalAttrs (pkgs.stdenv.hostPlatform.isLinux && nixosModuleTest != { }) {
    nixos-module = nixosModuleTest.test-nixos-module;
  };

  # Runnable test scripts — run via `nix run .#test-<name>`
  packages = {
    test-two-node = twoNode;
  }
  // lib.optionalAttrs (containers != { }) {
    test-containers = containerTest;
  }
  // nixosModuleTest
  // crossTests;
}
