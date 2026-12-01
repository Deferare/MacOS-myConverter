#!/bin/sh

set -eu

VERSION="${1:-9.1}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OUTPUT_BINARY="${SCRIPT_DIR}/ffmpeg"
ARCH="${FFMPEG_ARCH:-arm64}"
MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-14.0}"
export MACOSX_DEPLOYMENT_TARGET
JOBS="${FFMPEG_JOBS:-$(sysctl -n hw.ncpu 2>/dev/null || echo 8)}"

ENABLE_MP3_ENCODER="${ENABLE_MP3_ENCODER:-1}"
ENABLE_BSD_CODECS="${ENABLE_BSD_CODECS:-1}"
ENABLE_ZIMG="${ENABLE_ZIMG:-1}"

LAME_VERSION="${LAME_VERSION:-3.100}"
OGG_VERSION="${OGG_VERSION:-1.3.6}"
VORBIS_VERSION="${VORBIS_VERSION:-1.3.7}"
OPUS_VERSION="${OPUS_VERSION:-1.5.2}"
WEBP_VERSION="${WEBP_VERSION:-1.6.0}"
VPX_VERSION="${VPX_VERSION:-1.15.0}"
DAV1D_VERSION="${DAV1D_VERSION:-1.5.4}"
SVTAV1_VERSION="${SVTAV1_VERSION:-4.1.0}"
ZIMG_VERSION="${ZIMG_VERSION:-3.0.6}"

MESON_VERSION="${MESON_VERSION:-1.6.1}"
NINJA_VERSION="${NINJA_VERSION:-1.12.1}"
CMAKE_VERSION="${CMAKE_VERSION:-3.31.5}"
M4_VERSION="${M4_VERSION:-1.4.19}"
AUTOCONF_VERSION="${AUTOCONF_VERSION:-2.72}"
AUTOMAKE_VERSION="${AUTOMAKE_VERSION:-1.17}"
LIBTOOL_VERSION="${LIBTOOL_VERSION:-2.5.4}"

WORK_DIR="${TMPDIR:-/tmp}/myconverter-ffmpeg-${VERSION}-$$"
DOWNLOAD_DIR="${WORK_DIR}/downloads"
BUILD_ROOT="${WORK_DIR}/src"
TOOLS_DIR="${WORK_DIR}/tools"
TOOLS_BIN="${TOOLS_DIR}/bin"
INSTALL_DIR="${WORK_DIR}/out"

cleanup() {
  rm -rf "${WORK_DIR}"
}
trap cleanup EXIT INT TERM

mkdir -p "${DOWNLOAD_DIR}" "${BUILD_ROOT}" "${TOOLS_BIN}" "${INSTALL_DIR}/lib/pkgconfig" "${INSTALL_DIR}/include"

COMMON_ARCH_FLAGS="-arch ${ARCH} -mmacosx-version-min=${MACOSX_DEPLOYMENT_TARGET}"
export CC="/usr/bin/clang"
export CXX="/usr/bin/clang++"
export CFLAGS="-O3 ${COMMON_ARCH_FLAGS} -I${INSTALL_DIR}/include"
export CXXFLAGS="-O3 ${COMMON_ARCH_FLAGS} -I${INSTALL_DIR}/include"
export LDFLAGS="${COMMON_ARCH_FLAGS} -L${INSTALL_DIR}/lib"
export PKG_CONFIG_PATH="${INSTALL_DIR}/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="${INSTALL_DIR}/lib/pkgconfig"
export PATH="${TOOLS_BIN}:${INSTALL_DIR}/bin:${PATH}"

download_and_extract() {
  name="$1"
  url="$2"
  archive_path="${DOWNLOAD_DIR}/${name}"
  out_dir="${BUILD_ROOT}/${3}"
  mkdir -p "${out_dir}"
  echo "==> Downloading ${name}"
  curl -fLsS "${url}" -o "${archive_path}"
  tar -xf "${archive_path}" --strip-components=1 -C "${out_dir}"
}

