#!/usr/bin/env bash
# 在 macOS + Xcode 上把 FreeRDP 3.x + RdpBridge 编译成 RdpBridge.xcframework。
#
# 用法:
#   ./scripts/build-freerdp-ios.sh               # 设备 arm64 + 模拟器 arm64
#   BUILD_SIM=0 ./scripts/build-freerdp-ios.sh   # 只编设备
#
# 依赖源码/缓存目录默认 ~/.rdpman-ios-deps，可用 RDPMAN_DEPS_DIR 覆盖
# （Windows 上准备共享的缓存目录可设为 F:\AI\agent\ios-deps）。
#
# 注意：本脚本在开发机（Windows）上从未运行过，见 docs/verification.md。
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DEPS_DIR="${RDPMAN_DEPS_DIR:-$HOME/.rdpman-ios-deps}"
FREERDP_TAG="${FREERDP_TAG:-3.9.0}"
OPENSSL_TAG="${OPENSSL_TAG:-openssl-3.0.15}"
DEPLOYMENT_TARGET="${DEPLOYMENT_TARGET:-16.0}"
BUILD_SIM="${BUILD_SIM:-1}"
# STAGE_ONLY=openssl 只编 OpenSSL；STAGE_ONLY=freerdp 假定 OpenSSL 已在 $DEPS_DIR 里，只编 FreeRDP+桥；默认全部
STAGE_ONLY="${STAGE_ONLY:-all}"
OUT_DIR="$PROJECT_DIR/Frameworks"
BRIDGE_SRC="$PROJECT_DIR/RdpMan/RDP/Bridge"
STAGE="$DEPS_DIR/stage-ios"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"

log() { printf '\n=== [%s] %s ===\n' "$(date +%H:%M:%S)" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || die "缺少命令 $1"; }
need git
need cmake
need xcodebuild
need xcrun
need libtool

mkdir -p "$DEPS_DIR" "$OUT_DIR" "$STAGE"

# ---------- 1. 源码 ----------
# 用 codeload 的 tag tarball 代替 git clone：体积小、无 .git 历史，且带 --max-time，
# 不会在 CI 上无期限挂住。
fetch_src() {
  local repo="$1" tag="$2" dir="$3"
  local marker="$dir/.rdpman-src-$tag"
  if [ -f "$marker" ]; then
    return 0
  fi
  log "下载源码 $repo@$tag → $dir"
  rm -rf "$dir"
  mkdir -p "$dir"
  curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 420 \
    "https://codeload.github.com/$repo/tar.gz/refs/tags/$tag" | tar xz -C "$dir" --strip-components=1
  touch "$marker"
}

FREERDP_SRC="$DEPS_DIR/FreeRDP"
OPENSSL_SRC="$DEPS_DIR/openssl"
fetch_src FreeRDP/FreeRDP "$FREERDP_TAG" "$FREERDP_SRC"
if [ "$STAGE_ONLY" != "freerdp" ]; then
  fetch_src openssl/openssl "$OPENSSL_TAG" "$OPENSSL_SRC"
fi

if [ "$STAGE_ONLY" = "clone" ]; then
  log "源码下载完成（STAGE_ONLY=clone），退出"
  exit 0
fi

# ---------- 2. OpenSSL ----------
# 平台名 -> (FreeRDP cmake PLATFORM, OpenSSL Configure 目标, sdk, clang arch 参数)
openssl_target() {
  local plat="$1"
  local candidates
  if [ "$plat" = "OS64" ]; then
    candidates="ios64-xcrun ios64-cross"
  else
    candidates="iossimulator-arm64-xcrun ios64-simulator-xcrun iossimulator-xcrun"
  fi
  (cd "$OPENSSL_SRC" && ./Configure LIST 2>/dev/null) > "$DEPS_DIR/openssl-targets.txt" || true
  for t in $candidates; do
    if grep -qx "$t" "$DEPS_DIR/openssl-targets.txt"; then
      echo "$t"
      return 0
    fi
  done
  return 1
}

build_openssl() {
  local plat="$1"
  local prefix="$DEPS_DIR/openssl-$plat"
  if [ -f "$prefix/lib/libcrypto.a" ] && [ -f "$prefix/lib/libssl.a" ]; then
    log "OpenSSL ($plat) 已存在，跳过"
    return 0
  fi
  local target
  target="$(openssl_target "$plat" || true)"
  [ -n "$target" ] || die "找不到适用于 $plat 的 OpenSSL Configure 目标"
  log "构建 OpenSSL $OPENSSL_TAG ($plat / $target)"
  local bdir="$DEPS_DIR/openssl-build-$plat"
  rm -rf "$bdir"
  mkdir -p "$bdir"
  pushd "$bdir" >/dev/null
  if [ "$plat" = "SIMULATORARM64" ]; then
    "$OPENSSL_SRC/Configure" "$target" no-shared no-dso no-async no-tests \
      --prefix="$prefix" --openssldir="$prefix/ssl"
  else
    "$OPENSSL_SRC/Configure" "$target" no-shared no-dso no-async no-tests \
      --prefix="$prefix" --openssldir="$prefix/ssl"
  fi
  make -j"$JOBS" build_libs
  make install_sw >/dev/null
  popd >/dev/null
}

