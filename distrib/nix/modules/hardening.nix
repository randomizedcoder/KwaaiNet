# systemd sandboxing for the kwaainet service, merged into its serviceConfig.
#
# Everything here was checked against what a CPU node does at run time: the
# NixOS test (distrib/nix/tests/nixos-module.nix) boots the service with these
# settings and fails if it does not come up. Things a node legitimately needs,
# and which are therefore *not* restricted:
#
#   - AF_NETLINK: libp2p watches interface changes over rtnetlink (if-watch).
#   - /proc: hardware detection reads /proc/meminfo and /proc/cpuinfo, so
#     there is no ProcSubset=pid.
#   - Any TCP/UDP bind: the P2P port, an ephemeral gRPC port, mDNS on 5353
#     and QUIC when enabled, so there is no SocketBindAllow list.
#
# A GPU node needs /dev/nvidia* and executable mappings for the CUDA driver:
# override PrivateDevices and MemoryDenyWriteExecute there. GPU detection also
# runs `nvidia-smi` from PATH, which the unit's PATH does not include: add the
# driver's package to `systemd.services.kwaainet.path`. Likewise `ollama` if
# the node is to manage an Ollama server.
{
  NoNewPrivileges = true;
  ProtectSystem = "strict";
  ProtectHome = true;
  ProtectKernelTunables = true;
  ProtectKernelModules = true;
  ProtectKernelLogs = true;
  ProtectControlGroups = true;
  ProtectHostname = true;
  ProtectClock = true;
  ProtectProc = "invisible";
  PrivateDevices = true;
  PrivateTmp = true;
  PrivateIPC = true;
  RestrictRealtime = true;
  RestrictSUIDSGID = true;
  RestrictNamespaces = true;
  LockPersonality = true;
  MemoryDenyWriteExecute = true;
  RemoveIPC = true;
  KeyringMode = "private";
  UMask = "0077";

  # An empty string drops every capability. An empty *list* would emit no
  # directive at all, which leaves systemd's default of all capabilities.
  CapabilityBoundingSet = "";
  AmbientCapabilities = "";

  RestrictAddressFamilies = [
    "AF_INET"
    "AF_INET6"
    "AF_UNIX"
    "AF_NETLINK"
  ];

  SystemCallArchitectures = "native";
  SystemCallFilter = [
    "@system-service"
    "~@privileged"
  ];
  # Refuse a filtered call rather than kill the process with SIGSYS, so an
  # unexpected syscall shows up as an error in the journal, not a crash loop.
  SystemCallErrorNumber = "EPERM";

  # Every executable lives in /nix/store.
  NoExecPaths = [ "/" ];
  ExecPaths = [ "/nix/store" ];
}
