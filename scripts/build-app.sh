#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Tandem"
APP_DIR="${ROOT_DIR}/build/${APP_NAME}.app"
CONTENTS_DIR="${APP_DIR}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
ENTITLEMENTS_PATH="${ROOT_DIR}/Resources/Tandem.entitlements"

RAW_VERSION="${1:-${TANDEM_VERSION:-1.0.0}}"
BUNDLE_SHORT_VERSION="${RAW_VERSION#v}"
BUNDLE_VERSION="${2:-${TANDEM_BUILD_NUMBER:-1}}"

echo "Building ${APP_NAME} ${BUNDLE_SHORT_VERSION} (${BUNDLE_VERSION}) for Apple Silicon..."
cd "${ROOT_DIR}"
BUILD_SCRATCH="${TANDEM_BUILD_PATH:-${ROOT_DIR}/.build}"
SWIFT_EXTRA_ARGS=()
if [[ "${TANDEM_DISABLE_SPM_SANDBOX:-0}" == "1" ]]; then
  SPM_CACHE="${BUILD_SCRATCH}/spm-cache"
  mkdir -p "${SPM_CACHE}"
  chmod 700 "${SPM_CACHE}"
  SWIFT_EXTRA_ARGS+=(--disable-sandbox --cache-path "${SPM_CACHE}")
fi

swift build -c release --arch arm64 --scratch-path "${BUILD_SCRATCH}" "${SWIFT_EXTRA_ARGS[@]}"

BIN_PATH="${BUILD_SCRATCH}/arm64-apple-macosx/release/${APP_NAME}"
if [[ ! -f "${BIN_PATH}" ]]; then
  BIN_PATH="${BUILD_SCRATCH}/release/${APP_NAME}"
fi
if [[ ! -f "${BIN_PATH}" ]]; then
  echo "Release binary not found under ${BUILD_SCRATCH}" >&2
  exit 1
fi

rm -rf "${APP_DIR}"
mkdir -p "${MACOS_DIR}" "${CONTENTS_DIR}/Resources"
cp "${BIN_PATH}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"

if [[ -f "${ROOT_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${ROOT_DIR}/Resources/AppIcon.icns" "${CONTENTS_DIR}/Resources/AppIcon.icns"
fi

if [[ -f "${ROOT_DIR}/Resources/Earlybird/earlybird.safetensors" ]]; then
  mkdir -p "${CONTENTS_DIR}/Resources/Earlybird"
  cp "${ROOT_DIR}/Resources/Earlybird/earlybird.safetensors" "${CONTENTS_DIR}/Resources/Earlybird/"
  cp "${ROOT_DIR}/Resources/Earlybird/config.json" "${CONTENTS_DIR}/Resources/Earlybird/"
  cp "${ROOT_DIR}/Resources/Earlybird/tokenizer.json" "${CONTENTS_DIR}/Resources/Earlybird/"
fi

cat > "${CONTENTS_DIR}/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>Tandem</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.ctab.tandem</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Tandem</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${BUNDLE_SHORT_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${BUNDLE_VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Tandem listens for the wake word and voice commands.</string>
  <key>NSSpeechRecognitionUsageDescription</key>
  <string>Tandem uses on-device speech recognition when a local model needs it.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Tandem uses AppleScript to control macOS apps and reuse browser tabs without extra clicking.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Tandem captures the screen you are using so it can see and drive the real interface.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Tandem listens to speaker output only to cancel echo from videos and music so the wake word stays accurate.</string>
</dict>
</plist>
EOF

SIGN_IDENTITY="${TANDEM_SIGN_IDENTITY:-}"
if [[ -z "${SIGN_IDENTITY}" ]]; then
  DEV_ID="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Developer ID Application:" | sed -E 's/.*"([^"]+)".*/\1/' || true)"
  if [[ -n "${DEV_ID}" ]]; then
    SIGN_IDENTITY="${DEV_ID}"
  else
    # Apple Development keeps a stable designated requirement (certificate-based),
    # so macOS privacy permissions survive rebuilds. Ad-hoc signatures are tied to
    # the binary's CDHash and silently lose Accessibility / Screen Recording grants.
    APPLE_DEV="$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 "Apple Development:" | sed -E 's/.*"([^"]+)".*/\1/' || true)"
    if [[ -n "${APPLE_DEV}" ]]; then
      SIGN_IDENTITY="${APPLE_DEV}"
    else
      SIGN_IDENTITY="-"
    fi
  fi
fi

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
  echo "Signing with identity: - (ad-hoc)"
  SIGN_ARGS=(--force --sign "-")
else
  echo "Signing with identity: ${SIGN_IDENTITY}"
  SIGN_ARGS=(--force --options runtime --sign "${SIGN_IDENTITY}")
  if [[ "${SIGN_IDENTITY}" == "Developer ID Application:"* ]]; then
    SIGN_ARGS+=(--timestamp)
  fi
fi
if [[ -f "${ENTITLEMENTS_PATH}" ]]; then
  SIGN_ARGS+=(--entitlements "${ENTITLEMENTS_PATH}")
fi

codesign "${SIGN_ARGS[@]}" "${APP_DIR}"
codesign --verify --strict --deep "${APP_DIR}"

echo "Built and verified: ${APP_DIR}"
echo "Install with: cp -R \"${APP_DIR}\" /Applications/"
ls -lh "${MACOS_DIR}/${APP_NAME}"
