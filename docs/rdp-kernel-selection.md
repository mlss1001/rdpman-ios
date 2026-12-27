# iOS 侧 RDP 内核选型调研

日期：2026-12-26。目标：iPhone / iPad 上用开源内核实现真实 RDP 连接，要求 CredSSP/NLA、自定义端口、TLS、可发送 Ctrl+Alt+Del、支持触控与键盘输入。

## 结论

**主选：FreeRDP 3.x（当前钉在 3.9.0，Apache-2.0）编译成 iOS 静态库 / XCFramework，用一层 C 桥（`RdpBridge`）暴露给 Swift。**

- 成熟度最高、协议覆盖最全，与 Windows 版 mstsc 行为最接近（NLA / CredSSP、TLS、RDP 加密、各种编解码器）。
- 有官方 iOS 端口（`docs/README.ios`，官方 iOS 示例客户端要求 iOS 15+，Xcode 26 说明里要求预编译 OpenSSL、H.264 可选依赖 FFmpeg），说明“FreeRDP 在 iOS 上能跑”是被官方维护的路径，不是我们独创。
- 开源协议 Apache-2.0，允许闭源分发（保留版权/NOTICE 即可）。
- 代价：需要 macOS + Xcode 做交叉编译；依赖 OpenSSL（NLA 必需）；静态库体积偏大（FreeRDP + WinPR + OpenSSL 合计通常十几 MB 级，App Store 上架可用 App Thinning/剥离调试符号）；C API 版本间有变化。

**备选：IronRDP（Devolutions 的 Rust RDP 实现，Apache-2.0/MIT 双协议）**

- 纯 Rust、模块化、内存安全，自带 NLA/CredSSP，近两年活跃维护，`ironrdp-client` 已是可复用客户端库。
- 可 `rustup target add aarch64-apple-ios` 后 `cargo build --release --target aarch64-apple-ios` 产出静态库（`staticlib`），再用 C ABI 封装给 Swift，与 FreeRDP 方案在架构上可互换（本工程已用 `RdpEngine` 协议隔离内核）。
- 代价：Rust 工具链与 iOS 目标链；API 变动快、示例少；渲染/输入/剪贴板都要自己接；中文输入路径未验证。如果以后想摆脱 OpenSSL/大体积，可把它作为二期替换。

**不推荐**

- 纯 Swift 重写 RDP 协议：没有成熟的开源库，CredSSP/NLA、位图/编解码、输入通道工程量巨大，投入产出比极差。
- 闭源商业 SDK（如各类 Remote Desktop SDK）：需付费授权，且用户要求开源内核。
- 直接用 FreeRDP 官方 `client/iOS` 示例 app：它是一个完整 app（带签名 Team 要求），不是给第三方工程链接的库；我们要的是“库 + 自己的 UI”，所以走 CMake 工具链编库。

## FreeRDP 方案的具体做法（已在 `scripts/build-freerdp-ios.sh` 中实现）

1. 用 FreeRDP 自带的 `cmake/ios.toolchain.cmake`（ios-cmake 的 fork），`-DPLATFORM=OS64` / `SIMULATORARM64`，`-G Xcode`，`-DBUILD_SHARED_LIBS=OFF`。
2. 关掉所有可选依赖：FFmpeg、FFmpeg H.264、cairo、X11/Wayland、ALSA/Pulse、krb5、cups、pcsc、fuse、opus、openh264、JSON、Azure AD 等，只保留核心 + GDI + 输入；打开 OpenSSL（NLA/TLS 需要）。
   - 关掉 `GraphicsPipeline`（RemoteFX/GFX H.264 路径需要 FFmpeg），走传统位图更新路径，`gdi_init(instance, PIXEL_FORMAT_BGRA32)` 直接拿到 BGRA32 帧缓冲。