# ---------- 3. FreeRDP ----------
build_freerdp() {
  local plat="$1"
  local openssl_prefix="$DEPS_DIR/openssl-$plat"
  local bdir="$DEPS_DIR/freerdp-build-$plat"
  local list="$DEPS_DIR/freerdp-libs-$plat.txt"
  if [ -s "$list" ]; then
    local cached=1
    while IFS= read -r line; do
      [ -n "$line" ] && [ -f "$line" ] || cached=0
    done < "$list"
    if [ "$cached" = "1" ] && grep -q 'libfreerdp3.a' "$list"; then
      log "FreeRDP ($plat) 静态库已存在，跳过编译"
      return 0
    fi
  fi
  # RDPMAN_SKIP_CONFIGURE=1: 复用已有的 Xcode 工程目录（跨 job 续编）；
  # RDPMAN_CONFIG_ONLY=1: 只做 cmake 配置后退出。
  if [ "${RDPMAN_SKIP_CONFIGURE:-0}" = "1" ] && [ -d "$bdir/FreeRDP.xcodeproj" ]; then
    log "复用已有 FreeRDP 构建目录（跳过 cmake 配置）"
  else
  log "配置 FreeRDP $FREERDP_TAG ($plat)"
  rm -rf "$bdir"
  cmake -S "$FREERDP_SRC" -B "$bdir" -G Xcode \
    -DCMAKE_TOOLCHAIN_FILE="$FREERDP_SRC/cmake/ios.toolchain.cmake" \
    -DPLATFORM="$plat" \
    -DDEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
    -DCMAKE_XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED=NO \
    -DBUILD_SHARED_LIBS=OFF \
    -DWITH_CLIENT=OFF -DWITH_SERVER=OFF -DWITH_SAMPLE=OFF \
    -DWITH_CLIENT_CHANNELS=OFF -DWITH_CLIENT_SDL=OFF \
    -DWITH_FFMPEG=OFF -DWITH_SWSCALE=OFF -DWITH_DSP_FFMPEG=OFF -DWITH_VIDEO_FFMPEG=OFF \
    -DWITH_CAIRO=OFF -DWITH_PULSE=OFF -DWITH_ALSA=OFF -DWITH_WAYLAND=OFF -DWITH_X11=OFF \
    -DWITH_KRB5=OFF -DWITH_CUPS=OFF -DWITH_PCSC=OFF -DWITH_FUSE=OFF -DWITH_OSS=OFF \
    -DWITH_MANPAGES=OFF -DWITH_WEBVIEW=OFF \
    -DWITH_ICU=OFF -DWITH_URIPARSER=OFF \
    -DWITH_OPUS=OFF -DWITH_SOXR=OFF -DWITH_LAME=OFF -DWITH_FAAD2=OFF -DWITH_FAAC=OFF \
    -DWITH_GSM=OFF -DWITH_OPENH264=OFF \
    -DWITH_AZURE_AD=OFF -DWITH_AAD=OFF \
    -DWITH_JSON_DISABLED=ON \
    -DWITH_OPENSSL=ON -DWITH_MBEDTLS=OFF \
    -DOPENSSL_ROOT_DIR="$openssl_prefix" \
    -DOPENSSL_INCLUDE_DIR="$openssl_prefix/include" \
    -DOPENSSL_CRYPTO_LIBRARY="$openssl_prefix/lib/libcrypto.a" \
    -DOPENSSL_SSL_LIBRARY="$openssl_prefix/lib/libssl.a" \
    -DCMAKE_PREFIX_PATH="$openssl_prefix" \
    -DCMAKE_XCODE_ATTRIBUTE_IPHONEOS_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
  fi

  if [ "${RDPMAN_CONFIG_ONLY:-0}" = "1" ]; then
    log "只配置不编译（RDPMAN_CONFIG_ONLY=1），退出"
    exit 0
  fi

  log "编译 FreeRDP ($plat)"
  cmake --build "$bdir" --config Debug

  find "$bdir" \( -name 'libfreerdp3.a' -o -name 'libwinpr3.a' -o -name 'libfreerdp-client3.a' \) \
    > "$DEPS_DIR/freerdp-libs-$plat.txt"
  if ! grep -q 'libfreerdp3.a' "$DEPS_DIR/freerdp-libs-$plat.txt"; then
    die "没找到 FreeRDP 静态库，检查 $bdir 的构建日志"
  fi
}

