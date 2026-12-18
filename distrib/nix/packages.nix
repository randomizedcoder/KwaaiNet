# Shared dependency definitions — single source of truth for build and dev inputs.
{ pkgs }:
{
  nativeBuildInputs = with pkgs; [
    pkg-config
    # kwaai-rpc's build.rs uses tonic-build against kwaai.proto; it only
    # falls back to downloading protoc over the network (which the Nix
    # sandbox blocks) when `protoc` isn't already on PATH.
    protobuf
  ];

  # On Darwin the stdenv already carries the macOS SDK (`apple-sdk`), which
  # provides Security, SystemConfiguration, CoreFoundation and Metal; the
  # old per-framework `darwin.apple_sdk.frameworks` stubs are gone.
  buildInputs = with pkgs; [
    openssl
  ];

  devTools =
    with pkgs;
    [
      cargo
      rustc
      rustfmt
      clippy
      rust-analyzer
      nixfmt
    ]
    # jp2a is marked broken on Darwin, and nix develop refuses to evaluate a
    # broken package; leave it out wherever it is unavailable.
    ++ lib.optional jp2a.meta.available jp2a;
}
