# 验证状态（诚实清单）

日期：2026-12-26，开发机：Windows x86_64（无 macOS / Xcode / Swift 编译器）。

## 本机已做的验证（可复现）

| 检查 | 命令 | 结果 |
|------|------|------|
| Xcode 工程文件语法与引用完整性（自写 NeXTSTEP plist 解析器） | `py -3 scripts/validate_project.py` | 通过：78 个对象、24 个 Swift 文件全部在 Sources 阶段、所有引用存在 |
| Info.plist / entitlements / xcscheme / 资源 JSON 解析 | 同上 | 通过 |
| App 图标尺寸 | 同上 | 1024×1024 PNG 通过 |
| Swift 源码括号配平（粗检） | 同上 | 24 个文件全部通过 |
| 到期日期算法口径（Python 复刻） | `py -3 scripts/test_expire_logic.py` | 通过：2026-09-24 → 2026-10-23、续费等 10 个断言 |
| 兼容旧的 `SvrList.ini` 解析逻辑 | 人工对照 `rdpman/SvrList_test.ini` 格式 | 结构匹配（未运行） |

## **未**验证的内容（需要在 Mac 上完成）

1. **Swift 代码从未被编译过**：没有 swiftc / Xcode。可能存在的编译错误包括：
   - SwiftUI 视图里个别 API 的可用性（目标 iOS 16.0）；
   - `FreeRDPEngine.swift` 中 C 常量的导入类型（`RDPM_BUTTON_*` 假定为 `Int32`）；
   - `ServerStore` 的 `@MainActor` 与 `ServerStore()` 在 `@main App` 里的初始化；
   - `Timer.scheduledTimer` 在 `SessionViewModel.init` 里的线程前提；
   - `UIScreen.main` 在 iOS 16+ 的弃用警告（应只是警告）。
2. **`RdpBridge.c` 从未用 FreeRDP 头文件编译过**：对照 FreeRDP 3.9.0 的 `client/Sample/tf_freerdp.c` 与 `input.h` 写成，但以下名称/行为按经验假定，首次编译可能需要改：
   - 设置项：`FreeRDP_IgnoreCertificate`、`FreeRDP_AutoReconnectActive`、`FreeRDP_SupportGraphicsPipeline`、`FreeRDP_RedirectClipboard`、`FreeRDP_AudioPlayback`、`FreeRDP_DeactivateClientDecoding`、`FreeRDP_CertificateCallbackPreferPEM`；
   - `rdpGdi` 字段 `primary_buffer` / `stride` / `width` / `height` 与 `invalid` 矩形的 `left/top/right/bottom`；
   - `gdi_resize`、`gdi_init(instance, PIXEL_FORMAT_BGRA32)`；
   - `freerdp_input_send_keyboard_event` 的 flags 组合（是否要 `KBD_FLAGS_DOWN`）、`freerdp_input_send_unicode_keyboard_event` 的 flags。
3. **`scripts/build-freerdp-ios.sh` 从未执行过**：CMake 选项、OpenSSL Configure 目标名（脚本会自动探测）、Xcode 生成器的产物路径是按其惯例写的，首次在 Mac 上运行可能需要微调。
4. **`scripts/build-ios.sh` 从未执行过**：`xcodebuild` 参数、`ExportOptions.plist` 的 `method` 字符串（Xcode 15.3+ 的 `release-testing`/`app-store-connect`、旧版的 `app-store`）以本机 Xcode 版本为准。
5. **没有产出 IPA**：本机无法构建、无法签名，`dist/` 目录不存在 IPA。
6. **功能未真机验证**：
   - 真实 RDP 连接（NLA/TLS、自定义端口、空密码凭据弹窗、Ctrl+Alt+Del、键盘/触控/滚轮/触控板模式、外接键盘、Win 组合键）；
   - Keychain 存储与启动密码的加解密往返；
   - 到期提醒的启动/后台弹出、列表三色；
   - 软键盘弹出、中文输入法上屏（走 Unicode 键盘事件，可能不被远程接受）。
7. **模拟内核（MockRdpEngine）也未运行过**（同样需要 Xcode）。

## 下一步在 Mac 上的最小验证顺序

```bash
python3 scripts/validate_project.py
./scripts/build-ios.sh --simulator --mock      # 先验证 UI/存储/到期逻辑能否编译运行
./scripts/build-freerdp-ios.sh                 # 编译内核（可能需要按报错修 RdpBridge.c）
./scripts/build-ios.sh --method development --team <TEAM> --install <UDID>
```

在真机上按下列清单过一遍：
- 新增/编辑/删除服务器 → 杀掉 App 重开数据仍在；设置启动密码 → 重启需要解锁；取消密码恢复免密；
- 到期 3 天内/已过期 → 启动弹提醒 → 勾选「我已续费」日期按规则变化；
- 真实服务器：连接成功看到桌面；自定义端口；空密码弹凭据；Ctrl+Alt+Del 弹安全界面；
- 触控：点按/拖动/滚轮/右键/触控板模式；软键盘输入英文；外接键盘输入与 Command 当 Win 键；Win+D/Win+E/Alt+Tab；
- 全屏/窗口切换；断网后自动重连或显示错误码；断开返回列表。
