#!/usr/bin/env bash
# The gate, run here before a push. nixbot runs the same as the flake's
# checks on every push and pull request.

set -euo pipefail

repo_root=$(git rev-parse --show-toplevel)
cd "$repo_root"

nix flake check --print-build-logs
git diff --check
