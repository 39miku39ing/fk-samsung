#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
MOD_DIR="$ROOT_DIR/module"
LKM_DIR="$ROOT_DIR/lkm_autopatch"
OUT_PATH=""
SKIP_TESTS=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --out)
      OUT_PATH="$2"
      shift 2
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    *)
      echo "Unknown option: $1" >&2
      echo "Usage: $0 [--out <zip-path>] [--skip-tests]" >&2
      exit 1
      ;;
  esac
done

VERSION="$(awk -F= '$1=="version"{print $2; exit}' "$MOD_DIR/module.prop" | tr -d '\r\n')"
if [ -z "$VERSION" ]; then
  echo "Failed to read version from $MOD_DIR/module.prop" >&2
  exit 1
fi

if [ -z "$OUT_PATH" ]; then
  OUT_PATH="$ROOT_DIR/dist/fk-samsung-${VERSION}.zip"
fi

echo "==> Checking shell scripts..."
for f in "$MOD_DIR"/*.sh; do
  sh -n "$f"
done

if command -v node >/dev/null 2>&1; then
  echo "==> Checking WebUI JavaScript..."
  node --check "$MOD_DIR/webroot/app.js"
fi

if [ "$SKIP_TESTS" -eq 0 ]; then
  echo "==> Running lkm_autopatch Go vet & unit tests..."
  (cd "$LKM_DIR" && go vet ./... && go test -v ./...)
fi

STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fk-samsung-build.XXXXXX")"
trap 'rm -rf "$STAGE_DIR"' EXIT

echo "==> Staging module files..."
cp -R "$MOD_DIR"/. "$STAGE_DIR/"
find "$STAGE_DIR" -name '.DS_Store' -o -name '._*' -delete
mkdir -p "$STAGE_DIR/tools" "$STAGE_DIR/presets" "$STAGE_DIR/vendor/etc"

echo "==> Cross-compiling lkm_autopatch (linux/arm64)..."
(
  cd "$LKM_DIR"
  CGO_ENABLED=0 GOOS=linux GOARCH=arm64 \
    go build -trimpath -ldflags="-s -w" -o "$STAGE_DIR/tools/lkm_autopatch" .
)

chmod 0755 "$STAGE_DIR"/*.sh "$STAGE_DIR/tools/lkm_autopatch" "$STAGE_DIR/META-INF/com/google/android/update-binary"

mkdir -p "$(dirname "$OUT_PATH")"
rm -f "$OUT_PATH"

echo "==> Packaging $OUT_PATH..."
(
  cd "$STAGE_DIR"
  COPYFILE_DISABLE=1 zip -9 -r -X "$OUT_PATH" . -x '*.DS_Store' '*/.DS_Store'
)

if command -v shasum >/dev/null 2>&1; then
  SHA256="$(shasum -a 256 "$OUT_PATH" | awk '{print $1}')"
else
  SHA256="$(sha256sum "$OUT_PATH" | awk '{print $1}')"
fi

echo "==> Verifying zip archive..."
unzip -tq "$OUT_PATH"
echo "Built:   $OUT_PATH"
echo "Version: $VERSION"
echo "SHA-256: $SHA256"
