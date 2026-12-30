#!/usr/bin/env bash
# The wired release go.mod names (github.com/lum1n/wired/bindings/go vX.Y.Z).
#
#   scripts/wired-release.sh info              prints "<version> <commit> <protocol>"
#   scripts/wired-release.sh lib <os> <arch>   downloads its static library, prints the directory
#
# Libraries are checked against the hashes in scripts/wired.sha256. For a new
# wired, change the version in go.mod and copy the wired-go lines of that
# release's SHA256SUMS there.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
REPO=https://github.com/lum1n/wired
VERSION="$(awk '$1 == "github.com/lum1n/wired/bindings/go" { print $2 }' "$ROOT/go.mod")"
if [[ ! "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-z]+[0-9a-z.]*)?$ ]]; then
  echo "go.mod must name a wired release, not ${VERSION:-nothing}" >&2
  exit 2
fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

case "${1:-}" in
  info)
    git -C "$TMP" init -q
    git -C "$TMP" fetch -q --depth 1 "$REPO" "refs/tags/$VERSION"
    COMMIT="$(git -C "$TMP" rev-parse 'FETCH_HEAD^{commit}')"
    PROTOCOL="$(git -C "$TMP" show FETCH_HEAD:crates/wired-core/src/proto.rs |
      sed -n 's/^pub const PROTOCOL_VERSION: u8 = \([0-9]*\);/\1/p')"
    [[ -n "$PROTOCOL" ]] || { echo "no protocol version found in wired $VERSION" >&2; exit 1; }
    echo "$VERSION $COMMIT $PROTOCOL"
    ;;
  lib)
    case "$2/$3" in
      linux/amd64) PLATFORM=linux-x64 ;;
      linux/arm64) PLATFORM=linux-arm64 ;;
      darwin/arm64) PLATFORM=darwin-arm64 ;;
      *) echo "wired has no release build for $2/$3; set WIRED_SRC to build it from a checkout" >&2; exit 2 ;;
    esac
    ASSET="wired-go-${VERSION#v}-$PLATFORM.tar.gz"
    WANT="$(awk -v a="$ASSET" '$2 == a { print $1 }' "$ROOT/scripts/wired.sha256")"
    [[ -n "$WANT" ]] || { echo "$ASSET is not in scripts/wired.sha256" >&2; exit 1; }
    DIR="$ROOT/.wired/$WANT"
    if [[ ! -f "$DIR/libwired_ffi.a" ]]; then
      curl -fsSL -o "$TMP/$ASSET" "$REPO/releases/download/$VERSION/$ASSET"
      if command -v sha256sum >/dev/null; then GOT="$(sha256sum "$TMP/$ASSET")"; else GOT="$(shasum -a 256 "$TMP/$ASSET")"; fi
      [[ "${GOT%% *}" == "$WANT" ]] || { echo "$ASSET does not match scripts/wired.sha256" >&2; exit 1; }
      mkdir "$TMP/lib"
      tar -xzf "$TMP/$ASSET" -C "$TMP/lib"
      mkdir -p "$ROOT/.wired"
      rm -rf "$DIR"
      mv "$TMP/lib" "$DIR"
    fi
    echo "$DIR"
    ;;
  *) echo "usage: $0 info | lib <os> <arch>" >&2; exit 2 ;;
esac
