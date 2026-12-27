# 未上架 App Store 时如何把 RdpMan 装到 iPhone / iPad

调研日期：2026-12-26。iOS 的「签名」必须在 Apple 的体系内完成，且**签名只能在 macOS（本机 Mac、云 Mac、Mac 版 AltServer/Sideloadly，或 GitHub Actions 等云 macOS 跑 xcodebuild）上进行**；Windows 可以用 Sideloadly 给 IPA 签名并安装，但底层是调用 Apple 的签名服务 + 本机的签名实现，安装仍需数据线或同一 Wi-Fi + Apple ID。

## 一张表看完

| 方式 | 费用 | 有效期 | 设备/数量 | 需要什么 | 适合谁 |
|------|------|--------|-----------|----------|--------|
| **免费 Apple ID（Personal Team）** 直接 Xcode 安装 | 0 | **7 天**，到期要重签 | 每 7 天最多 10 个 App ID；同时最多约 3 个自签 App | Mac + Xcode；或 Windows/Mac + Sideloadly / AltServer(AltStore Classic) | 自己临时用、开发者试用 |
| **付费 Apple Developer Program**，Development 签名直装 | **$99/年** | 1 年左右（Provisioning Profile 有效期 1 年） | 登记的设备（每种设备类型每年最多 100 台） | Mac + Xcode + 付费开发者账号 | 长期自用、给少数设备装 |
| 付费账号 **Ad-hoc 分发** | $99/年 | 1 年 | 同上，设备 UDID 必须提前登记 | Mac + Xcode archive/export | 给固定几台设备（自己/同事/家人）装 |
| 付费账号 **TestFlight** | $99/年 | 每个 build **90 天** | 内部 100 人；外部最多 10,000 人（需苹果审核外部版本） | App Store Connect 上传 build | 小范围公测 |
| **Enterprise Program**（企业内部分发） | **$299/年** | 1 年 | 不限内部员工设备 | 合法企业资质（D-U-N-S、公司证明、Apple 审核） | 公司内部 App，门槛高 |
| **欧盟替代分发**（DMA，iOS 17.5+） | 替代市场 / 公证 / Web 分发需授权，有 Core Technology Fee（超过 100 万次安装后 €0.5/次；也有 100 万次免费额度规则，以苹果最新条款为准） | 长期 | 依赖市场（如 AltStore PAL、Setapp Mobile） | EU 地区 Apple ID + 设备在欧盟；必须通过苹果公证；Web 分发需开发者授权 | 欧盟用户、开源项目 |
| 第三方「企业证书」/ 签名服务（签名兔、Signulous 等） | 年费几美元~几十美元 | 随时可能被苹果吊销 | 不限 | 淘宝/服务商 | **不推荐**，证书随时失效，有隐私与合规风险 |

## 1. 免费 Apple ID（7 天）

- 用普通 Apple ID 在 Xcode 里登录（Settings → Accounts → +），选 Personal Team，即可直接把 App 装到连接的真机；这里不需要 $99。
- 限制（苹果官方规则）：
  - 自签 App **7 天过期**，过期后必须重新安装/重签；
  - 同时最多约 3 个自签 App；
  - 每 7 天最多注册 10 个 App ID；
  - 部分能力（iCloud、推送、HealthKit 等）不可用——本 App 只用到网络、Keychain、本地存储，免费账号足够。
- 不用 Mac 也能签：
  - **Sideloadly**（Windows / macOS）：拖入未签名 `.ipa`，输入 Apple ID 和密码（密码只发给 Apple 认证服务器），点 Start 即可；自带后台守护进程定时自动重签（不重签 7 天后 App 打不开）。需要设备连接电脑，首次需在 iPhone 设置 → 通用 → VPN 与设备管理 里信任开发者证书。
  - **AltStore Classic**（Windows / macOS 的 AltServer）：在电脑上运行 AltServer，iPhone 上安装 AltStore，用 Apple ID 登录，AltStore 每 7 天在后台自动刷新（需要和 AltServer 同一 Wi-Fi 或在同一个 Apple ID 下）。AltStore 的免费版规则与上面相同（7 天、3 个 App、10 个 App ID）。
  - **Xcode**：iPhone 插到 Mac，Window → Devices，选中设备，用 Personal Team 运行；免费账号同样 7 天。
- 注意：重签时如果卸载重装，App 内加密存储（Keychain 里的数据密钥）会随 App 一起被删，**服务器列表数据会丢**——所以长期用建议用付费账号或导出备份功能（当前版本未做导出，见「未完成项」）。

