#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PKG_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_NAME="SyncTheaterHost"
APP_BUNDLE="${PKG_DIR}/dist/${APP_NAME}.app"

echo "Building ${APP_NAME} (release)..."
swift build --package-path "${PKG_DIR}" -c release --product "${APP_NAME}"

BIN_PATH="$(swift build --package-path "${PKG_DIR}" -c release --show-bin-path)/${APP_NAME}"
if [[ ! -x "${BIN_PATH}" ]]; then
  echo "Error: compiled binary not found at ${BIN_PATH}" >&2
  exit 1
fi

rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"
cp "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
cp "${PKG_DIR}/Sources/SyncTheaterHost/Info.plist" "${APP_BUNDLE}/Contents/Info.plist"
printf "APPL????" > "${APP_BUNDLE}/Contents/PkgInfo"

codesign --force --deep --sign - "${APP_BUNDLE}"

echo "Built bundle: ${APP_BUNDLE}"
echo "Launch with : open \"${APP_BUNDLE}\""
