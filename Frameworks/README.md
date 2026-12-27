# Frameworks

这里是 FreeRDP 内核构建产物 `RdpBridge.xcframework` 的存放位置（不入库，由脚本生成）：

```bash
./scripts/build-freerdp-ios.sh
```

生成后目录结构：

```
Frameworks/RdpBridge.xcframework/
  ios-arm64/RdpBridge.framework/            # 真机 arm64 静态框架（含 FreeRDP + OpenSSL + RdpBridge）
  ios-arm64_x86_64-simulator/RdpBridge.framework/   # 模拟器（若 BUILD_SIM=1）
```

没有这个目录时，`scripts/build-ios.sh` 会自动退回「模拟内核」构建（界面、列表、加密存储、到期提醒都能跑，
连接页面显示一块模拟画面），便于在拿到 FreeRDP 之前先验证其它部分。