## 2. 付费 Apple Developer Program（$99/年）

注册入口：Apple Developer 网站 → Program Enrollment（个人或公司）。个人账号即可，不需要公司资质。

- **Development 直装**：和免费账号一样用 Xcode Run / `devicectl` 装，但 Profile 有效期 1 年，App 数量限制基本没有。最省事。
- **Ad-hoc 分发**：
  - 在 Xcode 打开 `RdpMan.xcodeproj` → Signing & Capabilities → 选 Team，然后在开发者后台（Certificates, Identifiers & Profiles → Devices）登记需要安装的 iPhone/iPad 的 UDID（用电脑上的 Finder / Apple Configurator / `xcrun devicectl list devices` 可看）。
  - 用 `scripts/build-ios.sh --method ad-hoc --team <TeamID>` 生成导出目录，里面是 `RdpMan.ipa`。
  - 把这个 IPA 用 AirDrop/邮件/网盘发给设备，或用 Apple Configurator、Sideloadly（无需再签）安装。**Profile 一年有效**，设备 UDID 未登记装不上。
- **TestFlight**：
  - 用 `--method release-testing` 导出后上传到 App Store Connect（或直接用 Xcode Organizer → Distribute App → TestFlight）。
  - 内部测试员（最多 100 人，必须是团队成员）可立即安装；外部测试（最多 10,000 人）需要苹果对新 build 做一次简易审核。
  - 每个 build **90 天后过期**，要持续发新版。
- **App Store**：`--method app-store-connect` 导出后上传，走正常审核上架——那样就不再算「未上架」。

## 3. 企业证书（Enterprise Program）

- $299/年，仅发给合法组织（需要 D-U-N-S 编号、公司规模证明、Apple 人工审核），面向内部员工的 App，不能对外分发。个人用户基本拿不到。不建议去买第三方「企业证书」——苹果经常批量吊销，吊销后所有装了该证书的 App 立刻闪退打不开。

## 4. 欧盟的替代分发渠道（DMA）

- 自 iOS 17.4（欧盟）起，苹果开放「替代应用市场」与「Web 分发」（iOS 17.5+），仅限**欧盟地区 Apple ID 且人在欧盟**（英国不适用）：
  - 替代市场：**AltStore PAL**（欧盟可用的官方替代市场）、Setapp Mobile、Epic Games Store 等；开发者把 App 提交给市场做**公证（Notarization）**后即可上架，无需 App Store 审核。AltStore PAL 装的应用不过期，不需要电脑。
  - Web 分发：开发者先在苹果开发者账号里获得授权（需连续 2 年会员、过去一年在欧盟有一定安装量等门槛），用户从网页直接安装，App 同样需要公证。
  - 费用：欧盟有 Core Technology Fee（年安装量超过 100 万次后每次安装 €0.5；首次 100 万次安装免费或需一次性认购，具体以苹果现行条款为准）+ 正常 $99 年费。
- 不在欧盟，这条路走不通。

## 5. 没有 Mac 怎么办（给本机是 Windows 的你）

1. **GitHub Actions 的 macOS runner（免费额度）**：仓库里已带 `.github/workflows/build-unsigned-ipa.yml`，把项目 push 到 GitHub 后手动触发（Actions → build-unsigned-ipa → Run workflow），它会用 `xcodebuild` 产出未签名 IPA 作为 artifact 下载。之后在 Windows 上用 **Sideloadly** 配免费 Apple ID 安装（7 天），或者配付费账号的 development/ad-hoc 方式安装（1 年）。
2. **云 Mac**：MacinCloud、MacStadium、AWS EC2 Mac、腾讯云 macOS 实例等，远程桌面到云 Mac 上跑 Xcode / `scripts/build-ios.sh`，通过 Xcode 或 `xcrun devicectl device install app --device <UDID> <app>` 装到你插在另一台电脑上的电话（也可用 Sideloadly 在 Windows 上装）。
3. **找有 Mac 的朋友**：让对方在 Xcode 用付费/免费账号 Run 一次到你登记的设备。

## 安全提醒

- 免费/付费账号的 Apple ID 密码只应交给苹果或你信任的签名工具（Sideloadly 等会明确提示密码只用于 Apple 认证）。
- 本 App 的服务器列表用 AES-256-GCM 加密保存在 `Documents/../Library/Application Support/RdpMan/RdpMan.dat`，密钥在 iOS Keychain；**卸载 App 会连带删除密钥，数据不可恢复**。
- IPA 文件和服务器密码不要发到公开群/网盘。
