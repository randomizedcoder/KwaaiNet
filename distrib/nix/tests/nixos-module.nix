# NixOS VM test for services.kwaainet (distrib/nix/modules).
#
#   nix build .#test-nixos-module -L
#
# Needs KVM on Linux. On darwin it needs a Linux builder for the guest
# (aarch64-linux on Apple silicon) and the `apple-virt` system feature.
#
# The VM has no route to the internet, and `initial_peers` points at a
# documentation address (RFC 5737) whose packets the VM drops, so the node
# never reaches the public bootstrap peers or map.kwaai.ai.
#
# Besides "the service comes up", it covers the state the node finds on disk
# when it starts:
#   - settings win over config.yaml, and keys they don't set survive a restart
#   - a stop that arrives during startup (the initial announce) is acted on
#   - run/ missing, both while stopped and under a running node
#   - a SIGINT to the whole process group (what Ctrl-C does) reaches the node
#     and its storage child, then a SIGKILL that leaves the PID file behind
#   - an empty KWAAINET_HOME: no config, no identity key, no run/
#   - a setting the node cannot parse stops the unit before the node starts,
#     leaves config.yaml as it was, and the node recovers once it is fixed
{ pkgs, nixosModule }:

let
  port = 18080; # not the default, so the test sees `settings` applied
  # A syntactically valid peer at a documentation address (RFC 5737), which
  # nothing answers on. The ID is the retired bootstrap-1 key.
  peer = "/ip4/192.0.2.1/tcp/8080/p2p/QmQhRuheeCLEsVD3RsnknM75gPDDqxAb8DhnWgro7KhaJc";