# ---------- 4. 编译 RdpBridge.c 并打包成静态 framework ----------
package_bridge() {
  local plat="$1"
  local bdir="$DEPS_DIR/freerdp-build-$plat"
  local openssl_prefix="$DEPS_DIR/openssl-$plat"
  local out="$STAGE/$plat"
  rm -rf "$out"
  mkdir -p "$out"

  local sdk arch minflag
  if [ "$plat" = "OS64" ]; then
    sdk="iphoneos"; arch="arm64"; minflag="-miphoneos-version-min=$DEPLOYMENT_TARGET"
  else
    sdk="iphonesimulator"; arch="arm64"; minflag="-mios-simulator-version-min=$DEPLOYMENT_TARGET"
  fi
  local sysroot
  sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"

  log "编译 RdpBridge.c ($plat)"
  xcrun --sdk "$sdk" clang -arch "$arch" "$minflag" -isysroot "$sysroot" \
    -I "$BRIDGE_SRC/include" \
    -I "$FREERDP_SRC/include" \
    -I "$FREERDP_SRC/winpr/include" \
    -I "$bdir/include" \
    -I "$bdir/winpr/include" \
    -I "$openssl_prefix/include" \
    -c "$BRIDGE_SRC/RdpBridge.c" -o "$out/RdpBridge.o"

  local libs=()
  while IFS= read -r line; do
    [ -n "$line" ] && libs+=("$line")
  done < "$DEPS_DIR/freerdp-libs-$plat.txt"
  libs+=("$openssl_prefix/lib/libssl.a" "$openssl_prefix/lib/libcrypto.a")

  lipo -info "$out/RdpBridge.o" || true
  for lib in "${libs[@]}"; do
    printf 'archive %s -> ' "$(basename "$lib")"
    lipo -info "$lib" 2>&1 | head -1 || true
  done

  libtool -static -o "$out/libRdpBridge.a" "$out/RdpBridge.o" "${libs[@]}"
  mkdir -p "$out/Headers"
  cp "$BRIDGE_SRC/include/RdpBridge.h" "$out/Headers/RdpBridge.h"
  cat > "$out/Headers/module.modulemap" <<'EOF'
module RdpBridge {
    header "RdpBridge.h"
    export *
}
EOF
  echo "合并后:"; lipo -info "$out/libRdpBridge.a"
}

# ---------- 5. 组装 XCFramework ----------
PLATFORMS=("OS64")
[ "$BUILD_SIM" = "1" ] && PLATFORMS+=("SIMULATORARM64")

for plat in "${PLATFORMS[@]}"; do
  if [ "$STAGE_ONLY" != "freerdp" ]; then
    build_openssl "$plat"
  fi
done
if [ "$STAGE_ONLY" = "openssl" ]; then
  echo "OpenSSL 阶段完成：$DEPS_DIR/openssl-OS64"
  exit 0
fi

for plat in "${PLATFORMS[@]}"; do
  build_freerdp "$plat"
  package_bridge "$plat"
done

log "生成 RdpBridge.xcframework 目录"
# 说明：FreeRDP 的 Apple Release 构建启用了 IPO（-flto=thin），静态库里会带 LLVM bitcode 对象，
# `xcodebuild -create-xcframework` 会报 Unknown header: 0xb17c0de。这里直接按 XCFramework 的
# 目录布局放好 arm64 切片（链接器能正常处理 LTO 对象），App 侧用路径直接链接。
rm -rf "$OUT_DIR/RdpBridge.xcframework"
for plat in "${PLATFORMS[@]}"; do
  case "$plat" in
    OS64) slice="ios-arm64" ;;
    *) slice="ios-arm64-simulator" ;;
  esac
  dst="$OUT_DIR/RdpBridge.xcframework/$slice"
  mkdir -p "$dst"
  cp "$STAGE/$plat/libRdpBridge.a" "$dst/libRdpBridge.a"
  rm -rf "$dst/Headers"
  cp -R "$STAGE/$plat/Headers" "$dst/Headers"
done
cat > "$OUT_DIR/RdpBridge.xcframework/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>ios-arm64</string>
			<key>LibraryPath</key>
			<string>libRdpBridge.a</string>
			<key>SupportedArchitectures</key>
			<array><string>arm64</string></array>
			<key>SupportedPlatform</key>
			<string>ios</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
EOF

echo
echo "完成：$OUT_DIR/RdpBridge.xcframework"
echo "下一步：./scripts/build-ios.sh --method development --team <你的TeamID>"
