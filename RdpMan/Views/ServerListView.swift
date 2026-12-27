import SwiftUI

struct ServerListView: View {
    @EnvironmentObject var store: ServerStore

    let onConnect: (ServerItem, String) -> Void
    let onOpenSettings: () -> Void

    @State private var editingItem: ServerItem?
    @State private var showAddSheet = false
    @State private var pendingServer: ServerItem?
    @State private var promptPassword = ""
    @State private var showCredentialPrompt = false

    var body: some View {
        NavigationStack {
            List {
                if store.servers.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("还没有服务器")
                                .font(.headline)
                            Text("点右上角 + 添加服务器。轻点一行即可连接；左滑可编辑或删除。")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                    }
                } else {
                    ForEach(store.servers) { item in
                        ServerRow(item: item, useWAN: store.settings.useWAN)
                            .contentShape(Rectangle())
                            .onTapGesture { requestConnect(item) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    store.delete(ids: [item.id])
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    editingItem = item
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                .tint(.blue)
                            }
                            .contextMenu {
                                Button {
                                    requestConnect(item)
                                } label: {
                                    Label("连接", systemImage: "play.circle")
                                }
                                Button {
                                    editingItem = item
                                } label: {
                                    Label("编辑", systemImage: "pencil")
                                }
                                Button(role: .destructive) {
                                    store.delete(ids: [item.id])
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                    }
                    .onMove { source, destination in
                        store.move(from: source, to: destination)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("RdpMan")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    EditButton()
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showAddSheet = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加服务器")
                    Button {
                        onOpenSettings()
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置")
                }
            }
            .sheet(isPresented: $showAddSheet) {
                ServerEditView(item: ServerItem(expire: ExpireDate.nextMonthExpire()), isNew: true)
            }
            .sheet(item: $editingItem) { item in
                ServerEditView(item: item, isNew: false)
            }
            .alert("需要密码", isPresented: $showCredentialPrompt) {
                SecureField("远程登录密码", text: $promptPassword)
                Button("连接") {
                    if let server = pendingServer {
                        let pwd = promptPassword
                        pendingServer = nil
                        promptPassword = ""
                        onConnect(server, pwd)
                    }
                }
                Button("取消", role: .cancel) {
                    pendingServer = nil
                    promptPassword = ""
                }
            } message: {
                Text("\(pendingServer?.displayHost ?? "") 没有保存密码。请输入远程登录密码（留空则尝试空密码登录）。")
            }
        }
    }

    private func requestConnect(_ item: ServerItem) {
        guard item.hasHost else { return }
        if item.password.isEmpty {
            pendingServer = item
            promptPassword = ""
            showCredentialPrompt = true
        } else {
            onConnect(item, item.password)
        }
    }
}

struct ServerRow: View {
    let item: ServerItem
    let useWAN: Bool
    var today: Date = Date()

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "desktopcomputer")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayHost.isEmpty ? "（未填写 IP）" : item.displayHost)
                    .font(.headline)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if !item.note.isEmpty {
                    Text(item.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.expire.isEmpty ? "未设到期" : item.expire)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(expireColor)
                if let days = ExpireDate.daysLeft(item.expire, today: today) {
                    Text(ExpireDate.statusText(daysLeft: days))
                        .font(.caption2)
                        .foregroundStyle(expireColor)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        var parts: [String] = ["端口 \(item.normalizedPort)"]
        if !item.username.isEmpty { parts.append("帐号 \(item.username)") }
        parts.append(useWAN ? "线路 网通" : "线路 电信")
        return parts.joined(separator: " · ")
    }

    private var expireColor: Color {
        guard let days = ExpireDate.daysLeft(item.expire, today: today) else {
            return .secondary
        }
        switch ExpireDate.level(daysLeft: days) {
        case .expired: return .primary
        case .soon: return .red
        case .ok: return .green
        }
    }
}
