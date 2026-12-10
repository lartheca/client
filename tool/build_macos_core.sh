#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="$HOME/.cargo/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
CORE="$ROOT/native/iroh-core"
: "${TARGET_BUILD_DIR:?Xcode target build directory required}"
: "${FRAMEWORKS_FOLDER_PATH:?Xcode frameworks folder required}"
DEST="$TARGET_BUILD_DIR/$FRAMEWORKS_FOLDER_PATH"
mkdir -p "$DEST"

case "${ARCHS:-$(uname -m)}" in
  arm64) TARGET=aarch64-apple-darwin ;;
  x86_64) TARGET=x86_64-apple-darwin ;;
  *) echo "Unsupported macOS architecture configuration" >&2; exit 1 ;;
esac
# Do not inherit the Xcode SDK for another target.
export CARGO_TARGET_DIR="$CORE/target"
cd "$CORE"
if [[ "${CONFIGURATION:-Debug}" == Debug ]]; then
  MODE=debug
  rustup run 1.99.1 cargo build --locked --target "$TARGET"
else
  MODE=release
  rustup run 1.99.1 cargo build --locked --target "$TARGET" --release
fi
LIB=liblartheca_client_core.dylib
cp "$CARGO_TARGET_DIR/$TARGET/$MODE/$LIB" "$DEST/$LIB"
# Nested code must be signed before Xcode signs the application.
IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [[ -z "$IDENTITY" ]]; then IDENTITY=-; fi
codesign --force --sign "$IDENTITY" "$DEST/$LIB"
