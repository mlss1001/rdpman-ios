import SwiftUI

struct ExpireReminderView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    let isStartup: Bool
    @State private var selected: Set<UUID> = []
    @State private var rows: [ServerItem] = []
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(isStartup ? "启动提醒：以下服务器快要到期或已经过期。" : "关闭前提醒：以下服务器快要到期或已经过期。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(rows) { item in
                        Button {
                            toggle(item.id)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(item.id) ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.displayHost.isEmpty ? "（未填写 IP）" : item.displayHost)
                                        .foregroundStyle(.primary)
                                    Text(item.expire)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let days = ExpireDate.daysLeft(item.expire) {
                                    Text(ExpireDate.statusText(daysLeft: days))
                                        .font(.caption)
                                        .foregroundStyle(days < 0 ? Color.primary : Color.red)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("到期提醒")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("下次提示") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("我已续费") {
                        store.renew(ids: selected)
                        dismiss()
                    }
                    .disabled(selected.isEmpty)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                rows = store.expiringServers()
                selected = Set(rows.map { $0.id })
            }
        }
    }

    private func toggle(_ id: UUID) {
        if selected.contains(id) {
            selected.remove(id)
        } else {
            selected.insert(id)
        }
    }
}