install_minimal_pkgconfig_if_needed() {
  if command -v pkg-config >/dev/null 2>&1; then
    PKG_CONFIG_BIN="$(command -v pkg-config)"
    export PKG_CONFIG="${PKG_CONFIG_BIN}"
    return
  fi

  PKG_CONFIG_BIN="${TOOLS_BIN}/pkg-config"
  cat >"${PKG_CONFIG_BIN}" <<'PYEOF'
#!/usr/bin/env python3
import os
import re
import shlex
import sys

def parse_pc(path):
    variables = {}
    fields = {}
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        for raw_line in handle:
            line = raw_line.strip()
            if not line or line.startswith("#"):
                continue
            if "#" in line:
                line = line.split("#", 1)[0].strip()
            var_match = re.match(r"^([A-Za-z0-9_]+)\s*=\s*(.*)$", line)
            if var_match and ":" not in line.split("=", 1)[0]:
                key, val = var_match.group(1), var_match.group(2)
                variables[key] = expand_vars(val, variables)
                continue
            field_match = re.match(r"^([A-Za-z0-9_.+-]+)\s*:\s*(.*)$", line)
            if field_match:
                key, val = field_match.group(1), field_match.group(2)
                fields[key] = expand_vars(val, variables)
    return variables, fields

def expand_vars(text, variables):
    def repl(match):
        var_name = match.group(1)
        if var_name == "pcfiledir":
            return variables.get("pcfiledir", "")
        return variables.get(var_name, "")
    prev = None
    cur = text
    for _ in range(8):
        if cur == prev:
            break
        prev = cur
        cur = re.sub(r"\$\{([A-Za-z0-9_]+)\}", repl, cur)
    return cur.replace("$$", "$")

def search_dirs():
    dirs = []
    for env_key in ("PKG_CONFIG_PATH", "PKG_CONFIG_LIBDIR"):
        val = os.environ.get(env_key, "")
        if val:
            dirs.extend([p for p in val.split(":") if p])
    return dirs

def find_pc(name):
    if name.endswith(".pc") and os.path.isfile(name):
        return name
    for directory in search_dirs():
        candidate = os.path.join(directory, f"{name}.pc")
        if os.path.isfile(candidate):
            return candidate
    return None

def parse_version_tuple(ver):
    nums = [int(x) for x in re.findall(r"\d+", ver)]
    return tuple(nums) if nums else (0,)

def compare_versions(actual, op, required):
    lhs = parse_version_tuple(actual)
    rhs = parse_version_tuple(required)
    max_len = max(len(lhs), len(rhs))
    lhs += (0,) * (max_len - len(lhs))
    rhs += (0,) * (max_len - len(rhs))
    if op == ">=": return lhs >= rhs
    if op == "<=": return lhs <= rhs
    if op == ">": return lhs > rhs
    if op == "<": return lhs < rhs
    if op in ("=", "=="): return lhs == rhs
    if op == "!=": return lhs != rhs
    return True

def split_requires(req_string):
    if not req_string:
        return []
    tokens = [t.strip() for t in req_string.replace(",", " ").split() if t.strip()]
    specs = []
    idx = 0
    ops = {">=", "<=", "==", "!=", "=", ">", "<"}
    while idx < len(tokens):
        pkg = tokens[idx]
        if idx + 2 < len(tokens) and tokens[idx + 1] in ops:
            specs.append((pkg, tokens[idx + 1], tokens[idx + 2]))
            idx += 3
        else:
            specs.append((pkg, None, None))
            idx += 1
    return specs

def load_package_graph(specs, include_private, visited=None, ordered=None):
    if visited is None:
        visited = set()
    if ordered is None:
        ordered = []
    for pkg, op, req_ver in specs:
        pc_path = find_pc(pkg)
        if not pc_path:
            return None
        variables = {"pcfiledir": os.path.dirname(os.path.abspath(pc_path))}
        with open(pc_path, "r", encoding="utf-8", errors="replace") as f:
            content = f.read()
        parsed_vars, fields = parse_pc(pc_path)
        actual_ver = fields.get("Version", "0")
        if op and req_ver and not compare_versions(actual_ver, op, req_ver):
            return None
        if pkg not in visited:
            visited.add(pkg)
            sub_reqs = split_requires(fields.get("Requires", ""))
            if include_private:
                sub_reqs.extend(split_requires(fields.get("Requires.private", "")))
            if sub_reqs:
                if load_package_graph(sub_reqs, include_private, visited, ordered) is None:
                    return None
            ordered.append((pkg, fields))
    return ordered

def dedupe_preserve(items):
    seen = set()
    out = []
    for item in items:
        if item not in seen or item in ("-framework", "-Wl,-framework"):
            seen.add(item)
            out.append(item)
    return out

def main():
    args = sys.argv[1:]
    if not args:
        return 1
    if "--version" in args:
        print("0.29.2")
        return 0
    for arg in args:
        if arg.startswith("--atleast-pkgconfig-version"):
            return 0

    static_mode = "--static" in args
    want_exists = "--exists" in args
    want_modversion = "--modversion" in args
    want_cflags = "--cflags" in args
    want_cflags_I = "--cflags-only-I" in args
    want_cflags_other = "--cflags-only-other" in args
    want_libs = "--libs" in args
    want_libs_L = "--libs-only-L" in args
    want_libs_l = "--libs-only-l" in args
    want_libs_other = "--libs-only-other" in args
    atleast_ver = None
    exact_ver = None
    max_ver = None

    raw_pkgs = []
    idx = 0
    while idx < len(args):
        arg = args[idx]
        if arg.startswith("--atleast-version="):
            atleast_ver = arg.split("=", 1)[1]
        elif arg == "--atleast-version" and idx + 1 < len(args):
            atleast_ver = args[idx + 1]; idx += 1
        elif arg.startswith("--exact-version="):
            exact_ver = arg.split("=", 1)[1]
        elif arg == "--exact-version" and idx + 1 < len(args):
            exact_ver = args[idx + 1]; idx += 1
        elif arg.startswith("--max-version="):
            max_ver = arg.split("=", 1)[1]
        elif arg == "--max-version" and idx + 1 < len(args):
            max_ver = args[idx + 1]; idx += 1
        elif arg in ("--print-errors", "--short-errors", "--silence-errors", "--errors-to-stdout"):
            pass
        elif arg.startswith("-"):
            pass
        else:
            raw_pkgs.append(arg)
        idx += 1

    specs = split_requires(" ".join(raw_pkgs))
    if not specs:
        return 1

    if atleast_ver:
        specs = [(p, op or ">=", v or atleast_ver) for (p, op, v) in specs]
    elif exact_ver:
        specs = [(p, op or "=", v or exact_ver) for (p, op, v) in specs]
    elif max_ver:
        specs = [(p, op or "<=", v or max_ver) for (p, op, v) in specs]

    include_private = static_mode or want_cflags or want_cflags_I or want_cflags_other
    graph = load_package_graph(specs, include_private=include_private)
    if graph is None:
        return 1

    if want_modversion:
        by_name = dict(graph)
        for pkg, _, _ in specs:
            if pkg in by_name:
                print(by_name[pkg].get("Version", "0"))
        return 0

    if want_exists and not (want_cflags or want_cflags_I or want_cflags_other or want_libs or want_libs_L or want_libs_l or want_libs_other):
        return 0

    out_tokens = []
    # Topological order: main packages first for libs, dependencies after
    lib_order = list(reversed(graph))
    if want_cflags or want_cflags_I or want_cflags_other:
        cflag_tokens = []
        for _, fields in lib_order:
            cflag_tokens.extend(shlex.split(fields.get("Cflags", "")))
        for tok in dedupe_preserve(cflag_tokens):
            if want_cflags:
                out_tokens.append(tok)
            elif want_cflags_I and tok.startswith("-I"):
                out_tokens.append(tok)
            elif want_cflags_other and not tok.startswith("-I"):
                out_tokens.append(tok)

    if want_libs or want_libs_L or want_libs_l or want_libs_other:
        lib_tokens = []
        for _, fields in lib_order:
            lib_tokens.extend(shlex.split(fields.get("Libs", "")))
            if static_mode:
                lib_tokens.extend(shlex.split(fields.get("Libs.private", "")))
        for tok in dedupe_preserve(lib_tokens):
            if want_libs:
                out_tokens.append(tok)
            elif want_libs_L and tok.startswith("-L"):
                out_tokens.append(tok)
            elif want_libs_l and tok.startswith("-l"):
                out_tokens.append(tok)
            elif want_libs_other and not (tok.startswith("-L") or tok.startswith("-l")):
                out_tokens.append(tok)

    if out_tokens:
        print(" ".join(out_tokens))
    return 0

if __name__ == "__main__":
    sys.exit(main())
PYEOF
  chmod +x "${PKG_CONFIG_BIN}"
  export PKG_CONFIG="${PKG_CONFIG_BIN}"
}

