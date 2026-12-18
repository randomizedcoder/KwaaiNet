# NixOS module: run a KwaaiNet node as a system service.
#
#   imports = [ kwaainet.nixosModules.default ];
#   services.kwaainet = {
#     enable = true;
#     openFirewall = true;
#     settings = {
#       port = 8080;
#       public_name = "my-node";
#     };
#   };
#
# State lives in /var/lib/kwaainet (KWAAINET_HOME): config.yaml, the identity
# key, run/ and logs/. The control socket is /run/kwaainet/control.sock
# (KWAAINET_SOCKET); the default, /tmp/kwaai-p2pd.sock, would be inside the
# unit's private /tmp where no other process can reach it. To use the CLI
# against the running node, as root:
#
#   kwaainetctl status
#   kwaainetctl p2p peers list
#
# `settings` is written into config.yaml before every start. Keys set here win
# over the file; keys not set here keep what is there, because the file is
# also written by operators (`kwaainetctl config set`, with the node stopped)
# and by the node's shard server when it rebalances. Removing a key from
# `settings` therefore leaves its last value in the file. Any key config.yaml
# accepts can go in `settings` — see `kwaainet config --help`. A value the node
# cannot parse stops the service before it starts; a misspelt key is ignored,
# as it would be in config.yaml itself.
{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.services.kwaainet;
  stateDir = "/var/lib/kwaainet";
  yaml = pkgs.formats.yaml { };
  managedConfig = yaml.generate "kwaainet-managed.yaml" cfg.settings;
  runtimeDir = "/run/kwaainet";
  kwaainet = lib.getExe' cfg.package "kwaainet";

  env = {
    KWAAINET_HOME = stateDir;
    KWAAINET_SOCKET = "${runtimeDir}/control.sock";
    # The store path is read-only and the package is updated by rebuilding
    # the system, not by the node replacing its own binary.
    KWAAINET_NO_AUTO_UPDATE = "1";
  };

  # The CLI as the service user, with the variables above. Anything added to
  # `systemd.services.kwaainet.environment` elsewhere does not reach it.
  kwaainetctl = pkgs.writeShellScriptBin "kwaainetctl" ''
    exec ${lib.getExe' pkgs.util-linux "runuser"} -u kwaainet -- \
      ${lib.getExe' pkgs.coreutils "env"} ${
        lib.concatStringsSep " " (lib.mapAttrsToList (n: v: lib.escapeShellArg "${n}=${v}") env)
      } \
      ${kwaainet} "$@"
  '';

  # `setup` creates config.yaml with defaults (only if it is missing), plus
  # run/ and logs/. The merge then lays `settings` over the file: yq's `*`
  # merges maps recursively and replaces lists, so `initial_peers` set here is
  # the whole list rather than an addition to the shipped bootstrap peers.
  # The merged file is parsed (`config show`) in a scratch KWAAINET_HOME first
  # and only then moved over config.yaml, so a value the node cannot read
  # stops the unit and leaves the real file as it was. Merged in place, the
  # bad value would stay in config.yaml after the setting was fixed or removed.
  preStart = pkgs.writeShellScript "kwaainet-pre-start" ''
    set -euo pipefail
    ${kwaainet} setup >/dev/null
    cfg="$KWAAINET_HOME/config.yaml"
    scratch="$(mktemp -d)"
    trap 'rm -r -- "$scratch"' EXIT
    ${lib.getExe pkgs.yq-go} '. *= load("${managedConfig}")' "$cfg" > "$scratch/config.yaml"
    if ! KWAAINET_HOME="$scratch" ${kwaainet} config show >/dev/null; then
      echo "services.kwaainet.settings: the merged config.yaml does not parse (error above); $cfg is unchanged" >&2
      exit 1
    fi
    cp "$scratch/config.yaml" "$cfg.new"
    mv "$cfg.new" "$cfg"
  '';
in
{
  options.services.kwaainet = {
    enable = lib.mkEnableOption "the KwaaiNet node";

    package = lib.mkOption {
      type = lib.types.package;
      description = ''
        The kwaainet package. The flake's `nixosModules.default` sets this to
        its own `kwaainet` for the host's system.
      '';
    };

    settings = lib.mkOption {
      type = lib.types.submodule {
        freeformType = yaml.type;
        options = {
          port = lib.mkOption {
            # The unit has no capabilities, so it cannot bind below 1024.
            type = lib.types.ints.between 1024 65535;
            default = 8080;
            description = "P2P listen port: TCP, and UDP for QUIC unless `enable_quic` is false.";
          };
        };
      };
      default = { };
      example = lib.literalExpression ''
        {
          port = 8080;
          public_name = "my-node";
          initial_peers = [ "/ip4/192.0.2.10/tcp/8080/p2p/12D3KooW..." ];
          contribute.storage = false;
        }
      '';
      description = ''
        Keys written into config.yaml before each start. Unset keys keep the
        value already in the file, or the node's default.
      '';
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "--no-gpu" ];
      description = "Extra flags for `kwaainet run-node`; the same flags `kwaainet start` takes.";
    };

    openFirewall = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Open `settings.port`: TCP, plus UDP unless `settings.enable_quic` is
        false. A `--port` in `extraArgs` is not covered; set `settings.port`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      cfg.package
      kwaainetctl
    ];

    users.users.kwaainet = {
      isSystemUser = true;
      group = "kwaainet";
      home = stateDir;
      description = "KwaaiNet node";
    };
    users.groups.kwaainet = { };

    systemd.services.kwaainet = {
      description = "KwaaiNet node";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      # No start rate limit. RestartSec below already spaces automatic restarts
      # to 2 per 10 s, under systemd's default of 5, so the limit never stops a
      # crash loop. It only counts manual starts, and refused one after a few
      # quick restarts by an operator or a `nixos-rebuild switch`.
      startLimitIntervalSec = 0;

      environment = env;

      # Hardening at mkDefault, so a host can relax one setting (a CUDA node's
      # PrivateDevices = false) without lib.mkForce.
      serviceConfig = lib.mapAttrs (_: lib.mkDefault) (import ./hardening.nix) // {
        Type = "simple";
        User = "kwaainet";
        Group = "kwaainet";
        StateDirectory = "kwaainet";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "kwaainet";
        RuntimeDirectoryMode = "0700";
        WorkingDirectory = stateDir;
        ExecStartPre = preStart;
        # `run-node` is what `start --daemon` runs, and what kwaainet's own
        # `service install` unit uses: the node itself, without `start`'s
        # network-map lookup and model switch.
        # escapeSystemdExecArgs, not escapeShellArgs: systemd expands `%` and
        # `$` even inside single quotes.
        ExecStart = utils.escapeSystemdExecArgs (
          [
            kwaainet
            "run-node"
          ]
          ++ cfg.extraArgs
        );
        Restart = "on-failure";
        RestartSec = "5s";
        TimeoutStopSec = "30s";
      };
    };

    networking.firewall = lib.mkIf cfg.openFirewall {
      allowedTCPPorts = [ cfg.settings.port ];
      # QUIC is on unless the config turns it off (kwaai-p2p's DEFAULT_ENABLE_QUIC).
      allowedUDPPorts = lib.optional (cfg.settings.enable_quic or true) cfg.settings.port;
    };
  };
}
