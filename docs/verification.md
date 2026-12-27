# 验证状态（诚实清单）

更新：2026-12-27。开发机是 Windows x86_64（无 macOS / Xcode / Swift 编译器），编译通过 GitHub Actions 的 macOS 15 runner 完成。

## 本机已做的验证（可复现）

| 检查 | 命令 | 结果 |
|------|------|------|
| Xcode 工程文件语法与引用完整性（自写 NeXTSTEP plist 解析器） | `py -3 scripts/validate_project.py` | 通过：pbxproj 可解析、24 个 Swift 文件全部在 Sources 阶段、所有引用存在 |
| Info.plist / entitlements / xcscheme / 资源 JSON 解析 | 同上 | 通过 |
| App 图标尺寸 | 同上 | 1024×1024 PNG 通过 |
| Swift 源码括号配平（粗检） | 同上 | 24 个文件全部通过 |
| 到期日期算法口径（Python 复刻） | `py -3 scripts/test_expire_logic.py` | 通过：2026-09-24 → 2026-10-23、续费等 10 个断言 |
| 兼容旧的 `SvrList.ini` 解析逻辑 | 人工对照 `rdpman/SvrList_test.ini` 格式 | 结构匹配（未运行） |

## 云端 macOS 构建已验证（GitHub Actions，run 52114631998）

| 阶段 | 结果 |
|------|------|
| OpenSSL 3.0.15 iOS arm64 交叉编译 | 成功（`rdpman-openssl-ios` artifact） |
| FreeRDP 3.9.0（`cmake/ios.toolchain.cmake` + Xcode 生成器，Debug）静态库 | 成功：`libfreerdp3.a` / `libwinpr3.a` / `libfreerdp-client3.a` |
| `RdpBridge.c` 用 FreeRDP 3.9 头文件编译 + 合并静态库成 `RdpBridge.xcframework`（arm64 设备切片） | 成功 |
| Swift 24 个文件编译 + 链接 FreeRDP 静态库 + 打包未签名 IPA | 成功 |
| 成品 | `C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa`，约 3.3 MB（模拟内核版仅约 318 KB） |

IPA 自检（解包后读取）：`CFBundleIdentifier = com.rdpman.ios`、`MinimumOSVersion = 16.0`；主程序/调试库中能查到 FreeRDP 符号（`FreeRDP`/`freerdp`/`winpr` 字符串大量存在），说明链接的是真实 FreeRDP 内核而不是模拟内核。

## 编译过程中实际遇到并修掉的问题

1. `RdpBridge.c`：`<assert.h>` 被 FreeRDP 自带的 `assert.h` 遮蔽 → winpr include 路径不能带 `winpr/include/winpr`。
2. FreeRDP 3.9 的设置项名与 2.x 不同：自动重连改用 `FreeRDP_AutoReconnectMaxRetries` 等实际名称；`HGDI_RGN` 字段为 `x/y/w/h/null`。
3. FreeRDP Release 构建开 IPO（thin LTO），`xcodebuild -create-xcframework` 不认 LTO 对象（`Unknown header: 0xb17c0de`）→ 不用 `-create-xcframework`，按 XCFramework 目录布局手工放 `ios-arm64/{libRdpBridge.a,Headers}`。
4. Swift 编译错若干（`KeyMap`、`MockRdpEngine`、`HardwareKeyboard`、`RdpScreenView`）已修。
5. **链接缺符号**（`-DWITH_CLIENT_CHANNELS=OFF` 且 iOS 目标未编 winpr 串口模块）：
   - `freerdp_channels_load_static_addin_entry`（由 `freerdp_client_context_new` 引用）
   - `CommDeviceIoControl`、`_comm_ioctl_tcsetattr`（winpr `comm.o` 引用）
   → 在 `RdpBridge.c` 的 `#if defined(__APPLE__)` 里提供弱桩（通道入口返回 NULL、串口入口返回失败）；本应用不打开串口，且桥接里已 `AudioPlayback = FALSE`、`RedirectClipboard = FALSE`，这些入口运行期不会被调用。
6. GitHub Actions 单个 job 约 15 分钟会被硬取消 → 拆分 4 个短 job 并用 artifact 传依赖；`git clone` 偶发挂住 → 改用 codeload tarball + `--max-time`。

## **未**验证的内容

1. **签名与安装**：未签名 IPA 需要在 Windows 上用 Sideloadly + Apple ID（免费 7 天）签名才能装到 iPhone，本机没有 Apple ID，未验证签名/安装流程。
2. **真机运行与真实 RDP 连接**：NLA/TLS、自定义端口、空密码凭据弹窗、画面渲染、Ctrl+Alt+Del、触控/滚轮/触控板、软键盘（含中文输入法 Unicode 路径）、外接键盘、Win 组合键、全屏/窗口切换、自动重连 —— 全部未在真机上跑过。
3. **Keychain/AES-GCM 读写往返**、启动密码、到期提醒弹框、`SvrList.ini` 导入：只做了静态检查，未运行。
4. **iOS 模拟器构建**：CI 只编了设备 arm64（`BUILD_SIM=0`）；模拟器切片与 `--simulator` 路径未在 CI 上跑过。
5. 未在 Mac 上手工执行过 `scripts/build-ios.sh --method development/ad-hoc/release-testing`（带签名/导出流程）。

## 真机上需要主人过一遍的清单

- 新增/编辑/删除服务器 → 杀掉 App 重开数据仍在；设置启动密码 → 重启需要解锁；取消密码恢复免密；
- 到期 3 天内/已过期 → 启动弹提醒 → 勾选「我已续费」日期按规则变化；
- 真实服务器：连接成功看到桌面；自定义端口；空密码弹凭据；Ctrl+Alt+Del 弹安全界面；
- 触控：点按/拖动/滚轮/右键/触控板模式；软键盘输入英文；外接键盘输入与 Command 当 Win 键；Win+D/Win+E/Alt+Tab；
- 全屏/窗口切换；断网后自动重连或显示错误码；断开返回列表。
