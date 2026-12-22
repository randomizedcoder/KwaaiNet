# Bash helpers shared by the lifecycle scripts.
#
# Every check fails the script with what it saw. Nothing turns a command that
# did not run into an empty answer: kwaainet's `p2p` commands exit 0 even when
# they cannot reach the node, so the checks match the peer ID or address they
# expect rather than trusting an exit status.
{ pkgs, constants }:
{
  runtimeInputs = with pkgs; [
    coreutils
    gnugrep
    gawk
    procps
    openssh
    sshpass
    util-linux # flock
  ];

  # Uses: SSH_HOST and SSH_PORT (associative arrays, VM name to address),
  # LOGDIR. Sets VM_PID.
  helpers = ''
    declare -A SSH_HOST SSH_PORT VM_PID

    # To stderr, so that a check run inside $(...) still shows its failure.
    log() { printf '%s  %s\n' "$(date +%T)" "$*" >&2; }
    step() { log ""; log "== $*"; }
    die() { log "FAIL: $*"; exit 1; }

    # expect ACTUAL WANTED WHAT
    expect() {
      [[ "$1" == "$2" ]] || die "$3: got '$1', wanted '$2'"
      log "ok: $3 = $2"
    }

    # retry SECONDS WHAT CMD...: run CMD every 3 s until it succeeds.
    retry() {
      local secs=$1 what=$2 out
      shift 2
      local deadline=$((SECONDS + secs))
      until out=$("$@" 2>&1); do
        ((SECONDS < deadline)) || die "$what: not within ''${secs}s. Last output: $out"
        sleep 3
      done
      log "ok: $what"
    }

    # vssh VM CMD: run CMD as root in VM.
    vssh() {
      local vm=$1
      shift
      # -F none: the user's ssh config (a ControlMaster, say) does not apply.
      sshpass -p ${constants.defaults.sshPassword} ssh -q -F none \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o PubkeyAuthentication=no -o ConnectTimeout=5 \
        -p "''${SSH_PORT[$vm]}" "root@''${SSH_HOST[$vm]}" "$@"
    }

    # start_vm VM RUNNER: boot it in the background, its console to a log.
    start_vm() {
      local vm=$1 runner=$2
      if pgrep -f "process=$vm" >/dev/null; then
        die "a VM named $vm is already running (pgrep -af process=$vm)"
      fi
      (cd "$LOGDIR" && exec "$runner/bin/microvm-run") >"$LOGDIR/$vm.log" 2>&1 &
      VM_PID[$vm]=$!
      log "started $vm (pid ''${VM_PID[$vm]}, console $LOGDIR/$vm.log)"
    }

    vm_running() { kill -0 "''${VM_PID[$1]}" 2>/dev/null; }

    # wait_ssh VM SECONDS: until the guest answers SSH. QEMU exiting first
    # (a port already taken, a TAP device it cannot open) fails at once.
    wait_ssh() {
      local vm=$1 secs=$2
      local deadline=$((SECONDS + secs))
      until vssh "$vm" true 2>/dev/null; do
        vm_running "$vm" || die "$vm: QEMU exited; see $LOGDIR/$vm.log"
        ((SECONDS < deadline)) || die "$vm: no SSH within ''${secs}s"
        sleep 3
      done
      log "ok: $vm answers SSH"
    }

    # stop_vm VM SECONDS: stop kwaainet, then power off and wait for QEMU to
    # exit.
    stop_vm() {
      local vm=$1 secs=$2
      vssh "$vm" "systemctl stop kwaainet"
      expect "$(unit_prop "$vm" Result)" success "$vm: kwaainet.service result after a stop"
      # --force: straight to systemd-shutdown. An ordinary poweroff can stall
      # for good in the guest's unit ordering once the 9p store unmount needs
      # a retry (shutdown.target waits on systemd-remount-fs.service, whose
      # stop is never dispatched again), which says nothing about kwaainet.
      # The connection drops as the guest goes down; that is not a failure.
      vssh "$vm" "systemctl poweroff --force" || true
      local deadline=$((SECONDS + secs))
      while vm_running "$vm"; do
        ((SECONDS < deadline)) || die "$vm still running ''${secs}s after poweroff"
        sleep 1
      done
      wait "''${VM_PID[$vm]}" || true
      unset "VM_PID[$vm]"
      log "ok: $vm powered off"
    }

    # On exit, kill what is still running. On failure, show the end of
    # each console log and keep them.
    cleanup() {
      local rc=$?
      local vm
      for vm in "''${!VM_PID[@]}"; do
        kill "''${VM_PID[$vm]}" 2>/dev/null || true
      done
      # QEMU exits on SIGTERM; one that does not is killed rather than waited
      # on forever.
      for _ in $(seq 10); do
        [[ -z "$(jobs -rp)" ]] && break
        sleep 1
      done
      for vm in "''${!VM_PID[@]}"; do
        kill -9 "''${VM_PID[$vm]}" 2>/dev/null || true
      done
      wait 2>/dev/null || true
      if ((rc == 0)); then
        rm -rf "$LOGDIR"
        log "PASSED"
      else
        for vm in "''${!SSH_HOST[@]}"; do
          if [[ -f "$LOGDIR/$vm.log" ]]; then
            echo "--- last 30 lines of $vm's console ---"
            tail -n 30 "$LOGDIR/$vm.log"
          fi
        done
        log "FAILED; console logs kept in $LOGDIR"
      fi
    }

    LOGDIR=$(mktemp -d "''${TMPDIR:-/tmp}/kwaainet-microvm.XXXXXX")
    trap cleanup EXIT

    # The checks below run in the guest, over SSH.

    unit_prop() { vssh "$1" "systemctl show -P $2 kwaainet"; }

    # wait_node_running VM SECONDS: the current run of kwaainet.service
    # finished its startup.
    wait_node_running() {
      local vm=$1 secs=$2 inv
      inv=$(unit_prop "$vm" InvocationID)
      [[ -n "$inv" ]] || die "$vm: kwaainet.service has no invocation"
      retry "$secs" "$vm: node running" \
        vssh "$vm" "journalctl -b --no-pager _SYSTEMD_INVOCATION_ID=$inv | grep -F 'KwaaiNet node running'"
    }

    # peer_id VM: the running node's peer ID, from the node itself.
    peer_id() {
      local id
      id=$(vssh "$1" "kwaainetctl p2p info" | awk '/Peer ID:/ { print $3 }')
      [[ "$id" == 12D3KooW* ]] || die "$1: no peer ID from 'kwaainetctl p2p info' (got '$id')"
      echo "$id"
    }

    # sees VM PEER_ID: VM has a live connection to PEER_ID. An empty ID would
    # match anything, so it is an error, not a pass.
    sees() {
      [[ -n "$2" ]] || die "sees $1: no peer ID to look for"
      vssh "$1" "kwaainetctl p2p peers list" | grep -qF "$2"
    }

    # finds VM PEER_ID IP: a DHT lookup from VM returns PEER_ID at IP.
    finds() {
      [[ -n "$2" && -n "$3" ]] || die "finds $1: no peer ID or address to look for"
      vssh "$1" "kwaainetctl p2p peers find $2" | grep -qF "/ip6/$3/"
    }

    # A group SIGINT (what Ctrl-C sends) is caught: the node logs it and
    # exits 0 by itself, rather than dying of the signal, which systemd would
    # also call a clean stop. Then the node starts again.
    check_group_sigint() {
      local vm=$1 secs=$2 inv
      inv=$(unit_prop "$vm" InvocationID)
      vssh "$vm" "systemctl kill --signal=SIGINT kwaainet"
      retry "$secs" "$vm: stopped after SIGINT" vssh "$vm" "! systemctl is-active -q kwaainet"
      vssh "$vm" "journalctl -b --no-pager _SYSTEMD_INVOCATION_ID=$inv | grep -qF 'Received Ctrl-C'" ||
        die "$vm: the node did not log the SIGINT"
      expect "$(unit_prop "$vm" ExecMainCode)" 1 "$vm: ExecMainCode (CLD_EXITED)"
      expect "$(unit_prop "$vm" ExecMainStatus)" 0 "$vm: exit status"
      if vssh "$vm" "pgrep -u kwaainet" >/dev/null; then die "$vm: kwaainet processes left after SIGINT"; fi
      vssh "$vm" "systemctl start kwaainet"
    }

    # run/ (the PID file, start-args.json) gone under a running node: the
    # stop still ends cleanly. Then a start with it gone; the unit's
    # ExecStartPre (`kwaainet setup`) recreates the directory, so what this
    # covers is the service, not `run-node` itself.
    check_missing_run_dir() {
      local vm=$1
      vssh "$vm" "rm -rf /var/lib/kwaainet/run && systemctl stop kwaainet"
      expect "$(unit_prop "$vm" Result)" success "$vm: kwaainet.service result after a stop with run/ gone"
      vssh "$vm" "rm -rf /var/lib/kwaainet/run && systemctl start kwaainet"
    }

    # An empty KWAAINET_HOME: the node writes a new config and a new identity.
    check_empty_home() {
      local vm=$1
      vssh "$vm" "systemctl stop kwaainet && find /var/lib/kwaainet -mindepth 1 -delete && systemctl start kwaainet"
    }
  '';
}
