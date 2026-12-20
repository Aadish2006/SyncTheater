#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANDROID_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
KEYSTORE_DIR="${ANDROID_DIR}/keystore"
KEYSTORE_FILE="${KEYSTORE_DIR}/synctheater-release.jks"
PROPS_FILE="${ANDROID_DIR}/keystore.properties"
DIST_DIR="${ANDROID_DIR}/dist"

if [[ -z "${JAVA_HOME:-}" ]]; then
  if [[ -d "/Users/aadish/Library/Java/JavaVirtualMachines/jbr-21.0.13.1/Contents/Home" ]]; then
    export JAVA_HOME="/Users/aadish/Library/Java/JavaVirtualMachines/jbr-21.0.13.1/Contents/Home"
  fi
fi

KEYTOOL_BIN="keytool"
if [[ -n "${JAVA_HOME:-}" && -x "${JAVA_HOME}/bin/keytool" ]]; then
  KEYTOOL_BIN="${JAVA_HOME}/bin/keytool"
fi

if [[ ! -f "${KEYSTORE_FILE}" ]]; then
  mkdir -p "${KEYSTORE_DIR}"
  PASS="synctheater-mvp-local"
  "${KEYTOOL_BIN}" -genkeypair -v \
    -keystore "${KEYSTORE_FILE}" \
    -storepass "${PASS}" \
    -keypass "${PASS}" \
    -alias synctheater \
    -keyalg RSA \
    -keysize 2048 \
    -validity 3650 \
    -dname "CN=SyncTheater MVP, OU=Local Audio, O=SyncTheater, L=Local, ST=Local, C=US"

  cat > "${PROPS_FILE}" <<EOF
storeFile=keystore/synctheater-release.jks
storePassword=${PASS}
keyAlias=synctheater
keyPassword=${PASS}
EOF
fi

cd "${ANDROID_DIR}"
./gradlew :app:assembleRelease

RELEASE_APK="${ANDROID_DIR}/app/build/outputs/apk/release/app-release.apk"
if [[ ! -f "${RELEASE_APK}" ]]; then
  echo "Error: expected release APK not found at ${RELEASE_APK}" >&2
  exit 1
fi

mkdir -p "${DIST_DIR}"
OUT_APK="${DIST_DIR}/SyncTheater-1.0.0-mvp.apk"
cp "${RELEASE_APK}" "${OUT_APK}"
ls -lh "${OUT_APK}"
echo "Shareable APK ready: ${OUT_APK}"