ensure_build_tools_for_av1() {
  if ! command -v ninja >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary ninja ${NINJA_VERSION}"
    curl -fLsS "https://github.com/ninja-build/ninja/releases/download/v${NINJA_VERSION}/ninja-mac.zip" -o "${DOWNLOAD_DIR}/ninja.zip"
    unzip -q "${DOWNLOAD_DIR}/ninja.zip" -d "${TOOLS_BIN}"
    chmod +x "${TOOLS_BIN}/ninja"
  fi

  if ! command -v meson >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary meson ${MESON_VERSION}"
    mkdir -p "${TOOLS_DIR}/meson"
    curl -fLsS "https://github.com/mesonbuild/meson/releases/download/${MESON_VERSION}/meson-${MESON_VERSION}.tar.gz" -o "${DOWNLOAD_DIR}/meson.tar.gz"
    tar -xf "${DOWNLOAD_DIR}/meson.tar.gz" --strip-components=1 -C "${TOOLS_DIR}/meson"
    cat >"${TOOLS_BIN}/meson" <<EOF
#!/bin/sh
exec /usr/bin/python3 "${TOOLS_DIR}/meson/meson.py" "\$@"
EOF
    chmod +x "${TOOLS_BIN}/meson"
  fi

  if ! command -v cmake >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary cmake ${CMAKE_VERSION}"
    mkdir -p "${TOOLS_DIR}/cmake"
    curl -fLsS "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-macos-universal.tar.gz" -o "${DOWNLOAD_DIR}/cmake.tar.gz"
    tar -xf "${DOWNLOAD_DIR}/cmake.tar.gz" --strip-components=1 -C "${TOOLS_DIR}/cmake"
    ln -sf "${TOOLS_DIR}/cmake/CMake.app/Contents/bin/cmake" "${TOOLS_BIN}/cmake"
  fi
}

