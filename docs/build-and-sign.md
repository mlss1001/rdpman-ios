# 构建与签名步骤（逐条命令）

> 前提：本机是 Windows，没有 Xcode，**以下命令都要在 macOS 上执行**（或 GitHub Actions 的 macOS runner，见第 6 节）。
> 依赖下载/缓存统一放 `F:\AI\agent\ios-deps`（在 Mac 上对应可用 `RDPMAN_DEPS_DIR=~/rdpman-ios-deps` 或你指定的目录）。

## 0. 环境

- macOS 14+（FreeRDP 3.9 的官方 iOS 说明要求较新的 Xcode，建议 Xcode 16+，App Store 免费下载）。
- Xcode 命令行工具：`xcode-select --install`；装完 Xcode 后 `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`。
- CMake、Git：`brew install cmake git`（或 `brew install xcodegen` 作为可选方案）。
- 可选：`brew install ios-deploy`（旧式安装工具）。

## 1. 拷贝项目

把整个 `F:\AI\C++\3389\app-ios` 拷到 Mac，例如 `~/work/app-ios`，然后在项目根目录执行：

```bash
cd ~/work/app-ios
chmod +x scripts/*.sh
python3 scripts/gen_xcodeproj.py        # 重新生成 RdpMan.xcodeproj（已附带生成好的版本，可不跑）
python3 scripts/validate_project.py     # 静态校验（不需要 Xcode）
```

## 2. （推荐）构建 FreeRDP 内核

```bash
# 设备 + 模拟器 arm64，产物：Frameworks/RdpBridge.xcframework
RDPMAN_DEPS_DIR="$HOME/rdpman-ios-deps" ./scripts/build-freerdp-ios.sh

# 只编设备（更快、更省空间）
BUILD_SIM=0 ./scripts/build-freerdp-ios.sh
```

- 首次会 `git clone` FreeRDP 3.9.0 与 OpenSSL 3.0.15，下载与构建缓存都在 `RDPMAN_DEPS_DIR`。
- 成功标志：出现 `Frameworks/RdpBridge.xcframework/ios-arm64/RdpBridge.framework/RdpBridge`。
- 如果 CMake 报某个 `-DWITH_…` 选项名不认识，删掉该行重跑即可（不同小版本的选项名有增减）；如果 `RdpBridge.c` 报字段/常量名错，按报错在 `RdpMan/RDP/Bridge/RdpBridge.c` 里改（对照 FreeRDP 源码里 `client/Sample/tf_freerdp.c`、`include/freerdp/*.h`）。
- 不编也可以：跳过本步，后面的构建会用模拟内核（界面、列表、加密存储、到期提醒可用，连接页显示模拟画面）。

## 3. 用 Xcode 打开、设置签名

```bash
open RdpMan.xcodeproj
```

1. 左侧选 RdpMan target → Signing & Capabilities → Team 选你的 Apple ID/团队。
2. **Bundle Identifier** 改成一个全球唯一的（免费账号也一样，例如 `com.yourname.rdpman`）。
3. 选真机，点 Run（⌘R）。免费 Apple ID 有效 7 天；付费 1 年。

如果 Xcode 提示「Frameworks/RdpBridge.xcframework 找不到」：确认已跑到第 2 步并在 Xcode 的 `Project → RdpMan → Build Settings` 里给 Release/Debug 的 `Swift Compiler - Custom Flags → Active Compilation Conditions` 加上 `RDPMAN_USE_FREERDP`，或者直接用下面的命令行脚本（会自动注入这些参数）。

## 4. 命令行构建（推荐，参数已封装）

