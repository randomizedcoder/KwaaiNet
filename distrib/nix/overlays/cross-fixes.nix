# Overlay to disable tests known to fail under cross-compilation.
#
# Some nixpkgs packages have test suites that don't work when cross-compiling
# (e.g., they try to run target-arch binaries on the build host).  This overlay
# disables those tests so the cross build succeeds.
#
# nixpkgs applies overlays to every package-set stage, including
# buildPackages — the native tools that run on the build machine. Overriding
# libuv there changes native cmake's hash, and with it everything cmake
# builds (llvm, rustc's deps, x265, ...), so none of it comes from
# cache.nixos.org. Only override the stage whose packages run on the target.
#
# Start minimal — add more overrides as cross-compilation reveals failures.
final: prev:
if prev.stdenv.hostPlatform.config == prev.stdenv.buildPlatform.config then
  { }
else
  {
    boehmgc = prev.boehmgc.overrideAttrs (old: {
      doCheck = false;
    });
    libuv = prev.libuv.overrideAttrs (old: {
      doCheck = false;
    });
  }
