# The Kubernetes manifests (distrib/nix/k8s) applied to a single-node k3s in
# a NixOS VM, with kwaainet-container imported as the image.
#
#   nix build .#test-k8s -L
#
# Linux with KVM. The VM has no route to the internet: k3s runs from its
# airgap images and the node never reaches the public bootstrap peers.
#
# Covers:
#   - the pod starts from an empty volume (no config, no identity key) as a
#     non-root user, writes its config and identity there, and turns Ready
#   - the peer ID survives the pod being deleted and recreated (the volume
#     claim keeps the identity key)
#   - a pod deletion ends in the node's own clean exit (SIGTERM received,
#     shutdown run to the end), well inside the grace period, rather than a
#     SIGKILL when it runs out
{
  pkgs,
  lib,
  containers,
  manifests,
}:
let
  # streamLayeredImage builds a script that writes the image; k3s imports a
  # tarball.
  imageTar = pkgs.runCommand "kwaainet-image.tar" { } ''
    ${containers.kwaainet-container} > $out
  '';
  # Never: the image is imported, and a pull would only fail offline.
  testManifests = manifests.override { imagePullPolicy = "Never"; };
  ns = testManifests.namespace;
in
pkgs.testers.runNixOSTest {
  name = "kwaainet-k8s";

  nodes.machine = {
    environment.systemPackages = [ pkgs.kubectl ];
    environment.sessionVariables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
    virtualisation = {
      memorySize = 3072;
      diskSize = 8192;
      cores = 2;
    };
    services.k3s = {
      enable = true;
      role = "server";
      # local-storage stays: it provisions the volume claim.
      disable = [
        "traefik"
        "metrics-server"
        "servicelb"
      ];
      images = [
        pkgs.k3s.airgap-images
        imageTar
      ];
    };
  };

  testScript = ''
    import time

    def kubectl(args):
        return machine.succeed(f"kubectl -n ${ns} {args}")

    def peer_id():
        out = kubectl("exec kwaainet-0 -- kwaainet p2p info")
        ids = [l.split()[-1] for l in out.splitlines() if "Peer ID:" in l]
        assert ids and ids[0].startswith("12D3KooW"), f"no peer ID in: {out}"
        return ids[0]

    def wait_ready():
        machine.wait_until_succeeds("kubectl -n ${ns} get pod kwaainet-0", timeout=120)
        kubectl("wait --for=condition=Ready pod/kwaainet-0 --timeout=600s")

    def wait_node_running():
        machine.wait_until_succeeds(
            "kubectl -n ${ns} logs kwaainet-0 -c kwaainet | grep -qF 'KwaaiNet node running'",
            timeout=600,
        )

    machine.wait_for_unit("k3s")
    machine.wait_until_succeeds("kubectl get serviceaccount default", timeout=300)

    with subtest("the manifests are accepted by the API server"):
        # A server-side dry run of a namespaced object needs its namespace;
        # the apply below then takes the namespace over from the manifest.
        machine.succeed("kubectl create namespace ${ns}")
        machine.succeed("kubectl apply --dry-run=server -f ${testManifests}/kwaainet.yaml")
        machine.succeed("kubectl apply -f ${testManifests}/kwaainet.yaml")

    with subtest("the pod starts from an empty volume and turns Ready"):
        wait_ready()
        # The image holds only kwaainet, so these are checked from the host.
        uids = machine.succeed("ps -o uid= -C kwaainet").split()
        assert uids and set(uids) == {"10000"}, f"kwaainet runs as uids {uids}"
        # The volume (local-path) holds what the node wrote on first start.
        machine.succeed("stat -c %u /var/lib/rancher/k3s/storage/*_${ns}_data-kwaainet-0/config.yaml | grep -qx 10000")
        machine.succeed("test -s /var/lib/rancher/k3s/storage/*_${ns}_data-kwaainet-0/identity.key")
        # Ready is the P2P port open; startup ends after the first announce,
        # which takes tens of seconds here as the bootstrap dials fail.
        wait_node_running()
        first = peer_id()
        print(f"peer ID {first}")

    with subtest("a deleted pod exits cleanly and comes back with the same identity"):
        restarts = kubectl("get pod kwaainet-0 -o jsonpath={.status.containerStatuses[0].restartCount}").strip()
        assert restarts == "0", f"container restarts before the delete: {restarts}"
        # The pod's logs go with it, so follow them to a file first.
        machine.succeed("(kubectl -n ${ns} logs -f kwaainet-0 -c kwaainet > /tmp/stop.log 2>&1 &)")
        machine.wait_until_succeeds("test -s /tmp/stop.log")
        start = time.monotonic()
        kubectl("delete pod kwaainet-0 --wait=true --timeout=60s")
        took = time.monotonic() - start
        # The grace period is 30 s; a node that ignored SIGTERM would take
        # all of it and be killed.
        assert took < 20, f"pod deletion took {took:.0f}s"
        # Fast is not enough: the node took the signal and ran its shutdown
        # to the end, rather than dying of it or panicking.
        machine.wait_until_succeeds("grep -qF 'KwaaiNet node stopped' /tmp/stop.log", timeout=30)
        stop_log = machine.succeed("cat /tmp/stop.log")
        assert "Received SIGTERM" in stop_log, f"no SIGTERM in the node's log:\n{stop_log[-2000:]}"
        assert "panicked" not in stop_log, f"the node panicked:\n{stop_log[-2000:]}"
        wait_ready()
        wait_node_running()
        again = peer_id()
        assert again == first, f"peer ID changed across a pod restart: {first} -> {again}"
        restarts = kubectl("get pod kwaainet-0 -o jsonpath={.status.containerStatuses[0].restartCount}").strip()
        assert restarts == "0", f"container restarts after the delete: {restarts}"
  '';
}