```bash
# 4.1 未签名 IPA（任何 Mac 都能出，不需要开发者账号）
./scripts/build-ios.sh --unsigned
# 产物: dist/RdpMan-1.0-unsigned.ipa
# 之后在 Windows 上用 Sideloadly 配免费 Apple ID 安装（7 天，见 docs/distribution.md）

# 4.2 免费/付费账号 development 签名并直接装到连着 Mac 的 iPhone
#     Team ID 在 Xcode 的 Signing 页面或 developer.apple.com → Membership 里看（10 位，如 ABCDE12345）
./scripts/build-ios.sh --method development --team ABCDE12345 --bundle com.yourname.rdpman --install <设备UDID>
# 产物: dist/development/RdpMan.ipa

# 4.3 付费账号 ad-hoc 分发（设备 UDID 先在开发者后台登记）
./scripts/build-ios.sh --method ad-hoc --team ABCDE12345 --bundle com.yourname.rdpman

# 4.4 TestFlight
./scripts/build-ios.sh --method release-testing --team ABCDE12345 --bundle com.yourname.rdpman

# 4.5 App Store
./scripts/build-ios.sh --method app-store-connect --team ABCDE12345 --bundle com.yourname.rdpman

# 4.6 只验证模拟器（不需要签名、不需要 FreeRDP）
./scripts/build-ios.sh --simulator --mock
xcrun simctl boot "iPhone 15" || true
xcrun simctl install booted build/DerivedData-Sim/Build/Products/Release-iphonesimulator/RdpMan.app
xcrun simctl launch booted com.rdpman.ios

# 4.7 强制用模拟内核构建（排查问题时）
./scripts/build-ios.sh --mock --unsigned
```

设备 UDID 查询：

```bash
xcrun devicectl list devices
# 或 Finder 选中设备 → 点序列号栏切换到 UDID
```

## 5. 用 Windows 给未签名 IPA 签名（免费 Apple ID）

1. 在 Mac 或 GitHub Actions 上得到 `RdpMan-1.0-unsigned.ipa`。
2. Windows 上安装 Sideloadly（https://sideloadly.io ）；iPhone 用数据线连电脑；打开「设备」信任。
3. Sideloadly 里：IPA 拖入 → 填 Apple ID → Start；输入 Apple ID 密码（只发给 Apple）和双重认证验证码。
4. iPhone：设置 → 通用 → VPN 与设备管理 → 信任你的开发者证书，然后打开 RdpMan。
5. 7 天后过期：Sideloadly 的自动刷新守护进程会在后台重签；也可以在到期前手动再点一次 Start。

## 6. 没有 Mac：GitHub Actions 出未签名 IPA

1. 把 `app-ios` 目录作为仓库推到 GitHub。
2. 仓库 → Actions → **build-unsigned-ipa** → Run workflow（`.github/workflows/build-unsigned-ipa.yml` 会自动跑 `validate_project.py` 与 `./scripts/build-ios.sh --unsigned`）。
3. 下载 artifact `RdpMan-unsigned-ipa`（内含 `.ipa`），按第 5 节用 Sideloadly 安装。
4. 如果要在 CI 里连 FreeRDP 一起编：在仓库 Settings → Variables 新增 `RDPMAN_BUILD_FREERDP=1`（首次构建耗时较长）。

## 7. 常见问题

| 现象 | 原因 / 处理 |
|------|-------------|
| `Signing for "RdpMan" requires a development team` | 没有传 Team：用 `--team` 或在 Xcode 里选 Team |
| `bundle identifier is not available` | Bundle ID 被别人占用：换一个 `--bundle com.xxx.rdpman` |
| `Unable to install … not been provisioned` | ad-hoc/development：设备 UDID 没登记或 Profile 过期 |
| 免费账号 7 天后打不开 | 正常，重签（Sideloadly/AltStore 自动刷新） |
| 连接直接失败（错误码） | 看会话页错误码；确认端口、帐号密码、服务器是否支持 NLA；先确认用的是 FreeRDP 构建（设置页 → 关于 → RDP 内核） |
| 画面全黑 | 该服务器可能只走 GFX/H.264；当前桥接关闭了 GraphicsPipeline，需要开启 FFmpeg 重新编译 FreeRDP |
| `IndexStoreDB / Swift 版本错误` | Xcode 版本太旧，升级 Xcode |
