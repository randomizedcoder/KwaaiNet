# KwaaiNet build targets
#
# Each target writes its output to a dedicated result-<name> symlink,
# so builds don't overwrite each other.
#
# Parallel builds:
#   make -j all          build the kwaainet binary
#   make -j containers   build both OCI containers in parallel
#   make -j cross        cross-compile all targets in parallel
#   make -j all containers cross   build everything in parallel

.PHONY: all kwaainet proto \
        containers kwaainet-container kwaainet-all-container \
        cross cross-aarch64-gnu cross-aarch64-musl cross-x86_64-musl cross-riscv64-gnu \
        cross-containers cross-containers-aarch64-gnu cross-containers-aarch64-musl cross-containers-x86_64-musl cross-containers-riscv64-gnu \
        check test test-containers test-nixos test-k8s test-cross k8s-manifests fmt develop clean \
        test-lifecycle test-lifecycle-all test-everything network-setup network-teardown \
        ci-check ci-fmt ci-lint ci-test githooks

all: kwaainet

# --- Binaries ---

kwaainet:
	nix build .#kwaainet -o result-kwaainet

proto:
	nix build .#protoRs -o result-proto

# --- OCI Containers (Linux only) ---

containers: kwaainet-container kwaainet-all-container

kwaainet-container:
	nix build .#kwaainet-container -o result-kwaainet-container

kwaainet-all-container:
	nix build .#kwaainet-all-container -o result-kwaainet-all-container

# --- Kubernetes manifests (distrib/nix/k8s) ---

k8s-manifests:
	nix build .#kwaainet-k8s-manifests -o result-k8s-manifests

# --- Cross-compilation (x86_64-linux only) ---

cross: cross-aarch64-gnu cross-aarch64-musl cross-x86_64-musl cross-riscv64-gnu

cross-aarch64-gnu:
	nix build .#kwaainet-aarch64-linux-gnu -o result-kwaainet-aarch64-linux-gnu

cross-aarch64-musl:
	nix build .#kwaainet-aarch64-linux-musl -o result-kwaainet-aarch64-linux-musl

cross-x86_64-musl:
	nix build .#kwaainet-x86_64-linux-musl -o result-kwaainet-x86_64-linux-musl

cross-riscv64-gnu:
	nix build .#kwaainet-riscv64-linux-gnu -o result-kwaainet-riscv64-linux-gnu

# --- Cross OCI Containers ---

cross-containers: cross-containers-aarch64-gnu cross-containers-aarch64-musl cross-containers-x86_64-musl cross-containers-riscv64-gnu

cross-containers-aarch64-gnu:
	nix build .#kwaainet-container-aarch64-linux-gnu -o result-kwaainet-container-aarch64-linux-gnu
	nix build .#kwaainet-all-container-aarch64-linux-gnu -o result-kwaainet-all-container-aarch64-linux-gnu

cross-containers-aarch64-musl:
	nix build .#kwaainet-container-aarch64-linux-musl -o result-kwaainet-container-aarch64-linux-musl
	nix build .#kwaainet-all-container-aarch64-linux-musl -o result-kwaainet-all-container-aarch64-linux-musl

cross-containers-x86_64-musl:
	nix build .#kwaainet-container-x86_64-linux-musl -o result-kwaainet-container-x86_64-linux-musl
	nix build .#kwaainet-all-container-x86_64-linux-musl -o result-kwaainet-all-container-x86_64-linux-musl

cross-containers-riscv64-gnu:
	nix build .#kwaainet-container-riscv64-linux-gnu -o result-kwaainet-container-riscv64-linux-gnu
	nix build .#kwaainet-all-container-riscv64-linux-gnu -o result-kwaainet-all-container-riscv64-linux-gnu

# --- Tests & checks ---

check:
	nix flake check

test:
	nix run .#test-two-node

test-containers:
	nix run .#test-containers

# NixOS module VM test (Linux: KVM; darwin: a Linux builder and apple-virt)
test-nixos:
	nix build .#test-nixos-module -L -o result-test-nixos

