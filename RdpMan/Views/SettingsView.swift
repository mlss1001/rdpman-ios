import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    @State private var settings = AppSettings()
    @State private var didLoad = false
    @State private var showPasswordSheet = false
    @State private var showFileImporter = false
    @State private var importMessage: String?

    static let presets: [(Int, Int)] = [(1024, 768), (1280, 720), (1366, 768), (1920, 1080)]

    var body: some View {
        NavigationStack {
            Form {
                Section("连接") {
                    Picker("默认线路", selection: $settings.useWAN) {
                        Text("电信").tag(false)
                        Text("网通").tag(true)
                    }
                    Picker("远程分辨率", selection: $settings.resolutionMode) {
                        ForEach(ResolutionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    if settings.resolutionMode == .fixed {
                        Stepper("宽度 \(settings.width)", value: $settings.width, in: 800...2560, step: 2)
                        Stepper("高度 \(settings.height)", value: $settings.height, in: 600...1600, step: 2)
                        HStack {
                            ForEach(SettingsView.presets.indices, id: \.self) { index in
                                let preset = SettingsView.presets[index]
                                Button("\(preset.0)×\(preset.1)") {
                                    settings.width = preset.0
                                    settings.height = preset.1
                                }
                                .font(.caption)
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    Toggle("断线后自动重连", isOn: $settings.autoReconnect)
                    Toggle("Win 组合键送到远程", isOn: $settings.sendWinKeys)
                }

                Section("会话界面") {
                    Toggle("全屏时固定显示连接栏", isOn: $settings.pinConnectionBar)
                    Toggle("默认使用触控板模式", isOn: $settings.touchpadMode)
                }

                Section("安全") {
                    HStack {
                        Text("启动密码")
                        Spacer()
                        Text(store.keyMode == .password ? "已设置" : "未设置（Keychain 免密）")
                            .foregroundStyle(.secondary)
                    }
                    Button("设置 / 修改启动密码") {
                        showPasswordSheet = true
                    }
                    if store.keyMode == .password {
                        Button("立即锁定") {
                            store.lock()
                            dismiss()
                        }
                    }
                }

                Section("数据") {
                    Button("导入旧版列表 (SvrList.ini)") {
                        showFileImporter = true
                    }
                    if let message = importMessage {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("所有数据加密保存在本机（AES-256-GCM），不会上传。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("关于") {
                    LabeledContent("版本", value: "1.0")
                    LabeledContent("RDP 内核", value: RdpEngineFactory.engineName)
                    Text("界面与功能对照 Windows 版 RdpMan：服务器列表增删改、加密存储、到期提醒、真实 RDP 连接。不做每秒延时探测。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        var s = settings
                        s.width = min(max(s.width, 800), 2560)
                        s.height = min(max(s.height, 600), 1600)
                        store.updateSettings(s)
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showPasswordSheet) {
                MasterPasswordView()
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [UTType.data, UTType.plainText]) { result in
                handleImport(result)
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                settings = store.settings
            }
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            let items = IniImport.parse(fileURL: url)
            if items.isEmpty {
                importMessage = "没有从文件中读到服务器记录"
            } else {
                let count = store.importIni(items: items)
                importMessage = "已导入 \(count) 台服务器（旧文件里的加密密码无法解开，已留空）"
            }
        case .failure(let error):
            importMessage = "导入失败：\(error.localizedDescription)"
        }
    }
}
