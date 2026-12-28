#!/usr/bin/env bash
# Build nubilo with wired relay support (-tags wired).
#
#   scripts/build-wired.sh [out] [goos/goarch]
#
# wired's Go binding links a Rust static library that is not part of its Go
# module. This downloads it from the wired release go.mod names (see
# scripts/wired-release.sh), so it needs no Rust and no wired checkout. Default
# builds (go build ./...) don't need it at all. Nodes on different wired
# protocol versions cannot reach each other, so every nubilo binary must link
# the same wired.
#
# WIRED_SRC=<checkout> builds that wired checkout instead, as it is, with
# cargo: to try a change to wired, or for a platform without a release build
# (darwin/amd64).
#
# Cross builds need a C toolchain for the target.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/bin/nubilo}"
[[ "$OUT" == /* ]] || OUT="$PWD/$OUT"
TARGET="${2:-$(go env GOOS)/$(go env GOARCH)}"
GOOS_T="${TARGET%/*}"
GOARCH_T="${TARGET#*/}"

if [[ -n "${WIRED_SRC:-}" ]]; then
  SRC="$(cd "$WIRED_SRC" && pwd)"
  case "$TARGET" in
    linux/amd64) RT=x86_64-unknown-linux-gnu ;;
    linux/arm64) RT=aarch64-unknown-linux-gnu ;;
    darwin/arm64) RT=aarch64-apple-darwin ;;
    darwin/amd64) RT=x86_64-apple-darwin ;;
    *) echo "unsupported target $TARGET" >&2; exit 2 ;;
  esac
  export CARGO_TARGET_DIR="$ROOT/.wired/target"
  cargo build -q --manifest-path "$SRC/Cargo.toml" -p wired-ffi --release --target "$RT"
  LIB="$CARGO_TARGET_DIR/$RT/release"
  COMMIT="$(git -C "$SRC" rev-parse HEAD)"
  VERSION="$SRC"
  PROTOCOL="$(sed -n 's/^pub const PROTOCOL_VERSION: u8 = \([0-9]*\);/\1/p' "$SRC/crates/wired-core/src/proto.rs")"
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  export GOWORK="$TMP/go.work"
  printf 'go 1.26.0\n\nuse (\n\t%s\n\t%s\n)\n' "$ROOT" "$SRC/bindings/go" >"$GOWORK"
else
  LIB="$("$ROOT/scripts/wired-release.sh" lib "$GOOS_T" "$GOARCH_T")"
  INFO="$("$ROOT/scripts/wired-release.sh" info)"
  read -r VERSION COMMIT PROTOCOL <<<"$INFO"
  export GOWORK=off
fi

mkdir -p "$(dirname "$OUT")"
# The wire protocol: nodes on different ones cannot reach each other, and the
# updater won't install a release that changes it behind the relay's back.
LDFLAGS="-X nubilo/internal/wiredx.Commit=$COMMIT -X nubilo/internal/wiredx.Protocol=$PROTOCOL"
# NUBILO_VERSION (release builds) sets the version the updater compares.
if [[ -n "${NUBILO_VERSION:-}" ]]; then
  LDFLAGS="$LDFLAGS -X nubilo/internal/version.String=$NUBILO_VERSION"
fi
# Extra flags for test builds (e.g. the updater's test key and release URL).
LDFLAGS="$LDFLAGS ${NUBILO_LDFLAGS:-}"
(cd "$ROOT" && CGO_LDFLAGS="-L$LIB ${CGO_LDFLAGS:-}" CGO_ENABLED=1 GOOS="$GOOS_T" GOARCH="$GOARCH_T" \
  go build -tags wired -trimpath -ldflags "$LDFLAGS" -o "$OUT.new" ./cmd/nubilo) && mv "$OUT.new" "$OUT"
echo "built $OUT ($TARGET, wired $VERSION ${COMMIT:0:12}, protocol $PROTOCOL)"
"$OUT" version 2>/dev/null || true