# The Kubernetes manifests in a single-node k3s, in a VM (Linux, KVM)
test-k8s:
	nix build .#test-k8s -L -o result-test-k8s

test-cross:
	nix build .#test-cross-smoke-aarch64-linux-gnu -o result-test-cross-aarch64-gnu
	nix build .#test-cross-smoke-aarch64-linux-musl -o result-test-cross-aarch64-musl
	nix build .#test-cross-smoke-x86_64-linux-musl -o result-test-cross-x86_64-musl
	nix build .#test-cross-smoke-riscv64-linux-gnu -o result-test-cross-riscv64-gnu

# MicroVM lifecycle tests (Linux). The two- and four-node variants need the
# TAP bridge (make network-setup, once); without it they fail as not run.
#   make test-lifecycle                      every variant, this host's architecture
#   make test-lifecycle-all                  every variant, every architecture
#   make test-lifecycle-aarch64-all          every variant, one architecture
#   make test-lifecycle-aarch64-single-node  one test
test-lifecycle:
	nix run .#kwaainet-lifecycle-test-all

test-lifecycle-all:
	@failed=""; for a in x86_64 aarch64 riscv64; do \
	  if ! nix eval --raw .#kwaainet-lifecycle-test-$$a-all.name >/dev/null 2>&1; then \
	    echo "== $$a: no lifecycle tests on this host"; continue; \
	  fi; \
	  nix run .#kwaainet-lifecycle-test-$$a-all || failed="$$failed $$a"; \
	done; \
	if [ -n "$$failed" ]; then echo "lifecycle tests failed on:$$failed"; exit 1; fi

test-lifecycle-%:
	nix run .#kwaainet-lifecycle-test-$*

network-setup:
	sudo nix run .#kwaainet-microvm-network-setup

network-teardown:
	sudo nix run .#kwaainet-microvm-network-teardown

# Every test in series, stopping at the first failure.
test-everything:
	$(MAKE) check
	$(MAKE) test
	$(MAKE) test-containers
	$(MAKE) test-cross
	$(MAKE) test-k8s
	$(MAKE) test-lifecycle

# --- Native cargo checks (mirror CI; work without Nix) ---
#
# `make check` above runs the Nix-based gate (smoke test + clippy + tests).
# These targets are the cargo-direct equivalent — faster, no Nix required,
# matching the exact flags CI uses in .github/workflows/ci.yml.

ci-check: ci-fmt ci-lint ci-test

ci-fmt:
	cd core && cargo fmt --all -- --check

ci-lint:
	cd core && cargo clippy --all-targets -- -D warnings

ci-test:
	cd core && cargo test --all

# --- Git hooks ---
#
# Run `make githooks` once per clone to enable the tracked hooks under
# .githooks/. Sets core.hooksPath, so any later updates to the hook
# scripts ship with the repo — no need to re-run install.

githooks:
	git config core.hooksPath .githooks
	@echo "Enabled tracked git hooks → .githooks/"

# --- Utilities ---

# nixfmt reads stdin when given no files, so name them.
fmt:
	git ls-files -z '*.nix' | xargs -0 nix fmt --

develop:
	nix develop

clean:
	rm -f result result-kwaainet \
	      result-proto \
	      result-kwaainet-container result-kwaainet-all-container \
	      result-kwaainet-aarch64-linux-gnu \
	      result-kwaainet-aarch64-linux-musl \
	      result-kwaainet-x86_64-linux-musl \
	      result-kwaainet-container-aarch64-linux-gnu result-kwaainet-all-container-aarch64-linux-gnu \
	      result-kwaainet-container-aarch64-linux-musl result-kwaainet-all-container-aarch64-linux-musl \
	      result-kwaainet-container-x86_64-linux-musl result-kwaainet-all-container-x86_64-linux-musl \
	      result-kwaainet-riscv64-linux-gnu \
	      result-kwaainet-container-riscv64-linux-gnu result-kwaainet-all-container-riscv64-linux-gnu \
	      result-test-cross-aarch64-gnu result-test-cross-aarch64-musl result-test-cross-x86_64-musl result-test-cross-riscv64-gnu \
	      result-test-nixos result-k8s-manifests result-test-k8s
