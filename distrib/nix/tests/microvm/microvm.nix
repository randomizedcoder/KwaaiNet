# mkVm: one NixOS microVM running services.kwaainet (distrib/nix/modules).
#
# The VM shares the host's /nix/store over 9p, so nothing is copied into an
# image. Its serial console is QEMU's stdio; the lifecycle scripts log it to
# a file.
{
  pkgs, # the host's
  lib,
  nixpkgs,
  microvm,
  constants,
  # { <arch> = kwaainet package for that architecture; } for the available ones
  kwaainetFor,
}:
let
  hostSystem = pkgs.stdenv.hostPlatform.system;
  net = constants.network;

  bootstrapKey = pkgs.runCommand "kwaainet-test-bootstrap.key" { } ''
    echo ${constants.bootstrap.keyBase64} | base64 -d > $out
  '';
  bootstrapAddr = "/ip6/${constants.nodes.a.ip}/tcp/${toString constants.defaults.p2pPort}/p2p/${constants.bootstrap.peerId}";

  # The package set a guest of `arch` is built from (constants.nix, guestPkgs).
  guestPkgsFor =
    arch:
    let
      a = constants.architectures.${arch};
    in
    if a.system == hostSystem then
      pkgs
    else if a.guestPkgs == "native" then
      import nixpkgs { inherit (a) system; }
    else
      import nixpkgs {
        localSystem = hostSystem;
        crossSystem = a.system;
        overlays = [ (import ../../overlays/cross-vm.nix) ];
      };

  # QEMU's seccomp sandbox breaks TCG emulation.
  qemuTcg = pkgs.qemu.override { seccompSupport = false; };

  mkVm =
    {
      arch,
      # A name unique among the VMs that run at once: QEMU's process name and
      # the guest's hostname.
      name,
      # "single" (user-mode network, the default bootstrap list),
      # "bootstrap" (node A on the bridge) or "peer" (a node that dials A).
      role,
      # An entry of constants.nodes; null for "single".
      node ? null,
    }:
    let
      a = constants.architectures.${arch};
      foreign = a.system != hostSystem;
      onBridge = role != "single";
      mac = if onBridge then node.mac else "02:00:00:c0:aa:01";
    in
    nixpkgs.lib.nixosSystem {
      modules = [
        microvm.nixosModules.microvm
        ../../modules
        (
          { config, ... }:
          {
            nixpkgs.pkgs = guestPkgsFor arch;
            system.stateVersion = "25.11";
            networking.hostName = name;

            # Less to build, which matters most for a cross-built guest.
            documentation.enable = false;
            security.polkit.enable = false;
            programs.command-not-found.enable = false;
            fonts.fontconfig.enable = false;
            nix.enable = false;
            xdg.mime.enable = false;
            hardware.enableRedistributableFirmware = false;
            boot.supportedFilesystems = lib.mkForce [ "ext4" ];

            microvm = {
              hypervisor = "qemu";
              mem = constants.defaults.ram;
              vcpu = constants.defaults.vcpus;
              # null: KVM with the host's CPU. Otherwise TCG emulating this one.
              cpu = if foreign then a.qemuCpu else null;
              shares = [
                {
                  tag = "ro-store";
                  source = "/nix/store";
                  mountPoint = "/nix/.ro-store";
                  proto = "9p";
                }
              ];
              interfaces = [
                (
                  if onBridge then
                    {
                      type = "tap";
                      id = node.tap;
                      inherit mac;
                    }
                  else
                    {
                      type = "user";
                      id = "user0";
                      inherit mac;
                    }
                )
              ];
              forwardPorts = lib.optional (!onBridge) {
                from = "host";
                host.address = "127.0.0.1";
                host.port = a.sshPort;
                guest.port = 22;
              };
              qemu = {
                serialConsole = true;
                extraArgs = [
                  "-name"
                  "${name},process=${name}"
                ]
                # The runner passes the kernel command line only for x86_64
                # and aarch64, and riscv64 boots through OpenSBI. With the
                # runner's reboot=t panic=-1, so a panic ends QEMU (-no-reboot)
                # instead of hanging until a test times out.
                ++ lib.optionals (arch == "riscv64") [
                  "-bios"
                  "default"
                  "-append"
                  (toString (
                    config.microvm.kernelParams
                    ++ [
                      "reboot=t"
                      "panic=-1"
                    ]
                  ))
                ];
              }
              // lib.optionalAttrs (a.qemuMachine != null) { machine = a.qemuMachine; }
              // lib.optionalAttrs foreign {
                machineOpts = {
                  accel = "tcg";
                };
                package = qemuTcg;
              };
            }
            // lib.optionalAttrs foreign {
              # QEMU runs on the host, not in the guest's package set.
              vmHostPackages = pkgs;
            };

            boot.kernelParams = lib.optional (arch == "riscv64") "console=${a.console}";
            # Everything to the console log, including what systemd-shutdown
            # waits on: the log is all a failed run leaves behind.
            boot.consoleLogLevel = 7;

            services.kwaainet = {
              enable = true;
              package = kwaainetFor.${arch};
              openFirewall = true;
              extraArgs = [ "--no-gpu" ];
              settings = {
                port = constants.defaults.p2pPort;
              }
              // lib.optionalAttrs onBridge {
                # The bridge is unique-local space, which the node does not
                # advertise unless told the network is a sealed one.
                only_global_ips = false;
              }
              // lib.optionalAttrs (role == "bootstrap") {
                # A bootstrap dials nobody and does not announce itself; the
                # others come to it (node.rs, the bootstrap_peers fallback).
                announce_self = false;
                initial_peers = [ ];
                identity_key = "${bootstrapKey}";
              }
              // lib.optionalAttrs (role == "peer") {
                initial_peers = [ bootstrapAddr ];
              };
            };

            # Static addresses: no DHCP or router advertisements to wait for.
            networking.useDHCP = false;
            networking.useNetworkd = true;
            systemd.network.networks."10-test" = {
              matchConfig.MACAddress = mac;
              networkConfig = {
                DHCP = "no";
                IPv6AcceptRA = false;
              };
              address = if onBridge then [ "${node.ip}/${toString net.prefixLength}" ] else [ "10.0.2.15/24" ]; # QEMU user-mode network
              # On the user-mode network, a route out, so that what stops a
              # dial to the internet is the egress filter below and the
              # test of it means something. The bridge has no way out.
              gateway = lib.optional (!onBridge) "10.0.2.2";
            };

            # The VM may talk to the test network and nothing else: no public
            # bootstrap peers, no map.kwaai.ai. A refusal rather than a drop,
            # so a dial to the internet fails at once instead of hanging.
            networking.nftables.enable = true;
            networking.nftables.tables.kwaainet-test-egress = {
              family = "inet";
              content = ''
                chain output {
                  type filter hook output priority filter; policy accept;
                  oifname "lo" accept
                  ct state established,related accept
                  meta l4proto ipv6-icmp accept
                  ip6 daddr { ${net.prefix}, fe80::/10, ff02::/16 } accept
                  counter reject
                }
              '';
            };

            services.openssh = {
              enable = true;
              settings = {
                PermitRootLogin = "yes";
                PasswordAuthentication = true;
                KbdInteractiveAuthentication = true;
              };
            };
            users.users.root.password = constants.defaults.sshPassword;
          }
        )
      ];
    };
in
{
  inherit mkVm bootstrapAddr;
}