ensure_autotools_for_zimg() {
  if ! command -v autoconf >/dev/null 2>&1 || ! command -v autoreconf >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary GNU m4 ${M4_VERSION}"
    download_and_extract \
      "m4-${M4_VERSION}.tar.xz" \
      "https://ftpmirror.gnu.org/m4/m4-${M4_VERSION}.tar.xz" \
      "m4"
    (cd "${BUILD_ROOT}/m4" && ./configure --prefix="${TOOLS_DIR}" && make -j"${JOBS}" && make install)
    export M4="${TOOLS_BIN}/m4"

    echo "==> Bootstrapping temporary autoconf ${AUTOCONF_VERSION}"
    download_and_extract \
      "autoconf-${AUTOCONF_VERSION}.tar.xz" \
      "https://ftpmirror.gnu.org/autoconf/autoconf-${AUTOCONF_VERSION}.tar.xz" \
      "autoconf"
    (cd "${BUILD_ROOT}/autoconf" && ./configure --prefix="${TOOLS_DIR}" && make -j"${JOBS}" && make install)
  fi

  if ! command -v automake >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary automake ${AUTOMAKE_VERSION}"
    download_and_extract \
      "automake-${AUTOMAKE_VERSION}.tar.xz" \
      "https://ftpmirror.gnu.org/automake/automake-${AUTOMAKE_VERSION}.tar.xz" \
      "automake"
    (cd "${BUILD_ROOT}/automake" && ./configure --prefix="${TOOLS_DIR}" && make -j"${JOBS}" && make install)
  fi

  if ! command -v libtoolize >/dev/null 2>&1 && ! command -v glibtoolize >/dev/null 2>&1; then
    echo "==> Bootstrapping temporary libtool ${LIBTOOL_VERSION}"
    download_and_extract \
      "libtool-${LIBTOOL_VERSION}.tar.xz" \
      "https://ftpmirror.gnu.org/libtool/libtool-${LIBTOOL_VERSION}.tar.xz" \
      "libtool"
    (cd "${BUILD_ROOT}/libtool" && ./configure --prefix="${TOOLS_DIR}" && make -j"${JOBS}" && make install)
  fi
}

