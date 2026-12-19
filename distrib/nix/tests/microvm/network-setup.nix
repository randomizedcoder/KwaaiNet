# The host side of the multi-VM variants: a bridge with one TAP device per
# VM, owned by the user who runs the tests, and nothing else. No NAT and no
# forwarding, so the VMs reach each other and the host's bridge address only.
#
#   nix run .#kwaainet-microvm-check-host
#   sudo nix run .#kwaainet-microvm-network-setup
#   sudo nix run .#kwaainet-microvm-network-teardown
{ pkgs, constants }:
let
  inherit (constants.network) bridge host prefixLength;
  taps = toString (map (n: n.tap) (builtins.attrValues constants.nodes));
in
{
  check = pkgs.writeShellApplication {
    name = "kwaainet-microvm-check-host";
    runtimeInputs = [ pkgs.iproute2 ];
    text = ''
      errors=0
      ok() { echo "ok    $*"; }
      bad() { echo "FAIL  $*"; errors=$((errors + 1)); }

      if [[ -r /dev/kvm && -w /dev/kvm ]]; then ok "/dev/kvm"; else bad "/dev/kvm is not usable by $USER"; fi
      if [[ -c /dev/net/tun ]]; then ok "/dev/net/tun"; else bad "/dev/net/tun missing: modprobe tun"; fi
      if ip link show ${bridge} >/dev/null; then
        ok "bridge ${bridge}"
      else
        bad "bridge ${bridge} missing: sudo nix run .#kwaainet-microvm-network-setup"
      fi
      for tap in ${taps}; do
        if ! owner=$(cat "/sys/class/net/$tap/owner" 2>/dev/null); then
          bad "TAP $tap missing: sudo nix run .#kwaainet-microvm-network-setup"
        elif [[ "$owner" != "$(id -u)" ]]; then
          bad "TAP $tap is owned by uid $owner, not $USER: rerun the setup as this user"
        else
          ok "TAP $tap"
        fi
      done
      ((errors == 0)) || { echo "$errors problem(s): the two- and four-node variants cannot run"; exit 1; }
    '';
  };

  setup = pkgs.writeShellApplication {
    name = "kwaainet-microvm-network-setup";
    runtimeInputs = with pkgs; [
      iproute2
      kmod
      procps
    ];
    text = ''
      if [[ $EUID -ne 0 || -z "''${SUDO_USER:-}" || "$SUDO_USER" == root ]]; then
        echo "run it with sudo, as the user who will run the tests" >&2
        exit 1
      fi

      modprobe tun
      modprobe bridge

      if ! ip link show ${bridge} >/dev/null 2>&1; then
        ip link add ${bridge} type bridge
        # No duplicate address detection: the address is usable at once.
        sysctl -qw net.ipv6.conf.${bridge}.accept_dad=0
        ip -6 addr add ${host}/${toString prefixLength} dev ${bridge}
      fi
      ip link set ${bridge} up

      for tap in ${taps}; do
        ip link del "$tap" 2>/dev/null || true
        # multi_queue: the runner opens one queue per vCPU.
        ip tuntap add dev "$tap" mode tap user "$SUDO_USER" multi_queue
        ip link set "$tap" master ${bridge} up
      done

      # With br_netfilter loaded (Docker loads it), frames between two VMs on
      # the bridge pass through the host's iptables FORWARD chain, whose
      # policy may drop them. This turns that off for every bridge on the host.
      if [[ -e /proc/sys/net/bridge/bridge-nf-call-ip6tables ]]; then
        sysctl -qw net.bridge.bridge-nf-call-iptables=0 net.bridge.bridge-nf-call-ip6tables=0
        echo "note: set net.bridge.bridge-nf-call-ip{,6}tables=0 (host-wide; teardown leaves it)"
      fi

      echo "${bridge} is up with ${host}/${toString prefixLength}; TAPs ${taps} belong to $SUDO_USER"
    '';
  };

  teardown = pkgs.writeShellApplication {
    name = "kwaainet-microvm-network-teardown";
    runtimeInputs = [ pkgs.iproute2 ];
    text = ''
      if [[ $EUID -ne 0 ]]; then
        echo "run it with sudo" >&2
        exit 1
      fi
      for tap in ${taps}; do
        if ip link show "$tap" >/dev/null 2>&1; then ip link del "$tap"; fi
      done
      if ip link show ${bridge} >/dev/null 2>&1; then ip link del ${bridge}; fi
      echo "removed ${bridge} and its TAPs"
    '';
  };
}
