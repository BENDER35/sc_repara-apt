#!/usr/bin/env bash
# Build a reproducible release ZIP for repara apt's 4000.
set -euo pipefail

VERSION="${1:-1.0.0}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
NAME="repara-apts-4000-v${VERSION}"
OUT="$ROOT/dist"
STAGE="$OUT/$NAME"

command -v zip >/dev/null 2>&1 || {
  echo "zip is required to build the release artifact" >&2
  exit 1
}

rm -rf "$STAGE"
mkdir -p "$STAGE/docs"
install -m 755 "$ROOT/repara-apt.sh" "$STAGE/repara-apt.sh"
for f in README.md README.es.md README.en.md LICENSE CHANGELOG.md RELEASE_NOTES.md; do
  install -m 644 "$ROOT/$f" "$STAGE/$f"
done
for f in "$ROOT"/docs/*.md; do
  install -m 644 "$f" "$STAGE/docs/$(basename "$f")"
done

rm -f "$OUT/$NAME.zip" "$OUT/SHA256SUMS"
(
  cd "$OUT"
  zip -qr "$NAME.zip" "$NAME"
  sha256sum "$NAME.zip" >SHA256SUMS
)

echo "Built: $OUT/$NAME.zip"
echo "Checksum: $OUT/SHA256SUMS"
