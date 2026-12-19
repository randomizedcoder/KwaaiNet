# Kubernetes manifests for a KwaaiNet node, from kwaainet-container.
#
#   nix build .#kwaainet-k8s-manifests
#   kubectl apply -f result/kwaainet.yaml
#
# A StatefulSet rather than a Deployment: the node's identity key lives in
# KWAAINET_HOME, and a volume per pod keeps each replica's peer ID across
# restarts and reschedules. A shared volume would give every replica the
# same peer ID.
#
# The image must be one the cluster can pull. The default names the image
# `nix build .#kwaainet-container` loads; push it to a registry and override
# `image`, or load it on the nodes (`./result | docker load`, `k3s ctr images
# import`):
#
#   kwaainet-k8s-manifests.override { image = "registry.example/kwaainet:0.4.0"; }
#
# The node joins the public network with its defaults. Peers outside the
# cluster can reach it only if its P2P port is exposed (a NodePort or
# hostPort) and announced with `--announce-addr`, in `extraArgs`.
{
  lib,
  pkgs,
  kwaainet,
  image ? "kwaainet:${kwaainet.version}",
  imagePullPolicy ? "IfNotPresent",
  namespace ? "kwaainet",
  replicas ? 1,
  storageSize ? "1Gi",
  # A StorageClass name; null uses the cluster's default class.
  storageClassName ? null,
  extraArgs ? [ "--no-gpu" ],
  resources ? {
    requests = {
      cpu = "250m";
      memory = "512Mi";
    };
    limits = {
      cpu = "1";
      memory = "1Gi";
    };
  },
}:
let
  name = "kwaainet";
  port = 8080; # kwaainet's default P2P port
  uid = 10000; # not root; the image has no /etc/passwd, so a bare UID
  labels = {
    "app.kubernetes.io/name" = name;
    "app.kubernetes.io/component" = "node";
  };
  home = "/data";

  env = lib.mapAttrsToList (name: value: { inherit name value; }) {
    KWAAINET_HOME = home;
    HOME = home;
    # The image is immutable; a new version is a new image.
    KWAAINET_NO_AUTO_UPDATE = "1";
  };
  mounts = [
    {
      name = "data";
      mountPath = home;
    }
    # The root filesystem is read-only; the control socket and scratch
    # files go here.
    {
      name = "tmp";
      mountPath = "/tmp";
    }
  ];
  containerSecurity = {
    allowPrivilegeEscalation = false;
    readOnlyRootFilesystem = true;
    capabilities.drop = [ "ALL" ];
  };
  # A TCP connect to the P2P port: the node has no HTTP endpoint.
  tcpProbe = extra: { tcpSocket.port = "p2p"; } // extra;

  namespaceDoc = {
    apiVersion = "v1";
    kind = "Namespace";
    metadata = {
      name = namespace;
      inherit labels;
    };
  };

  # Headless: the StatefulSet's network identity (kwaainet-0.kwaainet...).
  serviceDoc = {
    apiVersion = "v1";
    kind = "Service";
    metadata = {
      inherit name namespace labels;
    };
    spec = {
      clusterIP = "None";
      selector = labels;
      ports = [
        {
          name = "p2p";
          inherit port;
          targetPort = "p2p";
          protocol = "TCP";
        }
      ];
    };
  };

  statefulSetDoc = {
    apiVersion = "apps/v1";
    kind = "StatefulSet";
    metadata = {
      inherit name namespace labels;
    };
    spec = {
      serviceName = name;
      inherit replicas;
      selector.matchLabels = labels;
      template = {
        metadata = {
          inherit labels;
        };
        spec = {
          automountServiceAccountToken = false;
          securityContext = {
            runAsNonRoot = true;
            runAsUser = uid;
            runAsGroup = uid;
            fsGroup = uid;
            seccompProfile.type = "RuntimeDefault";
          };
          # Writes config.yaml and creates run/ and logs/, as the NixOS
          # module's ExecStartPre does; idempotent.
          initContainers = [
            {
              name = "setup";
              inherit
                image
                imagePullPolicy
                env
                resources
                ;
              args = [ "setup" ];
              volumeMounts = mounts;
              securityContext = containerSecurity;
            }
          ];
          containers = [
            {
              inherit
                name
                image
                imagePullPolicy
                env
                resources
                ;
              # `run-node` is the node in the foreground: what `start --daemon`
              # spawns and what the NixOS module's unit runs.
              args = [
                "run-node"
                "--port"
                (toString port)
              ]
              ++ extraArgs;
              ports = [
                {
                  name = "p2p";
                  containerPort = port;
                  protocol = "TCP";
                }
              ];
              volumeMounts = mounts;
              securityContext = containerSecurity;
              startupProbe = tcpProbe {
                periodSeconds = 5;
                failureThreshold = 60;
              };
              readinessProbe = tcpProbe { periodSeconds = 10; };
              livenessProbe = tcpProbe {
                periodSeconds = 30;
                failureThreshold = 4;
              };
            }
          ];
          # SIGTERM: the node unannounces (at most 5 s) and exits.
          terminationGracePeriodSeconds = 30;
          volumes = [
            {
              name = "tmp";
              emptyDir = { };
            }
          ];
        };
      };
      volumeClaimTemplates = [
        {
          metadata.name = "data";
          spec = {
            accessModes = [ "ReadWriteOnce" ];
            resources.requests.storage = storageSize;
          }
          // lib.optionalAttrs (storageClassName != null) { inherit storageClassName; };
        }
      ];
    };
  };

  docs = [
    namespaceDoc
    serviceDoc
    statefulSetDoc
  ];

  # One YAML document per resource, in apply order.
  yaml = pkgs.runCommand "kwaainet-k8s.yaml" { nativeBuildInputs = [ pkgs.yq-go ]; } ''
    yq -p json -o yaml ea '.' ${
      lib.concatMapStringsSep " " (doc: pkgs.writeText "${doc.kind}.json" (builtins.toJSON doc)) docs
    } > $out
    n=$(yq ea '[.] | length' $out)
    [[ $n == ${toString (builtins.length docs)} ]] || { echo "$out: $n documents"; exit 1; }
  '';

  # kube-linter's default checks, offline. An object it cannot decode is
  # otherwise only a warning, and the checks then pass without it.
  lint = pkgs.runCommand "kwaainet-k8s-lint" { nativeBuildInputs = [ pkgs.kube-linter ]; } ''
    cp ${yaml} kwaainet.yaml
    kube-linter lint --fail-if-no-objects-found kwaainet.yaml
    touch $out
  '';
in
pkgs.runCommand "kwaainet-k8s-manifests"
  {
    passthru = {
      inherit
        yaml
        lint
        image
        namespace
        ;
    };
  }
  ''
    # Built only once the lint passes: ${lint}
    mkdir -p $out
    cp ${yaml} $out/kwaainet.yaml
  ''