3. OpenSSL 3.0.x 用 `ios64-xcrun`（模拟器用 `iossimulator-*-xcrun`）`no-shared` 构建成静态库。
4. `RdpBridge.c` 用 FreeRDP 3.9 的 `client/Sample` 同款自定义客户端入口（`RDP_CLIENT_ENTRY_POINTS` + `freerdp_client_context_new` + `freerdp_client_start`），事件循环参照 sample 的 `freerdp_get_event_handles` / `WaitForMultipleObjects(50ms)` / `freerdp_check_event_handles`。
5. 通过 `libtool -static` 把 `RdpBridge.o + libfreerdp3.a + libwinpr3.a + libfreerdp-client3.a + libssl.a + libcrypto.a` 合成一个静态 framework，再用 `xcodebuild -create-xcframework` 打成 `Frameworks/RdpBridge.xcframework`。
6. App 侧 `scripts/build-ios.sh` 用命令行注入 `SWIFT_ACTIVE_COMPILATION_CONDITIONS=RDPMAN_USE_FREERDP`、`FRAMEWORK_SEARCH_PATHS`、`OTHER_LDFLAGS=-framework RdpBridge -lz -liconv -lc++ -lbz2 -lresolv` 链接；没生成 XCFramework 时自动退回 `MockRdpEngine`（模拟画面），界面/存储/到期功能照常用。

## 关键协议点

| 需求 | FreeRDP 对应 |
|------|--------------|
| CredSSP / NLA | FreeRDP 默认协商（`PROTOCOL_HYBRID`），由 OpenSSL 提供 TLS；不强制限制协议版本 |
| 自定义端口 | `freerdp_settings_set_uint32(settings, FreeRDP_ServerPort, port)`（与 Windows 版 NOTES 里的坑一致：不要拼 `IP:端口` 到主机名） |
| 自签名证书 | `FreeRDP_IgnoreCertificate = TRUE`（对应 xfreerdp 的 `/cert:ignore`） |
| 分辨率 | `FreeRDP_DesktopWidth/Height/ColorDepth`，自适应取设备像素尺寸并取偶 |
| 发送 Ctrl+Alt+Del | 发扫描码序列 Ctrl(0x1D) + Alt(0x38) + Delete(0x53, 扩展)，不是虚拟键码（Windows 版 NOTES 已踩过这个坑） |
| 键盘 | `freerdp_input_send_keyboard_event(input, flags, scancode)`，`KBD_FLAGS_EXTENDED`/`KBD_FLAGS_RELEASE`；外接键盘用 HID Usage → PS/2 扫描码表；Command 键映射 Windows 键 |
| 鼠标 / 滚轮 | `freerdp_input_send_mouse_event(input, PTR_FLAGS_MOVE|BUTTONx|WHEEL, x, y)` |
| 断线重连 | `FreeRDP_AutoReconnectActive` |
| 剪贴板 / 音频 / 驱动重定向 | 本期未接入（默认关闭，减少构建依赖与风险） |

## 已知代价与风险

- **无法在 Windows 上验证编译**：C 桥代码是对照 FreeRDP 3.9.0 源码写的，首次在 Mac 编译可能需要按报错微调（尤其是设置项/结构体字段名）；详见 `docs/verification.md`。
- **包体积**：静态链接 FreeRDP + OpenSSL 后 IPA 体积预计增加十几 MB；关掉 FFmpeg 已是最小化方案，但 GUI 刷新完全靠 CPU 位图拷贝（15fps 合并重绘），高分辨率下性能一般；后续要流畅可接 FFmpeg H.264/GFX 或改用 IronRDP + Metal。
- **输入体验**：本工程用 `CALayer.contents = CGImage` 15fps 刷屏，够用但不极致；Draco/AVX 等编码在 FreeRDP 内置可用（未关），性能未实测。
- **App Store 审核**：RDP 客户端属于允许类别；使用自签名证书忽略需要自己承担安全提示（本 App 在会话前未做证书指纹展示，属已知简化）。
- **中文输入**：软键盘的 ASCII 直接按扫描码发送；非 ASCII（中文输入法上屏）走 `freerdp_input_send_unicode_keyboard_event`，是否被远程 Windows 接受未在真机验证。

## 参考资料

- FreeRDP `docs/README.ios`（官方 iOS 构建说明）: https://github.com/FreeRDP/FreeRDP/blob/master/docs/README.ios
- FreeRDP `client/Sample/tf_freerdp.c`（3.9.0，本桥接代码的结构来源）
- FreeRDP `include/freerdp/input.h`、`include/freerdp/scancode.h`
- IronRDP: https://github.com/Devolutions/IronRDP
- 社区参考：mRemote（2026 年，个人开源 iOS RDP 客户端，FreeRDP C 桥 + SwiftUI/Metal）
