#!/usr/bin/env bash
# 在 macOS + Xcode 上构建 RdpMan.ipa（或未签名 IPA）。
#
# 常用:
#   ./scripts/build-ios.sh --unsigned                         # 生成未签名 IPA（之后可用 Sideloadly/AltStore 在 Windows 上签）
#   ./scripts/build-ios.sh --method development --team ABCDE12345   # 免费/付费 Apple ID 直装（7天/1年）
#   ./scripts/build-ios.sh --method ad-hoc --team ABCDE12345        # 付费账号 ad-hoc 分发给登记过 UDID 的设备
#   ./scripts/build-ios.sh --method release-testing --team ABCDE12345  # TestFlight
#   ./scripts/build-ios.sh --mock                             # 不链接 FreeRDP（模拟内核，只验证界面/存储）
#   ./scripts/build-ios.sh --install <设备UDID>               # 构建后用 devicectl 装到已连接设备
#
# 环境变量: CONFIGURATION(Release), BUNDLE_ID(com.rdpman.ios), VERSION(1.0), BUILD_NUMBER(1), OUT_DIR(dist)
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

SCHEME="RdpMan"
CONFIGURATION="${CONFIGURATION:-Release}"
BUNDLE_ID="${BUNDLE_ID:-com.rdpman.ios}"
TEAM_ID="${TEAM_ID:-}"
VERSION="${VERSION:-1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
METHOD="${METHOD:-}"
OUT_DIR="${OUT_DIR:-$PROJECT_DIR/dist}"
INSTALL_UDID=""
FORCE_MOCK=0
SIMULATOR=0

while [ $# -gt 0 ]; do
  case "$1" in
    --unsigned) METHOD="unsigned"; shift ;;
    --mock) FORCE_MOCK=1; shift ;;
    --simulator) SIMULATOR=1; METHOD="simulator"; shift ;;
    --method) METHOD="$2"; shift 2 ;;
    --team) TEAM_ID="$2"; shift 2 ;;
    --bundle) BUNDLE_ID="$2"; shift 2 ;;
    --version) VERSION="$2"; shift 2 ;;
    --install) INSTALL_UDID="$2"; shift 2 ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

[ -n "$METHOD" ] || METHOD="development"
command -v xcodebuild >/dev/null 2>&1 || { echo "需要在 macOS 上安装 Xcode（本机是 Windows 时无法构建）" >&2; exit 1; }
[ -d "RdpMan.xcodeproj" ] || { echo "找不到 RdpMan.xcodeproj，请先在项目根目录执行 python3 scripts/gen_xcodeproj.py" >&2; exit 1; }

mkdir -p "$OUT_DIR" "$PROJECT_DIR/build"

# ---------- 是否链接 FreeRDP ----------
EXTRA=()
USE_FREERDP=0
if [ "$FORCE_MOCK" = "0" ] && [ "$SIMULATOR" = "0" ] && [ -f "Frameworks/RdpBridge.xcframework/ios-arm64/libRdpBridge.a" ]; then
  USE_FREERDP=1
fi

if [ "$USE_FREERDP" = "1" ]; then
  echo ">> 使用 FreeRDP 内核 (Frameworks/RdpBridge.xcframework)"
  BRIDGE_DIR="$PROJECT_DIR/Frameworks/RdpBridge.xcframework/ios-arm64"
  EXTRA+=(
    "SWIFT_ACTIVE_COMPILATION_CONDITIONS=\$(inherited) RDPMAN_USE_FREERDP"
    "HEADER_SEARCH_PATHS=\$(inherited) $BRIDGE_DIR/Headers"
    "OTHER_LDFLAGS=\$(inherited) -L$BRIDGE_DIR -lRdpBridge -lz -liconv -lc++ -lbz2 -lresolv"
  )
else
  echo ">> 未找到 RdpBridge.xcframework（或指定了 --mock），使用模拟内核构建"
fi

COMMON=(
  -project "RdpMan.xcodeproj"
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  "PRODUCT_BUNDLE_IDENTIFIER=$BUNDLE_ID"
  "MARKETING_VERSION=$VERSION"
  "CURRENT_PROJECT_VERSION=$BUILD_NUMBER"
)

# ---------- 模拟器 ----------
if [ "$SIMULATOR" = "1" ]; then
  xcodebuild "${COMMON[@]}" -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$PROJECT_DIR/build/DerivedData-Sim" build
  echo "模拟器构建完成：$PROJECT_DIR/build/DerivedData-Sim/Build/Products/$CONFIGURATION-iphonesimulator/RdpMan.app"
  echo "运行: xcrun simctl boot 'iPhone 15' && xcrun simctl install booted <上面的 .app> && xcrun simctl launch booted $BUNDLE_ID"
  exit 0
fi

# ---------- 未签名 IPA ----------
if [ "$METHOD" = "unsigned" ]; then
  xcodebuild "${COMMON[@]}" -sdk iphoneos -destination 'generic/platform=iOS' \
    -derivedDataPath "$PROJECT_DIR/build/DerivedData" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" \
    ${EXTRA[@]+"${EXTRA[@]}"} build
  APP="$PROJECT_DIR/build/DerivedData/Build/Products/$CONFIGURATION-iphoneos/RdpMan.app"
  rm -rf "$PROJECT_DIR/build/Payload"
  mkdir -p "$PROJECT_DIR/build/Payload"
  cp -R "$APP" "$PROJECT_DIR/build/Payload/"
  IPA="$OUT_DIR/RdpMan-$VERSION-unsigned.ipa"
  rm -f "$IPA"
  (cd "$PROJECT_DIR/build" && zip -qry "$IPA" Payload)
  echo "未签名 IPA：$IPA"
  echo "在 Windows 上用 Sideloadly / AltStore 配免费 Apple ID 即可安装（7 天有效），见 docs/distribution.md"
  exit 0
fi

# ---------- 签名构建（archive + export） ----------
case "$METHOD" in
  development|ad-hoc|release-testing|app-store-connect|enterprise) ;;
  *) echo "不支持的 --method: $METHOD" >&2; exit 2 ;;
esac
[ -n "$TEAM_ID" ] || { echo "签名构建需要 --team <TeamID>（Xcode 里看到的 10 位 Team ID）" >&2; exit 2; }

ARCHIVE="$PROJECT_DIR/build/RdpMan-$METHOD.xcarchive"
rm -rf "$ARCHIVE"
xcodebuild "${COMMON[@]}" -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  "DEVELOPMENT_TEAM=$TEAM_ID" \
  ${EXTRA[@]+"${EXTRA[@]}"} \
  -allowProvisioningUpdates archive

EXPORT_PLIST="$PROJECT_DIR/build/ExportOptions-$METHOD.plist"
cat > "$EXPORT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>$METHOD</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>$TEAM_ID</string>
	<key>destination</key>
	<string>export</string>
	<key>stripSwiftSymbols</key>
	<true/>
	<key>compileBitcode</key>
	<false/>
</dict>
</plist>
EOF

rm -rf "$OUT_DIR/$METHOD"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportOptionsPlist "$EXPORT_PLIST" \
  -exportPath "$OUT_DIR/$METHOD" -allowProvisioningUpdates
echo "导出目录：$OUT_DIR/$METHOD"

if [ -n "$INSTALL_UDID" ]; then
  APP="$ARCHIVE/Products/Applications/RdpMan.app"
  xcrun devicectl device install app --device "$INSTALL_UDID" "$APP"
  echo "已安装到设备 $INSTALL_UDID"
fi
