# 没有 Mac 时怎么拿到 IPA（云端 macOS 编译）

本机（Windows）没有 Xcode，**无法在本机编译 IPA**。能产出 IPA 的现实路径只有「把源码送到一台 macOS 上跑 xcodebuild」：

| 路线 | 需要主人提供 | 能否自动拿到 IPA |
|------|--------------|------------------|
| **A. GitHub Actions（推荐）** | 一个 GitHub 账号的 Personal Access Token（见下） | 能：`scripts/build_ipa_via_github.py` 一次跑完「建仓库→推送→触发 macOS runner→下载 artifact→复制到 `C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa`」 |
| B. 云 Mac（MacinCloud / MacStadium / AWS EC2 Mac） | 云 Mac 的 SSH/远程桌面 | 能：在云 Mac 上跑 `scripts/build-ios.sh --unsigned`，再把 IPA 传回 |
| C. 有 Mac 的朋友 | 对方用 Xcode 打开工程 Run 一次 | 能（对方导出 IPA 后传回） |
| D. 任何不登录的公共 macOS CI | 不存在可靠的免费匿名 macOS runner | 不能 |

> 说明：即使得到的是**未签名 IPA**，也还要在 Windows 上用 Sideloadly + 免费 Apple ID 签名才能装到 iPhone（7 天有效），或用付费账号的 development/ad-hoc 证书。签名这一步不需要 Mac。要直接装到真机并长期用，最终仍需要 Apple ID（免费即可）或开发者账号。

## 路线 A：GitHub Actions（只差一个 Token）

### 需要主人做什么

1. 有一个 GitHub 账号（没有的话到 https://github.com/signup 注册，免费）。
2. 生成一个 **Fine-grained Personal Access Token**（https://github.com/settings/personal-access-tokens/new）：
   - Token name: `rdpman-ios-build`
   - Expiration: 30 天（或按需）
   - Repository access: **All repositories**（新建的仓库才会被自动包含；或者先手建一个 `rdpman-ios` 仓库再只选它）
   - Repository permissions：
     - **Contents: Read and write**
     - **Actions: Read and write**
     - **Workflows: Read and write**
     - **Variables: Read and write**（可选，用于切换是否编 FreeRDP）
     - （Metadata: Read-only 会自动勾选）
   - 或者用 classic token（https://github.com/settings/tokens/new）：勾 `repo`、`workflow`。
3. 把 Token 通过 Capy 的密钥输入框/环境变量提供（**不要贴在聊天正文里**，用 `environment_request_variables` 填 `GITHUB_TOKEN`）。

### 我这边一条命令跑完

```bash
cd F:\AI\C++\3389\app-ios
set GITHUB_TOKEN=<token>
py -3 scripts\build_ipa_via_github.py --mock      # 第一轮：确认 Swift 能编译（模拟内核，几分钟）
py -3 scripts\build_ipa_via_github.py --freerdp   # 第二轮：连 FreeRDP 3.9 一起编（真实 RDP 连接）
```

- 脚本会：建仓库（默认 **public**——macOS runner 在公开仓库免费不限分钟；加 `--private` 则私有，macOS 分钟数按 10 倍计费、免费额度约 200 分钟/月）→ 推送 `app-ios` → 触发 `.github/workflows/build-unsigned-ipa.yml` → 等结果 → 失败时打印 xcodebuild 日志尾部 → 成功时把 `RdpMan-1.0-unsigned.ipa` 复制为 `C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa`。
- 第一次构建可能暴露 Swift / FreeRDP 桥的编译错误（此前从未编译过），看到日志后我会改代码再跑，直到通过。

### 实际跑通后的流水线（2026-12-27）

实际仓库：`mlss1001/rdpman-ios`（public）。工作流 `.github/workflows/build-unsigned-ipa.yml` 拆成 4 个串行 job：

| job | 做什么 | 产物（artifact） |
|-----|--------|------------------|
| `openssl` | 用 codeload tarball 下载 FreeRDP 3.9.0 / OpenSSL 3.0.15 源码，`STAGE_ONLY=openssl` 交叉编译 OpenSSL | `rdpman-openssl-ios` |
| `freerdp-config` | 下载上一步 artifact，`STAGE_ONLY=freerdp RDPMAN_CONFIG_ONLY=1` 只做 cmake 配置（Xcode 生成器） | `rdpman-freerdp-deps` |
| `freerdp` | 下载依赖目录，`RDPMAN_SKIP_CONFIGURE=1` 续编 FreeRDP + 编 `RdpBridge.c` + 打包 `RdpBridge.xcframework` | `RdpBridge-xcframework` |
| `app` | 下载 XCFramework，`CONFIGURATION=Release ./scripts/build-ios.sh --unsigned` | `RdpMan-unsigned-ipa` |

关键约束/踩坑：

1. **每个 job 约 15 分钟会被 GitHub 硬取消**（即使写了 `timeout-minutes: 20`），被取消的 job 日志为 404。所以把「OpenSSL + FreeRDP + 桥 + App」拆成上面的 4 个短 job（正常各 1~2 分钟），依赖目录用 artifact 在 job 之间传递；
2. **`git clone` 曾在 runner 上挂住**，改为 `curl --max-time 420` 拉 codeload tarball（`scripts/build-freerdp-ios.sh` 的 `fetch_src`），失败会快速报错；
3. `actions/upload-artifact` 不接受带 `..` 的路径，依赖目录放在 `${{ github.workspace }}/deps`（同一仓库下各 job 绝对路径一致，Xcode 工程里的路径才能续用）；
4. 全流程跑通的运行：run `52114631998`（4 个 job 全部 success），产出约 3.3 MB 的 FreeRDP 内核未签名 IPA。

### 拿到未签名 IPA 之后（Windows 上装到 iPhone）

1. 安装 Sideloadly（https://sideloadly.io），iPhone 连电脑。
2. Sideloadly 里拖入 `C:\Users\Administrator\Desktop\APP\rdpman-ios.ipa`，输入你的 Apple ID（免费即可），Start；按提示做双重认证。
3. iPhone：设置 → 通用 → VPN 与设备管理 → 信任你的证书，然后打开 RdpMan。
4. 免费 Apple ID 的 App **7 天后过期**：到期前再用 Sideloadly 点一次 Start（Sideloadly 的后台守护会自动续签）。
5. 想长期用（1 年）：注册 Apple Developer Program（$99/年），把设备 UDID 登记后用 development/ad-hoc 证书签名（`scripts/build-ios.sh --method ad-hoc --team ...`）。

## 路线 B：如果主人有云 Mac / Mac 机器

```bash
# 把 app-ios 目录拷到 Mac 上（或通过 Git 拉取）
cd ~/work/app-ios && chmod +x scripts/*.sh
./scripts/build-ios.sh --unsigned           # 未签名 IPA → dist/RdpMan-1.0-unsigned.ipa
RDPMAN_DEPS_DIR="$HOME/rdpman-ios-deps" ./scripts/build-freerdp-ios.sh
./scripts/build-ios.sh --method development --team <TeamID> --bundle com.yourname.rdpman --install <UDID>
```

把 `dist/RdpMan-1.0-unsigned.ipa` 传回 Windows 后同样走 Sideloadly；或用 Mac 直接 Xcode Run。