in
pkgs.testers.runNixOSTest {
  name = "kwaainet-nixos-module";

  # `pkgs` here is the guest's: on a darwin host the outer `pkgs` is darwin's.
  nodes.machine =
    { pkgs, ... }:
    {
      imports = [ nixosModule ];
      services.kwaainet = {
        enable = true;
        openFirewall = true;
        settings = {
          inherit port;
          initial_peers = [ peer ];
          # A configured store makes run-node start a `storage serve` child,
          # so the group-signal subtest has more than one process to stop.
          storage = {
            data_dir = "/var/lib/kwaainet/storage";
            capacity_gb = 1;
          };
        };
        extraArgs = [ "--no-gpu" ];
      };
      environment.systemPackages = [ pkgs.yq-go ];
      virtualisation.memorySize = 2048;

      # Route the documentation peer's /24 and drop what goes there, so a dial
      # hangs until it times out, as it does against a real dead peer, rather
      # than failing at once with "network unreachable". The initial announce
      # then takes about a minute on every host, which gives the startup-stop
      # subtest its window. Without this, the window depends on the guest's
      # network: an x86_64 guest had none, and an aarch64 guest on darwin did.
      networking.interfaces.eth1.ipv4.routes = [
        {
          address = "192.0.2.0";
          prefixLength = 24;
        }
      ];
      networking.firewall.extraCommands = "iptables -I OUTPUT -d 192.0.2.0/24 -j DROP";

      # Switched to by the last subtest: a value config.yaml cannot hold.
      specialisation.bad-setting.configuration = {
        services.kwaainet.settings.blocks = "many";
      };
    };

  testScript =
    { nodes, ... }:
    ''
      import json

      home = "/var/lib/kwaainet"
      cfg = f"{home}/config.yaml"

      def cli(args):
          return machine.succeed(f"kwaainetctl {args}")

      def yq(expr):
          return machine.succeed(f"yq -o=json '{expr}' {cfg}").strip()

      def up():
          machine.wait_for_unit("kwaainet.service")
          machine.wait_for_open_port(${toString port})

      def main_pid():
          return machine.succeed("systemctl show -P MainPID kwaainet").strip()

      def peer_id():
          out = cli("identity show")
          return [l.split()[-1] for l in out.splitlines() if "Peer ID" in l][0]

      start_all()

      with subtest("the service starts with the settings applied"):
          up()
          assert yq(".port") == "${toString port}", yq(".port")
          assert json.loads(yq(".initial_peers")) == ["${peer}"], yq(".initial_peers")
          assert yq(".storage.capacity_gb") == "1", yq(".storage")
          machine.succeed(f"stat -c %U:%a {home} | grep -x kwaainet:700")
          cli("status")
          # Wait out the initial announce once, so the next subtest's stop goes
          # through a running node's shutdown, unannounce and all.
          machine.wait_until_succeeds(
              "journalctl -u kwaainet -b --no-pager | grep -F 'node running'", timeout=180
          )

      with subtest("the CLI reaches the node's control socket"):
          machine.succeed("test -S /run/kwaainet/control.sock")
          info = cli("p2p info")
          assert peer_id() in info, info

      with subtest("settings win over config.yaml; other keys survive a restart"):
          # `config set` refuses while the node runs.
          refused = machine.fail("kwaainetctl config set public_name nixos-test 2>&1")
          assert "kwaainet is running" in refused, refused
          machine.succeed("systemctl stop kwaainet")
          cli("config set port 9999")
          cli("config set public_name nixos-test")
          machine.succeed("systemctl start kwaainet")
          up()
          assert yq(".port") == "${toString port}", yq(".port")
          assert yq(".public_name") == '"nixos-test"', yq(".public_name")

      with subtest("a stop during startup is acted on at once"):
          machine.succeed("systemctl restart kwaainet")
          inv = machine.succeed("systemctl show -P InvocationID kwaainet").strip()
          this_run = f"journalctl -b --no-pager _SYSTEMD_INVOCATION_ID={inv}"
          # Still in the initial announce: the dial to the dropped peer hangs.
          machine.wait_until_succeeds(f"{this_run} | grep -F 'Announcing to DHT'")
          machine.fail(f"{this_run} | grep -F 'node running'")
          # Well inside TimeoutStopSec, so an ignored stop fails here instead
          # of ending in a SIGKILL.
          machine.succeed("timeout 10 systemctl stop kwaainet")
          machine.succeed("systemctl show -P Result kwaainet | grep -x success")
          machine.succeed(f"{this_run} | grep -F 'Shutdown signal received during startup'")
          machine.succeed("systemctl start kwaainet")
          up()

      with subtest("start with run/ missing"):
          machine.succeed("systemctl stop kwaainet")
          machine.succeed(f"rm -rf {home}/run")
          machine.succeed("systemctl start kwaainet")
          up()

      with subtest("run/ removed under a running node: stop and start still work"):
          machine.succeed(f"rm -rf {home}/run")
          # The control socket is in /run/kwaainet, not run/, so the CLI still
          # reaches the node.
          assert peer_id() in cli("p2p info")
          machine.succeed("systemctl stop kwaainet")
          machine.succeed("systemctl start kwaainet")
          up()

      with subtest("SIGINT to the whole group stops the node cleanly"):
          # systemctl kill signals every process in the unit's cgroup, which is
          # what a Ctrl-C to a foreground node's process group does.
          machine.wait_until_succeeds("pgrep -u kwaainet -f 'kwaainet storage serve'")
          assert len(machine.succeed("pgrep -u kwaainet").split()) >= 2
          inv = machine.succeed("systemctl show -P InvocationID kwaainet").strip()
          machine.succeed("systemctl kill --signal=SIGINT kwaainet")
          machine.wait_until_fails("systemctl is-active kwaainet")
          # systemd counts death by SIGINT as a clean stop, so Result=success
          # alone would pass with no handler at all. The node must have caught
          # the signal and exited 0 by itself.
          machine.succeed(
              f"journalctl -b --no-pager _SYSTEMD_INVOCATION_ID={inv} | grep -F 'Received Ctrl-C'"
          )
          machine.succeed("systemctl show -P ExecMainCode kwaainet | grep -x 1")  # CLD_EXITED
          machine.succeed("systemctl show -P ExecMainStatus kwaainet | grep -x 0")
          machine.succeed("systemctl show -P Result kwaainet | grep -x success")
          machine.fail("pgrep -u kwaainet")
          machine.succeed("systemctl start kwaainet")
          up()

      with subtest("SIGKILL leaves stale run/ state; systemd restarts the node"):
          before = main_pid()
          machine.succeed(f"kill -KILL {before}")
          # RestartSec=5s: the stale PID file is still there, naming the dead node.
          machine.succeed(f"grep -x {before} {home}/run/kwaainet.pid")
          machine.wait_until_succeeds(
              f"pid=$(systemctl show -P MainPID kwaainet); [ \"$pid\" != 0 ] && [ \"$pid\" != {before} ]",
              timeout=60,
          )
          up()

      with subtest("an empty KWAAINET_HOME: new config and new identity"):
          old_id = peer_id()
          machine.succeed("systemctl stop kwaainet")
          machine.succeed(f"find {home} -mindepth 1 -delete")
          machine.succeed("systemctl start kwaainet")
          up()
          assert yq(".port") == "${toString port}"
          new_id = peer_id()
          assert new_id != old_id, f"identity was not regenerated: {new_id}"

      with subtest("a setting the node cannot parse fails before the node starts"):
          good = "${nodes.machine.system.build.toplevel}"
          blocks = yq(".blocks")
          machine.fail(f"{good}/specialisation/bad-setting/bin/switch-to-configuration test")
          # Restart=on-failure keeps retrying, so the unit is in auto-restart,
          # not failed: what matters is that the node never comes up.
          machine.wait_until_succeeds(
              "journalctl -u kwaainet -b --no-pager | grep -F 'blocks: invalid type'"
          )
          machine.fail("systemctl is-active kwaainet")
          machine.wait_for_closed_port(${toString port})
          assert yq(".blocks") == blocks, f"config.yaml was changed: blocks={yq('.blocks')}"

      with subtest("fixing the setting brings the node back"):
          machine.succeed(f"{good}/bin/switch-to-configuration test")
          up()
    '';
}