install_minimal_pkgconfig_if_needed

EXTRA_FFMPEG_FLAGS=""

if [ "${ENABLE_MP3_ENCODER}" = "1" ]; then
  download_and_extract \
    "lame-${LAME_VERSION}.tar.gz" \
    "https://downloads.sourceforge.net/project/lame/lame/${LAME_VERSION}/lame-${LAME_VERSION}.tar.gz" \
    "lame"
  echo "==> Building static libmp3lame (LGPL)"
  cd "${BUILD_ROOT}/lame"
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static \
    --disable-decoder \
    --disable-frontend
  make -j"${JOBS}"
  make install
  EXTRA_FFMPEG_FLAGS="${EXTRA_FFMPEG_FLAGS} --enable-libmp3lame"
fi

if [ "${ENABLE_BSD_CODECS}" = "1" ]; then
  ensure_build_tools_for_av1

  download_and_extract \
    "libogg-${OGG_VERSION}.tar.xz" \
    "https://github.com/xiph/ogg/releases/download/v${OGG_VERSION}/libogg-${OGG_VERSION}.tar.xz" \
    "libogg"
  echo "==> Building static libogg (BSD)"
  cd "${BUILD_ROOT}/libogg"
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static
  make -j"${JOBS}"
  make install

  download_and_extract \
    "libvorbis-${VORBIS_VERSION}.tar.xz" \
    "https://github.com/xiph/vorbis/releases/download/v${VORBIS_VERSION}/libvorbis-${VORBIS_VERSION}.tar.xz" \
    "libvorbis"
  echo "==> Building static libvorbis (BSD)"
  cd "${BUILD_ROOT}/libvorbis"
  sed -i '' 's/-force_cpusubtype_ALL//g; s/-O4/-O3/g' configure
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --with-ogg="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static \
    --disable-docs \
    --disable-examples \
    --disable-oggtest
  make -j"${JOBS}"
  make install

  download_and_extract \
    "opus-${OPUS_VERSION}.tar.gz" \
    "https://github.com/xiph/opus/releases/download/v${OPUS_VERSION}/opus-${OPUS_VERSION}.tar.gz" \
    "opus"
  echo "==> Building static libopus (BSD)"
  cd "${BUILD_ROOT}/opus"
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static \
    --disable-doc \
    --disable-extra-programs
  make -j"${JOBS}"
  make install

  download_and_extract \
    "libwebp-${WEBP_VERSION}.tar.gz" \
    "https://storage.googleapis.com/downloads.webmproject.org/releases/webp/libwebp-${WEBP_VERSION}.tar.gz" \
    "libwebp"
  echo "==> Building static libwebp (BSD)"
  cd "${BUILD_ROOT}/libwebp"
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static \
    --enable-libwebpmux \
    --enable-libwebpdemux \
    --disable-wic \
    --disable-gif \
    --disable-tiff \
    --disable-jpeg \
    --disable-png \
    --disable-sdl \
    --disable-gl
  make -j"${JOBS}"
  make install

  download_and_extract \
    "libvpx-${VPX_VERSION}.tar.gz" \
    "https://github.com/webmproject/libvpx/archive/refs/tags/v${VPX_VERSION}.tar.gz" \
    "libvpx"
  echo "==> Building static libvpx (BSD)"
  cd "${BUILD_ROOT}/libvpx"
  if [ "${ARCH}" = "arm64" ]; then
    VPX_TARGET="arm64-darwin20-gcc"
  else
    VPX_TARGET="x86_64-darwin20-gcc"
  fi
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --target="${VPX_TARGET}" \
    --disable-shared \
    --enable-static \
    --enable-pic \
    --enable-vp8 \
    --enable-vp9 \
    --enable-vp9-highbitdepth \
    --disable-examples \
    --disable-tools \
    --disable-docs \
    --disable-unit-tests \
    --disable-install-bins
  make -j"${JOBS}"
  make install

  download_and_extract \
    "dav1d-${DAV1D_VERSION}.tar.bz2" \
    "https://code.videolan.org/videolan/dav1d/-/archive/${DAV1D_VERSION}/dav1d-${DAV1D_VERSION}.tar.bz2" \
    "dav1d"
  echo "==> Building static libdav1d (BSD)"
  cd "${BUILD_ROOT}/dav1d"
  meson setup build \
    --prefix="${INSTALL_DIR}" \
    --libdir=lib \
    --default-library=static \
    --buildtype=release \
    -Denable_tools=false \
    -Denable_tests=false \
    -Denable_docs=false
  ninja -C build -j"${JOBS}"
  ninja -C build install

  download_and_extract \
    "SVT-AV1-v${SVTAV1_VERSION}.tar.bz2" \
    "https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v${SVTAV1_VERSION}/SVT-AV1-v${SVTAV1_VERSION}.tar.bz2" \
    "svtav1"
  echo "==> Building static libsvtav1 (BSD)"
  cd "${BUILD_ROOT}/svtav1"
  cmake -S . -B build -G Ninja \
    -DCMAKE_INSTALL_PREFIX="${INSTALL_DIR}" \
    -DCMAKE_INSTALL_LIBDIR=lib \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DBUILD_APPS=OFF \
    -DBUILD_TESTING=OFF \
    -DCMAKE_OSX_ARCHITECTURES="${ARCH}" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET}"
  ninja -C build -j"${JOBS}"
  ninja -C build install

  # Remove any accidental dynamic libraries from INSTALL_DIR/lib so the linker strictly binds static archives.
  rm -f "${INSTALL_DIR}"/lib/*.dylib

  EXTRA_FFMPEG_FLAGS="${EXTRA_FFMPEG_FLAGS} --enable-libopus --enable-libvorbis --enable-libwebp --enable-libvpx --enable-libdav1d --enable-libsvtav1"
fi

if [ "${ENABLE_ZIMG}" = "1" ]; then
  ensure_autotools_for_zimg
  echo "==> Cloning zimg release-${ZIMG_VERSION} (with submodules)"
  git clone --depth 1 --branch "release-${ZIMG_VERSION}" --recurse-submodules \
    "https://github.com/sekrit-twc/zimg.git" "${BUILD_ROOT}/zimg"
  echo "==> Building static libzimg (WTFPL, LGPL-compatible)"
  cd "${BUILD_ROOT}/zimg"
  if [ ! -x ./configure ]; then
    ./autogen.sh
  fi
  ./configure \
    --prefix="${INSTALL_DIR}" \
    --disable-shared \
    --enable-static
  make -j"${JOBS}"
  make install
  rm -f "${INSTALL_DIR}"/lib/*.dylib
  EXTRA_FFMPEG_FLAGS="${EXTRA_FFMPEG_FLAGS} --enable-libzimg"
  EXTRA_FFMPEG_LIBS="${EXTRA_FFMPEG_LIBS:-} -lc++"
fi

download_and_extract \
  "ffmpeg-${VERSION}.tar.xz" \
  "https://ffmpeg.org/releases/ffmpeg-${VERSION}.tar.xz" \
  "ffmpeg"

cd "${BUILD_ROOT}/ffmpeg"

echo "==> Configuring LGPL+BSD static FFmpeg ${VERSION}"
# shellcheck disable=SC2086
./configure \
  --prefix="${INSTALL_DIR}" \
  --arch="${ARCH}" \
  --cc="/usr/bin/clang" \
  --pkg-config="${PKG_CONFIG_BIN}" \
  --pkg-config-flags="--static" \
  --enable-videotoolbox \
  --enable-audiotoolbox \
  --enable-zlib \
  --enable-bzlib \
  --enable-iconv \
  --disable-debug \
  --disable-doc \
  --disable-ffplay \
  --disable-ffprobe \
  --disable-network \
  --disable-shared \
  --enable-static \
  --enable-ffmpeg \
  --disable-sdl2 \
  --disable-xlib \
  ${EXTRA_FFMPEG_FLAGS} \
  --extra-cflags="-I${INSTALL_DIR}/include ${COMMON_ARCH_FLAGS}" \
  --extra-ldflags="-L${INSTALL_DIR}/lib ${COMMON_ARCH_FLAGS}" \
  --extra-libs="-liconv ${EXTRA_FFMPEG_LIBS:-}"

echo "==> Building FFmpeg with ${JOBS} jobs"
make -j"${JOBS}"
make install

if [ ! -f "${INSTALL_DIR}/bin/ffmpeg" ]; then
  echo "error: Built ffmpeg binary not found."
  exit 1
fi

cp "${INSTALL_DIR}/bin/ffmpeg" "${OUTPUT_BINARY}"
strip -x "${OUTPUT_BINARY}" 2>/dev/null || true
chmod +x "${OUTPUT_BINARY}"

echo "==> Verifying license, static linkage, and codecs"
LICENSE_OUTPUT="$("${OUTPUT_BINARY}" -L 2>/dev/null || true)"
VERSION_OUTPUT="$("${OUTPUT_BINARY}" -version 2>/dev/null || true)"
LICENSE_OUTPUT_SINGLE_LINE="$(printf '%s' "${LICENSE_OUTPUT}" | tr '\n' ' ')"

if printf '%s\n' "${VERSION_OUTPUT}" | grep -q -- "--enable-gpl"; then
  echo "error: Build unexpectedly enabled GPL."
  exit 1
fi

if ! printf '%s\n' "${LICENSE_OUTPUT_SINGLE_LINE}" | grep -Eqi "GNU[[:space:]]+Lesser[[:space:]]+General[[:space:]]+Public[[:space:]]+License"; then
  echo "error: Built binary is not reporting LGPL licensing."
  exit 1
fi

NON_SYSTEM_DYLIBS="$(otool -L "${OUTPUT_BINARY}" | tail -n +2 | awk '{print $1}' | grep -Ev '^(/System/Library/|/usr/lib/)' || true)"
if [ -n "${NON_SYSTEM_DYLIBS}" ]; then
  echo "error: Built ffmpeg links against non-system dynamic libraries:"
  printf '%s\n' "${NON_SYSTEM_DYLIBS}"
  exit 1
fi

ENCODERS_OUTPUT="$("${OUTPUT_BINARY}" -hide_banner -encoders 2>/dev/null || true)"
DECODERS_OUTPUT="$("${OUTPUT_BINARY}" -hide_banner -decoders 2>/dev/null || true)"
FILTERS_OUTPUT="$("${OUTPUT_BINARY}" -hide_banner -filters 2>/dev/null || true)"

if [ "${ENABLE_MP3_ENCODER}" = "1" ]; then
  printf '%s\n' "${ENCODERS_OUTPUT}" | grep -Eq '(^|[[:space:]])libmp3lame([[:space:]]|$)' || {
    echo "error: Missing libmp3lame encoder."
    exit 1
  }
fi

if [ "${ENABLE_BSD_CODECS}" = "1" ]; then
  for required_encoder in libopus libvorbis libwebp libwebp_anim libvpx libvpx-vp9 libsvtav1; do
    printf '%s\n' "${ENCODERS_OUTPUT}" | grep -Eq "(^|[[:space:]])${required_encoder}([[:space:]]|$)" || {
      echo "error: Missing required encoder: ${required_encoder}"
      exit 1
    }
  done

  printf '%s\n' "${DECODERS_OUTPUT}" | grep -Eq '(^|[[:space:]])libdav1d([[:space:]]|$)' || {
    echo "error: Missing required AV1 software decoder: libdav1d"
    exit 1
  }
fi

if [ "${ENABLE_ZIMG}" = "1" ]; then
  printf '%s\n' "${FILTERS_OUTPUT}" | grep -Eq '(^|[[:space:]])zscale([[:space:]]|$)' || {
    echo "error: Missing required zimg filter: zscale"
    exit 1
  }
fi

echo "==> Built verified LGPL+BSD static ffmpeg binary: ${OUTPUT_BINARY}"
"${OUTPUT_BINARY}" -version | head -n 3
"${OUTPUT_BINARY}" -L | sed -n '1,12p'
