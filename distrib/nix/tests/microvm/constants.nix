# Shared constants for the microVM lifecycle tests: the test network, ports,
# architectures, variants and timeouts.
rec {
  # The TAP bridge the multi-VM variants share (network-setup.nix). It has no
  # uplink: the host does no NAT or forwarding for it, so the VMs reach each
  # other and the host, and nothing else.
  network = {
    bridge = "kwaaibr0";
    prefixLength = 64;
    prefix = "fd00:c0aa:1::/64"; # unique-local; "c0aa" for KwaaiNet
    host = "fd00:c0aa:1::1"; # the bridge's address on the host
  };

  # The multi-VM variants' nodes, in start order. `a` is the bootstrap.
  nodes = {
    a = {
      ip = "fd00:c0aa:1::a";
      tap = "kwaitap0";
      mac = "02:00:00:c0:aa:0a";
    };
    b = {
      ip = "fd00:c0aa:1::b";
      tap = "kwaitap1";
      mac = "02:00:00:c0:aa:0b";
    };
    c = {
      ip = "fd00:c0aa:1::c";
      tap = "kwaitap2";
      mac = "02:00:00:c0:aa:0c";
    };
    d = {
      ip = "fd00:c0aa:1::d";
      tap = "kwaitap3";
      mac = "02:00:00:c0:aa:0d";
    };
  };

  # Node A's identity, fixed so the other nodes can list it in initial_peers
  # at build time. A throwaway test key: it is in the Nix store, readable by
  # anyone, and identifies nothing outside these tests.
  bootstrap = {
    keyBase64 = "CAESQA+bQ502EroUWslWmz8CCyFpTIpAahuvuIw9YXDHyXqZZ7HFQ6PwAp0KtlfkmV8L23D1PUAo54kz+i8IN+2C21s=";
    peerId = "12D3KooWGo9PADdyusDgsgFVNrkf1SV2HUY4wKxUCdULBc2eBcKU";
  };

  defaults = {
    # Not 2048: QEMU hangs at exactly 2 GiB (microvm.nix issue 171).
    ram = 1536;
    vcpus = 2;
    sshPassword = "kwaainet";
    p2pPort = 15580;
  };

  # A guest whose system is the host's runs under KVM; any other runs under
  # QEMU's TCG emulation. `guestPkgs` says how a foreign guest's NixOS is
  # built: "native" uses that system's own package set (binary-cached; needs
  # an emulated or remote builder for it, e.g. boot.binfmt.emulatedSystems),
  # "cross" cross-compiles it from the host (nothing cached, a long first
  # build, no emulated builder needed).
  architectures = {
    x86_64 = {
      system = "x86_64-linux";
      crossTarget = null; # never foreign: cross.nix only runs on x86_64 hosts
      guestPkgs = "native";
      qemuMachine = null; # microvm.nix's default for the system
      qemuCpu = null; # KVM: the host's CPU
      console = "ttyS0";
      sshPort = 15522;
      timeScale = 1;
    };
    aarch64 = {
      system = "aarch64-linux";
      crossTarget = "aarch64-linux-gnu";
      guestPkgs = "native";
      qemuMachine = null;
      qemuCpu = "cortex-a72";
      console = "ttyAMA0";
      sshPort = 15622;
      timeScale = 4;
    };
    riscv64 = {
      system = "riscv64-linux";
      crossTarget = "riscv64-linux-gnu";
      guestPkgs = "cross";
      qemuMachine = "virt";
      qemuCpu = "rv64";
      console = "ttyS0";
      sshPort = 15722;
      timeScale = 8;
    };
  };

  # How many VMs each variant runs, and how they are networked. The
  # single-node variant uses QEMU's user-mode network and needs no host setup;
  # the others need the TAP bridge.
  variants = {
    single-node = {
      size = 1;
      networking = "user";
    };
    two-node = {
      size = 2;
      networking = "tap";
    };
    four-node = {
      size = 4;
      networking = "tap";
    };
  };

  # Seconds, under KVM. Multiplied by the architecture's timeScale.
  timeouts = {
    boot = 120; # VM start to SSH answering
    nodeRunning = 300; # kwaainet.service start to "node running"
    peers = 120; # a node to see the peers it should
    stop = 60; # a service stop or restart
    exit = 90; # poweroff to the QEMU process gone
  };
}
