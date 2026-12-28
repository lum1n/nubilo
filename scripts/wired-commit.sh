#!/usr/bin/env bash
# Prints the commit of the wired version go.mod names, from the checkout in
# WIRED_DIR. A release (v0.3.0) is wired's tag of that name; a pseudo-version
# (v0.0.0-20261102123643-ca45dfbf1544) ends in the commit. WIRED_REF, a tag
# or commit, overrides go.mod.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WIRED_DIR="${WIRED_DIR:-$ROOT/../wired}"
REF="${WIRED_REF:-$(awk '$1 == "github.com/lum1n/wired/bindings/go" { print $2 }' "$ROOT/go.mod")}"
if [[ -z "${WIRED_REF:-}" && "$REF" =~ -([0-9a-f]{12})$ ]]; then
  REF="${BASH_REMATCH[1]}"
fi
if ! git -C "$WIRED_DIR" rev-parse -q --verify "$REF^{commit}" >/dev/null; then
  git -C "$WIRED_DIR" fetch -q --tags origin
fi
git -C "$WIRED_DIR" rev-parse --verify "$REF^{commit}"
