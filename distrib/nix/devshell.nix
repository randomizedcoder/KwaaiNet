# Development shell — provides the full toolchain for hacking on KwaaiNet.
{ pkgs, packages }:

let
  asciiArt = import ./shell-functions/ascii-art.nix { };

  # Keep in step with the Makefile and flake outputs; distrib/nix/README.md
  # has the detail.
  help = pkgs.writeShellScriptBin "kwaainet-help" ''
    cat <<'EOF'
    KwaaiNet developer reference (distrib/nix/README.md has the detail)

    Rust (from core/)
      cargo build -p kwaainet          build the CLI
      cargo test --all                 unit tests
      make ci-check                    fmt + clippy + tests, as CI runs them

    Nix builds (each to its own result-* link)
      make kwaainet                    the kwaainet package
      make containers                  OCI images (Linux): ./result-... | docker load
      make cross                       aarch64/x86_64-musl/riscv64 (x86_64-linux)
      make k8s-manifests               Kubernetes manifests (kwaainet.yaml)

    Tests
      make check                       nix flake check: smoke, clippy, tests, NixOS module, lint
      make test                        two-node integration test
      make test-containers             image tests (podman or docker)
      make test-nixos                  NixOS module VM test
      make test-k8s                    the manifests in k3s, in a VM
      make test-cross                  cross binaries under QEMU
      make network-setup               TAP bridge for the multi-node microVM tests (sudo, once)
      make test-lifecycle              microVM lifecycle tests, this host's architecture
      make test-everything             check, test, containers, cross, k8s, lifecycle in series

    Housekeeping
      make fmt                         format the Nix files
      nix flake update                 update flake inputs
      make clean                       remove result-* links
    EOF
  '';
in
pkgs.mkShell {
  name = "kwaainet-dev";

  nativeBuildInputs = packages.nativeBuildInputs ++ packages.devTools ++ [ help ];

  inherit (packages) buildInputs;

  RUST_SRC_PATH = "${pkgs.rustPlatform.rustLibSrc}";

  shellHook = ''
    ${asciiArt}
    echo "  cargo build       build kwaainet (from core/)"
    echo "  cargo test --all  run unit tests"
    echo "  nix build         build the Nix package"
    echo "  nix flake check   run Nix checks"
    echo "  kwaainet-help     every make target and test"
  '';
}
