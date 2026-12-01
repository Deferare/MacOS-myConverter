#!/bin/sh

set -eu

resolve_first_existing_file() {
  for candidate in "$@"; do
    if [ -n "${candidate}" ] && [ -f "${candidate}" ]; then
      echo "${candidate}"
      return 0
    fi
  done
  return 1
}

SRCROOT_DIR="${SRCROOT:-${PROJECT_DIR:-}}"
if [ -z "${SRCROOT_DIR}" ]; then
  echo "error: SRCROOT/PROJECT_DIR are not set."
  exit 1
fi

FFMPEG_SOURCE=""
if [ -n "${FFMPEG_SOURCE_OVERRIDE:-}" ]; then
  FFMPEG_SOURCE="$(resolve_first_existing_file "${FFMPEG_SOURCE_OVERRIDE}" || true)"
fi

if [ -z "${FFMPEG_SOURCE}" ]; then
  FFMPEG_SOURCE="$(resolve_first_existing_file \
    "${SRCROOT_DIR}/../Tools/ffmpeg/ffmpeg" \
    "${SRCROOT_DIR}/Tools/ffmpeg/ffmpeg" \
    "${SRCROOT_DIR}/../Tools/ffmpeg/ffmpeg-${NATIVE_ARCH_ACTUAL:-}" \
    "${SRCROOT_DIR}/Tools/ffmpeg/ffmpeg-${NATIVE_ARCH_ACTUAL:-}" \
    || true)"
fi

if [ -z "${FFMPEG_SOURCE}" ] && command -v ffmpeg >/dev/null 2>&1; then
  FFMPEG_SOURCE="$(command -v ffmpeg)"
  echo "note: Using system ffmpeg from ${FFMPEG_SOURCE} because bundled binary was not found."
fi

if [ -z "${FFMPEG_SOURCE}" ]; then
  if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
    echo "error: No ffmpeg binary found for Release build. Looked for Tools/ffmpeg/ffmpeg near SRCROOT and PATH/system locations."
    exit 1
  fi
  echo "warning: No ffmpeg binary found. Looked for Tools/ffmpeg/ffmpeg near SRCROOT and PATH/system locations."
  exit 0
fi

if command -v lipo >/dev/null 2>&1; then
  FFMPEG_ARCHS="$(lipo -archs "${FFMPEG_SOURCE}" 2>/dev/null || true)"
  for required_arch in ${ARCHS:-arm64}; do
    case " ${FFMPEG_ARCHS} " in
      *" ${required_arch} "*) ;;
      *)
        echo "error: Bundled ffmpeg binary (${FFMPEG_SOURCE}) has architectures '${FFMPEG_ARCHS}', missing required target architecture '${required_arch}'."
        exit 1
        ;;
    esac
  done
fi

if [ "${ALLOW_GPL_FFMPEG:-0}" != "1" ]; then
  FFMPEG_VERSION_OUTPUT="$("${FFMPEG_SOURCE}" -version 2>/dev/null || true)"
  FFMPEG_LICENSE_OUTPUT="$("${FFMPEG_SOURCE}" -L 2>/dev/null || true)"
  FFMPEG_LICENSE_SINGLE_LINE="$(printf '%s' "${FFMPEG_LICENSE_OUTPUT}" | tr '\r\n' '  ')"

  if [ -n "${FFMPEG_VERSION_OUTPUT}" ] || [ -n "${FFMPEG_LICENSE_OUTPUT}" ]; then
    if printf '%s\n' "${FFMPEG_VERSION_OUTPUT}" | grep -Eq -- "--enable-gpl|--enable-nonfree"; then
      echo "error: Refusing to embed GPL/nonfree-enabled ffmpeg binary (${FFMPEG_SOURCE})."
      echo "error: Use an LGPL-only build (remove --enable-gpl, --enable-nonfree, and GPL-only external libraries)."
      echo "error: Override only if intentional: set ALLOW_GPL_FFMPEG=1"
      exit 1
    fi

    if printf '%s\n' "${FFMPEG_LICENSE_SINGLE_LINE}" | grep -qi "nonfree and unredistributable"; then
      echo "error: Refusing to embed nonfree ffmpeg binary (${FFMPEG_SOURCE})."
      exit 1
    fi

    if printf '%s\n' "${FFMPEG_LICENSE_SINGLE_LINE}" | grep -qi "GNU General Public License" &&
      ! printf '%s\n' "${FFMPEG_LICENSE_SINGLE_LINE}" | grep -qi "GNU Lesser General Public License"; then
      echo "error: Refusing to embed GPL-licensed ffmpeg binary (${FFMPEG_SOURCE})."
      echo "error: Use an LGPL-only build or explicitly set ALLOW_GPL_FFMPEG=1."
      exit 1
    fi
  else
    if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
      echo "error: Could not inspect ffmpeg license output for ${FFMPEG_SOURCE} in Release build."
      exit 1
    fi
    echo "warning: Could not inspect ffmpeg license output for ${FFMPEG_SOURCE}. Skipping GPL guard."
  fi
fi

FFMPEG_BUNDLE_DIR="${TARGET_BUILD_DIR:?TARGET_BUILD_DIR is required}/${UNLOCALIZED_RESOURCES_FOLDER_PATH:?UNLOCALIZED_RESOURCES_FOLDER_PATH is required}"
FFMPEG_DESTINATION="${FFMPEG_BUNDLE_DIR}/ffmpeg"

mkdir -p "${FFMPEG_BUNDLE_DIR}"
cp "${FFMPEG_SOURCE}" "${FFMPEG_DESTINATION}"
chmod +x "${FFMPEG_DESTINATION}"

if [ "${CODE_SIGNING_ALLOWED:-NO}" = "YES" ] && [ -n "${EXPANDED_CODE_SIGN_IDENTITY:-}" ]; then
  ENTITLEMENTS_TMP="$(mktemp "${TARGET_TEMP_DIR:-/tmp}/ffmpeg-entitlements.XXXXXX")"
  trap 'rm -f "${ENTITLEMENTS_TMP:-}"' EXIT INT TERM
  cat >"${ENTITLEMENTS_TMP}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.inherit</key>
  <true/>
</dict>
</plist>
EOF

  /usr/bin/codesign --force --options runtime --timestamp --sign "${EXPANDED_CODE_SIGN_IDENTITY}" --entitlements "${ENTITLEMENTS_TMP}" "${FFMPEG_DESTINATION}"
  rm -f "${ENTITLEMENTS_TMP}"
  trap - EXIT INT TERM
  echo "Signed ffmpeg with Hardened Runtime and app sandbox entitlement."
fi

if [ "${DEBUG_INFORMATION_FORMAT:-}" = "dwarf-with-dsym" ] && command -v dsymutil >/dev/null 2>&1; then
  FFMPEG_DSYM_DIR="${DWARF_DSYM_FOLDER_PATH:-}"
  if [ -n "${FFMPEG_DSYM_DIR}" ]; then
    mkdir -p "${FFMPEG_DSYM_DIR}"
    /usr/bin/dsymutil "${FFMPEG_DESTINATION}" -o "${FFMPEG_DSYM_DIR}/ffmpeg.dSYM" || true
  fi
fi

echo "Embedded ffmpeg: ${FFMPEG_SOURCE} -> ${FFMPEG_DESTINATION}"
