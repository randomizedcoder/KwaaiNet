# Nix support for KwaaiNet

Nix provides reproducible builds, a development shell with all dependencies
pinned, and automated tests — all from a single `flake.nix`.

## Goals

The goals of using Nix in this repository are to:
- **Simplify onboarding** — make it easy to get started with KwaaiNet on any
  Linux or macOS system
- **Improve reproducibility** — ensure consistent build environments across
  developers (no more "it worked on my machine")
- **Reduce setup friction** — eliminate dependency conflicts and version
  mismatches; a single `nix build` or `nix develop` is all you need

Feedback and pull requests are welcome.  If we're missing a tool, please open
an issue or PR.  See `distrib/nix/packages.nix` for package definitions.

---

## Getting started

### 1. Install Nix

Choose **multi-user** (daemon) or **single-user**:

- **Multi-user install** (recommended on most distros):
  ```bash
  bash <(curl -L https://nixos.org/nix/install) --daemon
  ```

- **Single-user install**:
  ```bash
  bash <(curl -L https://nixos.org/nix/install) --no-daemon
  ```

See also: [Nix installation manual](https://nix.dev/manual/nix/2.24/installation/)

#### Video tutorials

| Platform | Video |
|----------|-------|
| Ubuntu | [Installing Nix on Ubuntu](https://youtu.be/cb7BBZLhuUY) |
| Fedora | [Installing Nix on Fedora](https://youtu.be/RvaTxMa4IiY) |

### 2. Enable flakes (if needed)

Nix flakes are an opt-in feature.  If you haven't enabled them yet:

**Option A — one-time flag** (no config change):
```bash
nix --extra-experimental-features 'nix-command flakes' develop .
```

**Option B — permanent** (recommended):
```bash
test -d /etc/nix || sudo mkdir /etc/nix
echo 'experimental-features = nix-command flakes' | sudo tee -a /etc/nix/nix.conf
```

After this, all `nix build`, `nix develop`, and `nix flake` commands work
without extra flags.

See also: [Nix Flakes Wiki](https://nixos.wiki/wiki/flakes)

### 3. Build or enter the dev shell

```bash
# Build kwaainet (produces ./result/bin/kwaainet)
nix build

# Or enter a development shell with Rust, protobuf, and formatters
nix develop
```

### 4. First run considerations

On first execution, Nix will download and build all dependencies — this can
take several minutes depending on your internet speed.  On subsequent runs Nix
reuses its cache in `/nix/store/` and startup is essentially instantaneous.

Nix will **not** interact with any system packages you already have installed.
The Nix versions are isolated and effectively "disappear" when you exit the
development shell.

---

## Quick reference

By default, `nix build` writes every output to a single `./result` symlink —
building a different package overwrites the previous one.  A root `Makefile`
solves this by passing `-o result-<name>` to each build, giving every package
its own symlink (`result-kwaainet`, `result-proto`, etc.) so multiple
outputs coexist.  Use `make -j` for parallel builds.

### Binaries

| Make target | Nix equivalent | Output |
|-------------|---------------|--------|
| `make` | build the kwaainet binary | `result-kwaainet` |
| `make kwaainet` | `nix build .#kwaainet` | `result-kwaainet` |
| `make proto` | `nix build .#protoRs` | `result-proto` |

### OCI containers (Linux only)

| Make target | Nix equivalent | Output |
|-------------|---------------|--------|
| `make containers` | build all containers | `result-*-container` |
| `make kwaainet-container` | `nix build .#kwaainet-container` | `result-kwaainet-container` |
| `make kwaainet-all-container` | `nix build .#kwaainet-all-container` | `result-kwaainet-all-container` |

> **Note:** Container images use `dockerTools.streamLayeredImage` which is
> Linux-only.  On macOS (Darwin), container packages are not available.

### Kubernetes

| Make target | Nix equivalent | Output |
|-------------|---------------|--------|
| `make k8s-manifests` | `nix build .#kwaainet-k8s-manifests` | `result-k8s-manifests/kwaainet.yaml` |

### Tests, checks, and utilities

| Make target | Nix equivalent | Description |
|-------------|---------------|-------------|
| `make check` | `nix flake check` | smoke test + clippy + cargo test (+ the NixOS VM test on Linux, needs KVM) |
| `make test` | `nix run .#test-two-node` | two-node integration test |
| `make test-containers` | `nix run .#test-containers` | container image test suite |
| `make test-nixos` | `nix build .#test-nixos-module -L` | NixOS module VM test (KVM, or a Mac with a Linux builder) |
| `make test-k8s` | `nix build .#test-k8s -L` | the Kubernetes manifests in k3s, in a VM (Linux, KVM) |
| `make test-lifecycle` | `nix run .#kwaainet-lifecycle-test-all` | microVM lifecycle tests on this host's architecture (Linux, KVM) |
| `make test-lifecycle-all` | `nix run .#kwaainet-lifecycle-test-<arch>-all`, each arch | the same on every architecture (aarch64 and riscv64 emulated) |
| `make network-setup` | `sudo nix run .#kwaainet-microvm-network-setup` | the TAP bridge for the two- and four-node tests |
| `make test-everything` | — | check, test, test-containers, test-cross, test-k8s, test-lifecycle in turn |
| `make fmt` | `nix fmt -- <files>` | format every tracked Nix file |
| `make develop` | `nix develop` | enter development shell; `kwaainet-help` there lists these targets |
| `make clean` | — | remove all result symlinks |

### Nix-only targets

These have no Makefile wrapper — call `nix` directly:

| Command | Description |
|---------|-------------|
| `nix build .#cargoArtifacts` | Build only workspace dependencies (crane cache layer) |

## Outputs

```
packages.default                kwaainet CLI
packages.kwaainet               (same as default)
packages.cargoArtifacts         cached workspace dependency artifacts (crane)
packages.protoRs                pre-generated prost Rust code from p2pd.proto
packages.kwaainet-container     OCI image stream script — kwaainet (Linux only)
packages.kwaainet-all-container OCI image — all binaries in one image (Linux only)
packages.test-two-node          two-node integration test script
packages.test-containers        container image test suite (Linux only)
packages.kwaainet-k8s-manifests Kubernetes manifests for kwaainet-container (kwaainet.yaml)
packages.test-k8s               the manifests in k3s, in a VM (Linux only, KVM)
packages.kwaainet-cuda          kwaainet with --features cuda (x86_64-linux only; unfree;
                                expects the host NVIDIA driver in /usr/lib64 — edit
                                cudaDriverLibPath in flake.nix for other distros)

# Cross-compiled packages (x86_64-linux only):
packages.kwaainet-aarch64-linux-gnu         ARM64 dynamic binary
packages.kwaainet-aarch64-linux-musl        ARM64 static binary
packages.kwaainet-x86_64-linux-musl         x86_64 static binary
packages.*-container-<target>               cross-arch OCI images
packages.test-cross-smoke-<target>          QEMU smoke tests

devShells.default               full dev environment (Rust, protobuf, etc.)

checks.clippy                   workspace-wide clippy (--deny warnings)
checks.cargoTest                workspace-wide cargo test
checks.kwaainet-smoke           sandboxed smoke test (--help, setup, identity)
packages.test-nixos-module      VM test of services.kwaainet (Linux: KVM; darwin: Linux builder)
checks.nixos-module             the same VM test, in `nix flake check` on Linux
checks.k8s-manifests-lint       kube-linter over the Kubernetes manifests

# MicroVM lifecycle tests (Linux only). <arch> is the host's in packages;
# the emulated ones (aarch64 and riscv64 on x86_64-linux) are in
# legacyPackages, which `nix run .#...` also finds but `nix flake check`
# leaves alone: evaluating a guest for another architecture builds part of
# nixpkgs for it.
packages.kwaainet-lifecycle-test-<arch>-<variant>  single-node, two-node, four-node
packages.kwaainet-lifecycle-test-<arch>-all         one architecture's (--only VARIANT)
packages.kwaainet-lifecycle-test-all               the host architecture's
packages.kwaainet-microvm-<arch>-single-node       the single-node VM, to boot by hand
packages.kwaainet-microvm-{check-host,network-setup,network-teardown}
legacyPackages.kwaainet-{lifecycle-test,microvm}-<emulated arch>-...  the same, emulated

nixosModules.default            services.kwaainet (also nixosModules.kwaainet)

formatter                       nixfmt
```

## Understanding the Nix environment

### Nix build vs development shell

Nix provides two distinct modes of operation.  Understanding the difference
helps avoid confusion:

**`nix build` (derivation)**:
- Source code is copied into `/nix/store/` (read-only, sandboxed)
- Build happens in a pure, isolated environment (no network, no home dir)
- Output is a deterministic, immutable store path
- Ideal for CI, releases, and reproducible artifacts

**`nix develop` (development shell)**:
- Works with your actual source code in your working directory
- Provides the same toolchain as the build, but in an interactive shell
- You can edit files, run `cargo build`, iterate, and use git normally
- Tools "disappear" when you exit the shell — nothing is installed globally

The `flake.nix` provides both: `nix build .#kwaainet` for the former,
`nix develop` for the latter.

See also: [Development environment with nix-shell](https://nixos.wiki/wiki/Development_environment_with_nix-shell)

### What this repository provides

The Nix setup consists of `flake.nix`, `flake.lock`, and modular files in
`distrib/nix/`:

- **`flake.nix`** — main entry point; wires up builds, containers, tests,
  cross-compilation, and the dev shell
- **`flake.lock`** — pins exact versions so all developers use identical inputs
- **`distrib/nix/packages.nix`** — shared dependency lists (DRY across build + devshell)
- **`distrib/nix/crane.nix`** — two-phase Rust build (cached deps + source)
- **`distrib/nix/proto.nix`** — protobuf codegen derivation
- **`distrib/nix/containers.nix`** — OCI container images
- **`distrib/nix/cross.nix`** — cross-compilation module
- **`distrib/nix/devshell.nix`** — development shell configuration
- **`distrib/nix/tests/`** — test infrastructure (smoke, two-node, containers, cross)
- **`Makefile`** — convenience targets wrapping nix commands

All Nix packages are sourced from [nixpkgs](https://github.com/NixOS/nixpkgs/)
and are searchable at [search.nixos.org](https://search.nixos.org/packages?channel=unstable).

---

## Architecture

```
flake.nix                 orchestrator — wires modules together
Makefile                  build targets with dedicated output symlinks
distrib/nix/
  packages.nix            shared dependency lists (DRY across build + devshell)
  proto.nix               protobuf codegen derivation (protoc + protoc-gen-prost)
  crane.nix               two-phase Rust build (crane: buildDepsOnly + buildPackage)
  cross.nix               cross-compilation module (reuses crane/containers with cross pkgs)
  containers.nix          OCI container images (streamLayeredImage)
  devshell.nix            nix develop environment
  overlays/
    cross-fixes.nix       overlay to disable broken tests under cross-compilation
  shell-functions/
    ascii-art.nix         logo display on nix develop entry
  tests/
    default.nix           test orchestration — maps checks + runnable packages
    containers.nix        container image tests (load, size, run)
    cross-smoke.nix       QEMU user-mode smoke test for cross-compiled binaries
    smoke.nix             sandboxed: --help, setup, identity show
    two-node.nix          integration: two nodes, distinct identities, port config
```

### Design decisions

- **Crane two-phase build** — dependencies are compiled once in `buildDepsOnly`
  (keyed on `Cargo.lock`) and cached.  Source-only changes skip dependency
  compilation entirely, cutting rebuild times from ~5-10 min to ~1-2 min.
  Crane reads `Cargo.lock` directly — no `cargoHash` to maintain.
- **Minimal OCI containers** — each container includes only the binary, CA
  certificates (`cacert`), and timezone data (`tzdata`).  No shell, no
  coreutils — minimal attack surface.  Built with `streamLayeredImage` so
  there is no intermediate tarball; the output is a script that streams
  directly to `docker load` or `podman load`.
- **Modular `distrib/nix/` layout** — the flake delegates to single-purpose modules
  (following the pattern used by the redpanda and xdp2 Nix setups).
- **Protobuf codegen as a separate derivation** — the upstream `build.rs` runs
  `protoc` via `prost_build` to generate Rust types from `p2pd.proto`.  The
  `proto.nix` derivation runs `protoc` + `protoc-gen-prost` (both from nixpkgs)
  to produce `p2pd.pb.rs`.  Because Nix tracks the hash of the proto source
  directory, the derivation automatically rebuilds whenever `p2pd.proto` changes.
  The `crane.nix` patches `build.rs` to copy this pre-generated file instead of
  running `prost_build`, eliminating `protobuf` as a build-time dependency of
  the Rust package.
- **`packages.nix` as single source of truth** — build inputs are defined once
  and shared by `crane.nix` and `devshell.nix`.
- **Smoke test in sandbox, integration tests outside** — the smoke test verifies
  the binary works without network access (`nix flake check`).  The two-node
  test and container tests need runtime resources (localhost networking, container
  runtime) so they are runnable scripts, not sandboxed checks.
- **Version from Cargo.toml** — `crane.nix` reads the workspace version via
  `builtins.fromTOML`, so the Nix package version stays in sync automatically.

## Hashes

There are none to fill in.  The Rust build uses crane, which reads `Cargo.lock`
directly, and the protobuf derivation is hashed from its source directory.
When Cargo dependencies change, rebuild is automatic.

## Multi-architecture support

The flake uses `flake-utils.lib.eachDefaultSystem`, which covers native builds
on `x86_64-linux`, `aarch64-linux`, `x86_64-darwin`, and `aarch64-darwin`.

### Cross-compilation (x86_64-linux only)

From an x86_64-linux host, you can cross-compile for four additional targets:

| Target | Suffix | Notes |
|--------|--------|-------|
| `aarch64-unknown-linux-gnu` | `-aarch64-linux-gnu` | ARM64, dynamic (glibc) |
| `aarch64-unknown-linux-musl` | `-aarch64-linux-musl` | ARM64, static |
| `x86_64-unknown-linux-musl` | `-x86_64-linux-musl` | x86_64, static |
| `riscv64gc-unknown-linux-gnu` | `-riscv64-linux-gnu` | RISC-V 64-bit, dynamic (glibc) |

#### How Nix cross-compilation works

Nix handles cross-compilation at the package-set level rather than requiring
per-project toolchain configuration.  The key mechanism is importing nixpkgs
with a `crossSystem`:

```nix
pkgsCross = import nixpkgs {
  localSystem = "x86_64-linux";           # build host
  crossSystem = { config = "aarch64-unknown-linux-gnu"; };  # target
};
```

This produces a complete package set (`pkgsCross`) where every package —
compilers, libraries, build tools — is configured to run on the build host
but produce binaries for the target architecture.  nixpkgs handles the
cross-toolchain setup (GCC/binutils for the target, pkg-config wiring,
sysroot paths) automatically.

KwaaiNet's cross-compilation reuses the same build modules unchanged:

```
flake.nix
  ├─ native build (existing)
  │   └─ crane.nix → kwaainet
  │
  └─ cross builds (x86_64-linux only)
      └─ distrib/nix/cross.nix (for each crossSystem)
          ├─ pkgsCross = import nixpkgs { localSystem; crossSystem; overlays; }
          ├─ crane.nix  (reused — craneLib built from pkgsCross)
          └─ containers.nix (reused — streamLayeredImage for target arch, Linux only)
```

Each language toolchain picks up the cross configuration differently:

- **Rust (crane)** — `crane.mkLib pkgsCross` produces a crane library that uses
  the cross Rust toolchain.  `CARGO_BUILD_TARGET` is set to the Rust target
  triple (e.g., `aarch64-unknown-linux-gnu`).  Cargo reads per-target rustflags
  from `core/.cargo/config.toml` automatically (e.g., fp16 flags for aarch64).
- **OCI containers** — `dockerTools.streamLayeredImage` from `pkgsCross` produces
  images with the correct architecture metadata (e.g., `linux/arm64`).

The `distrib/nix/overlays/cross-fixes.nix` overlay disables test suites for a few
nixpkgs packages (`boehmgc`, `libuv`) that fail under cross-compilation because
they try to execute target-architecture binaries on the build host.

#### What has been tested

All cross-compiled outputs have been built and verified from an x86_64-linux
host:

**Binaries** (1 per target, 4 total):

| Binary | aarch64-gnu | aarch64-musl | x86_64-musl | riscv64-gnu |
|--------|:-----------:|:------------:|:-----------:|:-----------:|
| kwaainet | PASS | PASS | PASS | PASS |

**OCI container images** (3 per target, 12 total):

| Container | aarch64-gnu | aarch64-musl | x86_64-musl | riscv64-gnu |
|-----------|:-----------:|:------------:|:-----------:|:-----------:|
| kwaainet-container | PASS | PASS | PASS | PASS |

**QEMU user-mode smoke tests** (1 per target, 4 total):

| Target | Emulation | `--help` | `--version` |
|--------|-----------|:--------:|:-----------:|
| aarch64-gnu | qemu-aarch64 + glibc sysroot | PASS | PASS |
| aarch64-musl | qemu-aarch64 (static binary) | PASS | PASS |
| x86_64-musl | native (same CPU arch) | PASS | PASS |
| riscv64-gnu | qemu-riscv64 + glibc sysroot | PASS | PASS |

**Binary verification:**

| Target | `file` output | `ldd` output |
|--------|---------------|--------------|
| aarch64-gnu | `ELF 64-bit LSB pie executable, ARM aarch64` | dynamically linked (glibc) |
| aarch64-musl | `ELF 64-bit LSB pie executable, ARM aarch64` | `not a dynamic executable` |
| x86_64-musl | `ELF 64-bit LSB pie executable, x86-64` | musl-linked |
| riscv64-gnu | `ELF 64-bit LSB pie executable, UCB RISC-V` | dynamically linked (glibc) |

**Native regression:** `nix flake check` (clippy + cargo test + smoke test)
passes with no regressions after the cross-compilation changes.

#### Building cross targets

```bash
# Build a single cross target
nix build .#kwaainet-aarch64-linux-gnu
nix build .#kwaainet-aarch64-linux-musl
nix build .#kwaainet-x86_64-linux-musl
nix build .#kwaainet-riscv64-linux-gnu

# Build all binaries for a target (sequential within target)
make cross-aarch64-gnu
make cross-aarch64-musl
make cross-x86_64-musl
make cross-riscv64-gnu

# Build all cross targets in parallel
make -j cross

# Build cross OCI container images
make -j cross-containers

# Verify the binary architecture
file result-kwaainet-aarch64-linux-gnu/bin/kwaainet
# → ELF 64-bit LSB pie executable, ARM aarch64 ...

# Verify static linking (musl targets)
ldd result-kwaainet-aarch64-linux-musl/bin/kwaainet
# → not a dynamic executable
```

#### Cross smoke tests

Cross-compiled binaries are verified using QEMU user-mode emulation.  For
aarch64 targets, `qemu-aarch64` runs the ARM64 binary on the x86_64 host.
For riscv64, `qemu-riscv64` does the same.  For x86_64-musl, no emulation
is needed since it's the same CPU architecture.

Static (musl) binaries run under QEMU without any sysroot — they have no
dynamic library dependencies.  Dynamic (glibc) binaries need the cross libc
as a `QEMU_LD_PREFIX` so the dynamic linker can resolve shared libraries.

```bash
# Run all cross smoke tests
make test-cross

# Or individually
nix build .#test-cross-smoke-aarch64-linux-gnu
nix build .#test-cross-smoke-aarch64-linux-musl
nix build .#test-cross-smoke-x86_64-linux-musl
nix build .#test-cross-smoke-riscv64-linux-gnu
```

#### Limitations

- Cross-compilation is only available from `x86_64-linux` hosts
- Darwin targets (macOS) require Xcode SDK — not supported from Linux
- Windows MSVC targets require the MSVC linker — not supported from Linux
- First cross build is slow (compiles cross toolchain + all deps); subsequent
  builds use the Nix cache

## OCI containers

Each binary is available as a minimal OCI container image built with
`streamLayeredImage`.  Images contain only the binary, CA certificates, and
timezone data — no shell, no coreutils.

```bash
# Build and load a container image
make kwaainet-container
./result-kwaainet-container | docker load    # or: podman load
docker run --rm kwaainet:0.3.25 --help

# Build all containers in parallel
make -j containers

# Run the container test suite (requires podman or docker)
make test-containers
```

Container images are tagged with the workspace version from `core/Cargo.toml`
(e.g., `kwaainet:0.3.25`).

| Container | Exposed port | Contents |
|-----------|-------------|----------|
| `kwaainet` | — | kwaainet binary |
| `kwaainet-all` | — | all binaries |

All containers include `SSL_CERT_FILE` and `TZDIR` environment variables
pre-configured for TLS and log timestamps.

## Kubernetes

`kwaainet-k8s-manifests` (`distrib/nix/k8s`) is one `kwaainet.yaml` with a
namespace, a headless Service and a StatefulSet running `kwaainet-container`.

```bash
make k8s-manifests
kubectl apply -f result-k8s-manifests/kwaainet.yaml
kubectl -n kwaainet logs -f kwaainet-0
kubectl -n kwaainet exec kwaainet-0 -- kwaainet p2p info
```

- **A StatefulSet, not a Deployment.** The identity key lives in
  `KWAAINET_HOME` (`/data`), on a volume claim per pod, so each replica keeps
  its peer ID across restarts and reschedules. A volume shared between
  replicas would give them all one peer ID.
- **The pod**: an init container runs `kwaainet setup`; the node runs
  `kwaainet run-node --port 8080 --no-gpu` in the foreground as UID 10000,
  on a read-only root filesystem with no capabilities, `/tmp` an `emptyDir`.
  Auto-update is off (`KWAAINET_NO_AUTO_UPDATE`): a new version is a new image.
  The probes connect to the P2P port; the node has no HTTP endpoint.
- **The image** defaults to `kwaainet:<version>`, the name
  `make kwaainet-container` loads. A cluster has to be able to pull it: push
  it to a registry and override the reference, or import it on each node.
  Everything at the top of `distrib/nix/k8s/default.nix` can be overridden:

  ```nix
  kwaainet.packages.x86_64-linux.kwaainet-k8s-manifests.override {
    image = "registry.example/kwaainet:0.7.7";
    replicas = 3;
    storageClassName = "fast";
    extraArgs = [ "--no-gpu" "--public-name" "k8s-node" ];
  }
  ```
- **Reachability.** The node joins the public network with its defaults, but
  the headless Service is reachable only inside the cluster. For peers
  outside it to dial in, expose the port (a `hostPort` or NodePort) and
  announce it with `--announce-addr` in `extraArgs`. `extraArgs` is the same
  for every replica, so that suits `replicas = 1`; more replicas would all
  announce one address (and a `hostPort` clashes when two land on one
  node).

The manifests are built from Nix attribute sets and linted with
kube-linter's default checks during the build (`checks.k8s-manifests-lint`).
`make test-k8s` applies them in a single-node k3s in a VM, with the image
imported and no network; see [Kubernetes test](#kubernetes-test).

## NixOS module

`nixosModules.default` runs a node as the `kwaainet` system service. The
package defaults to this flake's `kwaainet` for the host's system.

```nix
{
  inputs.kwaainet.url = "github:Kwaai-AI-Lab/KwaaiNet";

  outputs = { nixpkgs, kwaainet, ... }: {
    nixosConfigurations.node = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        kwaainet.nixosModules.default
        {
          services.kwaainet = {
            enable = true;
            openFirewall = true;
            settings = {
              port = 8080;
              public_name = "my-node";
            };
          };
        }
      ];
    };
  };
}
```

| Option | Default | Description |
|--------|---------|-------------|
| `enable` | `false` | Run the node |
| `package` | the flake's `kwaainet` | The kwaainet package |
| `settings` | `{ port = 8080; }` | Keys written into `config.yaml` before each start; `port` must be 1024 or above (the unit has no capabilities) |
| `extraArgs` | `[ ]` | Extra flags for `kwaainet run-node` (the flags `start` takes) |
| `openFirewall` | `false` | Open `settings.port`: TCP, plus UDP (QUIC) unless `settings.enable_quic` is `false`. A `--port` in `extraArgs` is not opened |

State lives in `/var/lib/kwaainet`, which is the node's `KWAAINET_HOME`:
`config.yaml`, the identity key, `run/` and `logs/`. On every start the unit
runs `kwaainet setup`, merges `settings` over `config.yaml` and parses the
result in a scratch copy. A value the node cannot read stops the unit before
the node starts, and leaves `config.yaml` unchanged. A misspelt key is ignored,
as it would be in `config.yaml` itself. Keys you set in `settings` win. Keys
you don't set keep whatever the file holds, because operators (`kwaainetctl
config set`, with the node stopped) and the shard server's rebalancing also
write to it, so removing a key from `settings` leaves its last value there. `initial_peers` set here
replaces the whole list. An empty list does not mean "no peers": the node then
falls back to the public bootstrap peers.

The unit sets `KWAAINET_NO_AUTO_UPDATE=1`. To upgrade, update the flake input
and rebuild the system. A failed node restarts after 5 s, with no start rate
limit, since the 5 s delay already keeps a crash loop slow and systemd's
default limit would only refuse quick manual restarts. It is sandboxed (`distrib/nix/modules/hardening.nix`):
no capabilities, a read-only system, and nothing executable outside
`/nix/store`. These are defaults, so a plain assignment overrides one. A CUDA
node has to turn off `PrivateDevices` and
`MemoryDenyWriteExecute`, and add the driver's package (for `nvidia-smi`) to
`systemd.services.kwaainet.path`.

The node's control socket is `/run/kwaainet/control.sock` (`KWAAINET_SOCKET`),
because the default, `/tmp/kwaai-p2pd.sock`, would be in the unit's private
`/tmp`. The module installs `kwaainetctl`, which runs the CLI as the service
user with the module's `KWAAINET_*` variables (not anything else added to the
unit's `environment`). Run it as root:

```bash
kwaainetctl status
kwaainetctl p2p info
journalctl -u kwaainet -f
```

## Development workflow

```bash
# Enter dev shell with Rust, protobuf, and formatters
nix develop

# Build from source (inside dev shell, same as non-Nix workflow)
cd core
cargo build
cargo test --all

# Every make target and test, from inside the shell
kwaainet-help

# Format Nix files (or: nix fmt -- FILE...)
make fmt

# Build via Makefile (preferred — uses dedicated output symlinks)
make kwaainet
./result-kwaainet/bin/kwaainet --help
```

## Tests

### Smoke test (sandboxed)

```bash
make check    # or: nix flake check
```

Verifies `kwaainet --help`, `setup`, `identity show`, and `config show` all
succeed without network access.  Also runs workspace-wide clippy and cargo test.

### Two-node integration test

```bash
make test    # or: nix run .#test-two-node
```

Creates two isolated node environments with separate `HOME` directories,
generates distinct identities, configures different P2P ports, starts both
nodes, and verifies they are running.

### NixOS module test

```bash
make test-nixos    # or: nix build .#test-nixos-module -L
```

Boots a VM with `services.kwaainet` enabled. It has no internet access, and its
`initial_peers` points at a documentation address (RFC 5737). The VM drops
packets to that address, so dials hang the way they do against a dead peer
and the initial announce takes about a minute on every host. It checks that:

- the settings reach `config.yaml`, settings win over the file, and keys they
  don't set survive a restart
- a stop that arrives during startup (the initial announce) stops the node at
  once rather than ending in a SIGKILL
- the node starts with `run/` missing, and stops and starts again when `run/`
  is removed while it runs
- a SIGINT to the whole process group stops the node and its storage child
  cleanly, and after a SIGKILL (stale PID file) systemd brings it back
- an empty `KWAAINET_HOME` gives a new config and a new identity
- a setting the node cannot parse fails the unit before the node starts

It is part of `nix flake check` on Linux, so that needs KVM there.

It also runs on a Mac (`nix build .#test-nixos-module`). The VM is then
aarch64-linux on Apple silicon, so it needs a Linux builder to build the guest
(for example nix-darwin's `nix.linux-builder`), and the Mac's Nix has to list
`apple-virt` in `system-features`. QEMU then runs the guest with Apple's
hypervisor. It is not in `nix flake check` on darwin, so a Mac without a Linux
builder can still run the checks.

### MicroVM lifecycle tests

```bash
make test-lifecycle-x86_64-single-node   # or: nix run .#kwaainet-lifecycle-test-x86_64-single-node
make network-setup                       # once, with sudo: the bridge for the next two
make test-lifecycle-x86_64-four-node
make test-lifecycle                      # every variant on this host's architecture
make test-lifecycle-aarch64-all          # every variant on one architecture
make test-lifecycle-all                  # ... and on aarch64 and riscv64
```

Each test boots NixOS microVMs ([microvm.nix](https://github.com/microvm-nix/microvm.nix))
running `services.kwaainet`, checks them over SSH, and powers them off. The
VMs share the host's `/nix/store` over 9p. A test prints what it checks; on a
failure it shows the end of each VM's console and keeps the console logs.

| Variant | VMs | Network | Checks |
|---------|-----|---------|--------|
| `single-node` | 1 | QEMU user-mode, SSH on 127.0.0.1:155x2 | the node starts with the public bootstrap peers refused, and the VM cannot reach the internet |
| `two-node` | 2 | the TAP bridge | the node dials the bootstrap VM and the bootstrap sees it |
| `four-node` | 4 | the TAP bridge | the same for three nodes, and each finds the other two through the DHT, having been given only the bootstrap's address |

Every variant then takes one node through a restart (same identity), a
SIGINT to its whole process group (caught, exit 0), a stop with `run/`
deleted under the running node and a start without it, and a start from an
empty `KWAAINET_HOME` (new identity). In the
two- and four-node variants the node must be back in the network after each,
and all of them must reconnect after the bootstrap restarts. At the end each
VM stops kwaainet (the unit must end in `success`) and powers off with
`systemctl poweroff --force`: an ordinary poweroff can stall in the guest's
systemd once the 9p store unmount needs a retry, which is not kwaainet's doing.

On x86_64 with KVM, two-node and four-node take a minute or two. Single-node
takes about fifteen: every start spends two minutes failing to announce to
the refused public bootstrap peers (six STORE attempts at about 20 s each)
before it logs "node running".

**No public network.** Each VM's nftables output chain refuses everything but
loopback and the test prefix, and the bridge has no uplink: the host does no
NAT or forwarding for it. VM A is an in-test bootstrap with a fixed test
identity (`constants.nix`) and `announce_self: false`; the others list only A
in `initial_peers`. The bridge is unique-local space (`fd00:c0aa:1::/64`), so
those VMs set `only_global_ips: false`, as a sealed network would.

**The bridge.** `make network-setup` (`sudo nix run
.#kwaainet-microvm-network-setup`) creates `kwaaibr0` with `fd00:c0aa:1::1`
and four TAP devices owned by the user who ran sudo. If `br_netfilter` is
loaded (Docker loads it), it also sets `net.bridge.bridge-nf-call-ip{,6}tables`
to 0 so the host's firewall does not drop frames between the VMs; that is
host-wide and teardown leaves it. `nix run .#kwaainet-microvm-check-host` says
what is missing; without the bridge the `-all` scripts report the two- and
four-node tests as not run and fail. Only one two- or four-node test runs at a
time.

**Architectures.** The host's own runs under KVM. On an x86_64 host, aarch64
and riscv64 run under QEMU's TCG emulation with the cross-compiled kwaainet,
and take several times longer (`timeScale` in `constants.nix`). The aarch64
guest's NixOS comes from nixpkgs' aarch64 package set, which is in the binary
cache but needs a builder for aarch64-linux (`boot.binfmt.emulatedSystems` on
NixOS). The riscv64 guest's NixOS is cross-compiled, which needs no such
builder but is not cached: the first build takes hours.

These are runnable scripts, not checks: they need `/dev/kvm`, and the
bridge, so they are not part of `nix flake check`.

### Kubernetes test

```bash
make test-k8s    # or: nix build .#test-k8s -L
```

A NixOS VM runs k3s from its airgap images, with `kwaainet-container`
imported and no route to the internet. It applies the manifests (first with
`--dry-run=server`), then checks that:

- the pod turns Ready from an empty volume, runs as UID 10000, and writes its
  config and identity key to the volume;
- a pod deletion finishes well inside the 30 s grace period, so the node
  exited on SIGTERM rather than being killed;
- the recreated pod has the same peer ID.

The k3s airgap images are a large download, so this is a package to run,
not part of `nix flake check`.

### Container image test

```bash
make test-containers    # or: nix run .#test-containers
```

Requires `podman` or `docker`.  For each container image:
1. Streams and loads the image into the container runtime
2. Verifies the image size is under 200 MB
3. Runs the binary inside the container to verify it starts

## Updating dependencies

Nix pins every input via `flake.lock`.  The sections below cover the kinds of
update you will encounter.

### Updating nixpkgs (and other flake inputs)

```bash
# Update all flake inputs (nixpkgs, flake-utils, crane, microvm) to latest
nix flake update

# Update only nixpkgs
nix flake update nixpkgs

# Pin nixpkgs to a specific commit
nix flake update nixpkgs --url github:NixOS/nixpkgs/<commit>
```

After updating, rebuild to verify nothing broke:

```bash
make all && make check
```

Commit the updated `flake.lock` alongside any other changes.

### Updating Rust (Cargo) dependencies

When `core/Cargo.lock` changes (new crate versions, added/removed deps), crane
picks up the changes automatically — no hash to update.  Just rebuild:

```bash
cd core && cargo update && cd ..
make all
```

### Updating protobuf definitions

When `core/crates/kwaai-p2p-daemon/proto/p2pd.proto` changes, no manual action
is needed — Nix tracks the source hash and automatically rebuilds the `protoRs`
derivation (and anything that depends on it) on the next build.

To verify the generated code independently:

```bash
make proto
ls result-proto/
```

### Quick-reference: which hash lives where

| What changed | File to update | Field |
|---|---|---|
| `flake.lock` inputs | (auto via `nix flake update`) | — |
| `core/Cargo.lock` | (automatic — crane reads Cargo.lock) | — |
| `p2pd.proto` | (automatic — no hash to update) | — |
