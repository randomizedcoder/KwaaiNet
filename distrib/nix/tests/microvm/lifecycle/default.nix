# The lifecycle scripts: one per (architecture, variant), plus one that runs
# them all.
{
  pkgs,
  lib,
  constants,
  mkVm,
  networkCheck,
  # The architectures this host can run (constants.architectures keys).
  arches,
  # The one of them that runs under KVM.
  hostArch,
}:
let
  vmLib = import ./lib.nix { inherit pkgs constants; };

  timeoutsFor =
    arch: lib.mapAttrs (_: t: t * constants.architectures.${arch}.timeScale) constants.timeouts;

  letters = [
    "a"
    "b"
    "c"
    "d"
  ];

  script =
    name: text:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = vmLib.runtimeInputs;
      text = vmLib.helpers + text;
    };

  # The checks every node runs after its first start, on its own: identity
  # kept across a restart, a group SIGINT, run/ missing, an empty
  # KWAAINET_HOME. `rejoin` checks the node is back in the network after each.
  nodeChecks =
    {
      vm,
      t,
      rejoin ? "",
    }:
    ''
      step "${vm}: a restart keeps the identity"
      id=$(peer_id "${vm}")
      vssh "${vm}" "systemctl restart kwaainet"
      wait_node_running "${vm}" ${toString t.nodeRunning}
      expect "$(peer_id "${vm}")" "$id" "${vm}: peer ID after a restart"
      ${rejoin}

      step "${vm}: SIGINT to the whole process group"
      check_group_sigint "${vm}" ${toString t.stop}
      wait_node_running "${vm}" ${toString t.nodeRunning}
      ${rejoin}

      step "${vm}: stop and start with run/ missing"
      check_missing_run_dir "${vm}"
      wait_node_running "${vm}" ${toString t.nodeRunning}
      ${rejoin}

      step "${vm}: start from an empty KWAAINET_HOME"
      check_empty_home "${vm}"
      wait_node_running "${vm}" ${toString t.nodeRunning}
      new_id=$(peer_id "${vm}")
      [[ "$new_id" != "$id" ]] || die "${vm}: the identity was not regenerated"
      log "ok: ${vm} has a new identity, $new_id"
      ${rejoin}
    '';

  singleNode =
    arch:
    let
      a = constants.architectures.${arch};
      t = timeoutsFor arch;
      vmName = "kwaainet-${arch}-single-node";
      vm = mkVm {
        inherit arch;
        name = vmName;
        role = "single";
      };
    in
    {
      runner = vm.config.microvm.declaredRunner;
      test = script "kwaainet-lifecycle-test-${arch}-single-node" ''
        VM=${vmName}
        SSH_HOST[$VM]=127.0.0.1
        SSH_PORT[$VM]=${toString a.sshPort}

        step "boot ${arch} (${if a.system == pkgs.stdenv.hostPlatform.system then "KVM" else "TCG"})"
        start_vm "$VM" ${vm.config.microvm.declaredRunner}
        wait_ssh "$VM" ${toString t.boot}

        step "kwaainet.service starts and stays up"
        # With the default bootstrap list, every one of them refused below.
        wait_node_running "$VM" ${toString t.nodeRunning}
        expect "$(unit_prop "$VM" NRestarts)" 0 "restarts"
        vssh "$VM" "kwaainetctl status --json" | grep -q '"running": *true' ||
          die "kwaainetctl status does not report the node running"

        step "the VM cannot reach the internet"
        if out=$(vssh "$VM" "timeout 10 bash -c 'exec 3<>/dev/tcp/1.1.1.1/443' 2>&1"); then
          die "connected to 1.1.1.1:443 from inside the VM"
        fi
        [[ "$out" == *"Connection refused"* ]] || die "wanted the egress filter's refusal, got: $out"
        log "ok: refused"

        ${nodeChecks {
          vm = "$VM";
          inherit t;
        }}

        step "power off"
        stop_vm "$VM" ${toString t.exit}
      '';
    };

  mesh =
    arch: variant: size:
    let
      t = timeoutsFor arch;
      xs = lib.take size letters;
      others = lib.tail xs;
      name = x: "kwaainet-${arch}-${variant}-${x}";
      vms = lib.genAttrs xs (
        x:
        mkVm {
          inherit arch;
          name = name x;
          role = if x == "a" then "bootstrap" else "peer";
          node = constants.nodes.${x};
        }
      );
      each = f: lib.concatMapStrings f xs;
      ip = x: constants.nodes.${x}.ip;
      # Back in the network: connected to A again, both ways.
      rejoinB = ''
        retry ${toString t.peers} "b and a connected again" sees "$b" "$A_ID"
        # Not inline: a failed $(...) in an argument does not stop the script.
        B_ID=$(peer_id "$b")
        retry ${toString t.peers} "a sees b's current identity" sees "$a" "$B_ID"
      '';
    in
    script "kwaainet-lifecycle-test-${arch}-${variant}" ''
      ${networkCheck}/bin/kwaainet-microvm-check-host >/dev/null ||
        die "the host network is not set up; run: nix run .#kwaainet-microvm-check-host"
      # One multi-VM test at a time: they share the bridge and its addresses.
      exec 9>"''${XDG_RUNTIME_DIR:-/tmp}/kwaainet-microvm-bridge.lock"
      flock -n 9 || die "another two- or four-node test is using ${constants.network.bridge}"
      # A VM left by a run that was killed outright holds a TAP; QEMU would
      # attach to the multi-queue TAP beside it rather than fail.
      if pgrep -af 'process=kwaainet-[a-z0-9_]+-(two|four)-node-'; then
        die "a two- or four-node VM from an earlier run is still running (above); stop it first"
      fi

      ${each (x: ''
        ${x}=${name x}
        SSH_HOST[${"$"}${x}]=${ip x}
        SSH_PORT[${"$"}${x}]=22
      '')}

      step "boot ${toString size} ${arch} VMs"
      ${each (x: ''
        start_vm "${"$"}${x}" ${vms.${x}.config.microvm.declaredRunner}
      '')}
      ${each (x: ''
        wait_ssh "${"$"}${x}" ${toString t.boot}
      '')}

      step "every node starts"
      ${each (x: ''
        wait_node_running "${"$"}${x}" ${toString t.nodeRunning}
      '')}

      step "a runs with the fixed bootstrap identity"
      A_ID=$(peer_id "$a")
      expect "$A_ID" ${constants.bootstrap.peerId} "a's peer ID"

      step "the VMs reach each other"
      ${lib.concatMapStrings (
        x:
        lib.concatMapStrings (y: ''
          vssh "${"$"}${x}" "ping -6 -c 1 -W 5 ${ip y}" >/dev/null || die "${x} cannot ping ${y}"
        '') (lib.remove x xs)
      ) xs}
      log "ok: every pair"

      step "each node dials the bootstrap, and the bootstrap sees it"
      declare -A ID
      ${lib.concatMapStrings (x: ''
        retry ${toString t.peers} "${x} connected to a" sees "${"$"}${x}" "$A_ID"
        ID[${x}]=$(peer_id "${"$"}${x}")
        retry ${toString t.peers} "a sees ${x}" sees "$a" "''${ID[${x}]}"
      '') others}

      ${lib.optionalString (size > 2) ''
        step "the DHT finds peers a node was never told about"
        # Every node was given a's address and nothing else.
        ${lib.concatMapStrings (
          x:
          lib.concatMapStrings (y: ''
            retry ${toString t.peers} "${x} finds ${y} in the DHT" finds "${"$"}${x}" "''${ID[${y}]}" ${ip y}
          '') (lib.remove x others)
        ) others}
      ''}

      ${nodeChecks {
        vm = "$b";
        inherit t;
        rejoin = rejoinB;
      }}

      step "the others reconnect after the bootstrap restarts"
      vssh "$a" "systemctl restart kwaainet"
      wait_node_running "$a" ${toString t.nodeRunning}
      ${lib.concatMapStrings (x: ''
        retry ${toString t.peers} "${x} connected to a again" sees "${"$"}${x}" "$A_ID"
      '') others}

      step "power off"
      ${lib.concatMapStrings (x: ''
        stop_vm "${"$"}${x}" ${toString t.exit}
      '') (lib.reverseList xs)}
    '';

  tests = lib.concatMapAttrs (
    arch: _:
    let
      s = singleNode arch;
    in
    {
      "${arch}-single-node" = s.test;
    }
    // lib.mapAttrs' (v: c: lib.nameValuePair "${arch}-${v}" (mesh arch v c.size)) (
      lib.filterAttrs (_: c: c.networking == "tap") constants.variants
    )
  ) (lib.genAttrs arches (_: null));

  # One architecture's tests in a row. Per architecture so that running the
  # host's does not first build the emulated guests.
  mkAll =
    arch:
    let
      names = builtins.filter (n: lib.hasPrefix "${arch}-" n) (builtins.attrNames tests);
      name = "kwaainet-lifecycle-test-${arch}-all";
    in
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = [ pkgs.coreutils ];
      text = ''
        usage() {
          echo "usage: ${name} [--only VARIANT]"
          echo "tests: ${toString names}"
        }
        only=""
        while (($#)); do
          case "$1" in
            --only) only=$2; shift 2 ;;
            -h|--help) usage; exit 0 ;;
            *) usage >&2; exit 2 ;;
          esac
        done

        bridge=yes
        ${networkCheck}/bin/kwaainet-microvm-check-host >/dev/null || bridge=no

        # A test that could not run counts against the result: a run that
        # skipped the network tests is not a pass.
        declare -A result
        failed=0
        ${lib.concatMapStrings (n: ''
          if [[ -n "$only" && "${n}" != *-"$only" ]]; then
            :
          ${
            lib.optionalString (!lib.hasSuffix "-single-node" n) ''
              elif [[ $bridge == no ]]; then
                result[${n}]="NOT RUN: no bridge (nix run .#kwaainet-microvm-check-host)"
                failed=$((failed + 1))
            ''
          }else
            start=$SECONDS
            if ${tests.${n}}/bin/kwaainet-lifecycle-test-${n}; then
              result[${n}]="passed in $((SECONDS - start))s"
            else
              result[${n}]="FAILED after $((SECONDS - start))s"
              failed=$((failed + 1))
            fi
          fi
        '') names}

        echo
        for n in ${toString names}; do
          if [[ -n "''${result[$n]:-}" ]]; then printf '%-28s %s\n' "$n" "''${result[$n]}"; fi
        done
        ((''${#result[@]} > 0)) || { echo "no test matched" >&2; exit 2; }
        ((failed == 0))
      '';
    };

  # One architecture's outputs.
  packagesFor =
    arch:
    lib.mapAttrs' (n: v: lib.nameValuePair "kwaainet-lifecycle-test-${n}" v) (
      lib.filterAttrs (n: _: lib.hasPrefix "${arch}-" n) tests
    )
    // {
      "kwaainet-microvm-${arch}-single-node" = (singleNode arch).runner;
      "kwaainet-lifecycle-test-${arch}-all" = mkAll arch;
    };
in
{
  # The host's architecture, as packages.
  packages = packagesFor hostArch // {
    kwaainet-lifecycle-test-all = mkAll hostArch;
  };

  # The emulated ones, as legacyPackages: `nix run` finds them there, and
  # `nix flake check` does not evaluate them. Evaluating a guest builds its
  # kwaainet's patched source (import from derivation) with the emulated
  # system's packages, which on a cold store means compiling much of
  # nixpkgs for it (pillow, matplotlib, cargo-c...) before any test runs.
  foreignPackages = lib.concatMapAttrs (_: packagesFor) (
    lib.genAttrs (lib.remove hostArch arches) lib.id
  );
}
