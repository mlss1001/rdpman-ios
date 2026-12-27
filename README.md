# RdpMan for iOS / iPadOS

Windows 版 RdpMan（`F:\AI\C++\3389\rdpman`）的 iPhone / iPad 版本：SwiftUI + FreeRDP 内核。

> 本目录在 Windows 上写成，本机没有 macOS/Xcode，编译由 GitHub Actions 的 macOS 15 runner 完成（工作流 `.github/workflows/build-unsigned-ipa.yml`，源码仓库 `mlss1001/rdpman-ios`）。**已产出 FreeRDP 内核未签名 IPA**：`C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa`（Release，2.4 MB），需在 Windows 上用 Sideloadly + Apple ID 签名后安装。验证情况见 [docs/verification.md](docs/verification.md)，云端构建流程见 [docs/cloud-build.md](docs/cloud-build.md)。

## 功能对照

| Windows 版 RdpMan | iOS 版 | 状态 |
|---|---|---|
| 服务器列表：电信 IP / 网通 IP / 端口 / 帐号 / 密码 / 到期时间 / 备注 | `ServerItem`；列表显示主机、端口、帐号、线路、到期、备注 | 代码完成，已编译通过 |
| 增 / 删 / 改、拖动排序 | 添加/编辑表单、左滑编辑/删除、长按菜单、编辑模式拖动 | 代码完成 |
| 加密本地存储（AES-256-GCM + 启动密码 PBKDF2） | `RdpMan.dat` 同思路：AES-256-GCM；数据密钥在 iOS Keychain；可选启动密码 PBKDF2-SHA256(300000) | 代码完成 |
| 每秒延时/状态列 | **不做**（按需求去掉，省流量） | 符合要求 |
| 真实 RDP 连接（CredSSP/NLA、自定义端口、空密码弹凭据） | FreeRDP 3.x 内核（`RdpBridge` C 桥）；空密码在 App 内弹凭据框 | 代码完成，需在 Mac 构建内核 |
| 发送 Ctrl+Alt+Del | 快捷键栏按钮，发 Ctrl(0x1D)+Alt(0x38)+Del(0x53 扩展) 扫描码 | 代码完成 |
| 全屏 / 窗口切换 | 会话页右上角按钮切换全屏与居中窗口 | 代码完成 |
| 触控指针 / 点击 / 滚动 | 直接触摸模式 + 触控板模式；单指/双指/长按右键/滚轮 | 代码完成 |
| 软键盘、外接键盘、Win 组合键 | 隐藏 UITextField 拉软键盘；GCKeyboard 读外接键盘；Command → Win；Win+D/E/Tab、Alt+Tab、Alt+F4、Ctrl+Esc 快捷键 | 代码完成 |
| 到期时间提醒（三色、启动/关闭提醒、「我已续费」） | 颜色规则同 Windows 版；启动与进入后台时弹提醒；续费按月+1（过期从今天起算） | 代码完成 |
| 导入旧列表 SvrList.ini | 设置 → 导入旧版列表（旧文件里的加密密码无法解开，留空） | 代码完成 |
| 中文界面 | 全部中文 | — |

## 目录结构

```
app-ios/
├── README.md
├── 交接记录.MD
├── project.yml                      # XcodeGen 等价配置（可选）
├── RdpMan.xcodeproj/                # 由 scripts/gen_xcodeproj.py 生成（已附带）
├── RdpMan/
│   ├── App/RdpManApp.swift
│   ├── Models/  ServerItem.swift / AppSettings.swift / ExpireDate.swift
│   ├── Store/   CryptoBox.swift / KeychainKey.swift / ServerStore.swift / IniImport.swift
│   ├── RDP/
│   │   ├── RdpTypes.swift / RdpEngine 协议 / KeyMap.swift / MockRdpEngine.swift / FreeRDPEngine.swift
│   │   └── Bridge/  include/RdpBridge.h / RdpBridge.c   （FreeRDP C 桥，编进 XCFramework）
│   ├── Views/   RootView / ServerListView / ServerEditView / ExpireReminderView
│   │            SettingsView / MasterPasswordView / UnlockView
│   │            Session/ SessionView / SessionViewModel / RdpScreenView
│   │                     ConnectionBar(in SessionView) / HardwareKeyboard / SoftKeyboardProxy
│   └── Support/ Info.plist / RdpMan.entitlements / Assets.xcassets（含 1024 图标）
├── Frameworks/README.md             # 放 RdpBridge.xcframework（脚本生成）
├── scripts/
│   ├── build-freerdp-ios.sh         # 在 Mac 上编译 OpenSSL + FreeRDP + RdpBridge → XCFramework
│   ├── build-ios.sh                 # 未签名 IPA / development / ad-hoc / TestFlight / App Store
│   ├── gen_xcodeproj.py             # 生成 Xcode 工程（加了 Swift 文件后重跑）
│   ├── validate_project.py          # Windows 上可跑的静态校验
│   ├── test_expire_logic.py         # 到期算法口径测试（Python 复刻）
│   └── make_icon.py                 # 生成 App 图标
├── docs/
│   ├── rdp-kernel-selection.md      # RDP 内核选型调研
│   ├── distribution.md              # 不上架 App Store 怎么装（免费 ID/付费/企业/欧盟）
│   ├── build-and-sign.md            # 逐条构建/签名命令
│   └── verification.md              # 已验证 / 未验证清单
└── .github/workflows/build-unsigned-ipa.yml   # 没有 Mac 时用 GitHub Actions 出未签名 IPA
```

## 最快上手（Mac）

```bash
chmod +x scripts/*.sh
./scripts/build-ios.sh --simulator --mock       # 先验证 UI/存储/到期（模拟内核）
./scripts/build-freerdp-ios.sh                  # 编 FreeRDP 内核 → Frameworks/RdpBridge.xcframework
./scripts/build-ios.sh --method development --team <TeamID> --bundle com.you.rdpman --install <UDID>
```

没有 Mac：push 到 GitHub → Actions 运行 `build-unsigned-ipa` → 下载未签名 IPA → Windows 上用 Sideloadly 配免费 Apple ID 安装（7 天）。详见 [docs/build-and-sign.md](docs/build-and-sign.md) 与 [docs/distribution.md](docs/distribution.md)。

## 未完成 / 已知限制

- 未在真机运行验证（签名需主人自己的 Apple ID）。
- 剪贴板共享、音频重定向、磁盘驱动器重定向未接入。
- 画面刷新是 15fps 位图拷贝（CGImage），未做 Metal/硬件 H.264；关闭了 GraphicsPipeline。
- 证书指纹确认：当前自动忽略服务器证书（`IgnoreCertificate`）。
- 未做数据导出/跨设备备份（卸载 App 会丢列表，因为 Keychain 密钥随 App 删除）。
