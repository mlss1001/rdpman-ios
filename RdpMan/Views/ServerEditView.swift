import SwiftUI

struct ServerEditView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    @State private var item: ServerItem
    @State private var portText: String
    @State private var showPassword = false
    @State private var validationMessage: String?
    let isNew: Bool

    init(item: ServerItem, isNew: Bool) {
        _item = State(initialValue: item)
        _portText = State(initialValue: String(item.port))
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("服务器") {
                    TextField("电信 IP", text: $item.dxIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("网通 IP（可选）", text: $item.wtIP)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Text("端口")
                        Spacer()
                        TextField("3389", text: $portText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                    }
                }

                Section("登录") {
                    TextField("帐号", text: $item.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        if showPassword {
                            TextField("密码", text: $item.password)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField("密码", text: $item.password)
                        }
                        Button(showPassword ? "隐藏" : "明文") {
                            showPassword.toggle()
                        }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                    }
                }

                Section("到期时间") {
                    TextField("yyyy-MM-dd", text: $item.expire)
                        .keyboardType(.numbersAndPunctuation)
                        .autocorrectionDisabled()
                    HStack {
                        Button("下月今天减一天") {
                            item.expire = ExpireDate.nextMonthExpire()
                        }
                        .font(.footnote)
                        Spacer()
                        Button("+1 个月") {
                            item.expire = ExpireDate.renew(base: item.expire)
                        }
                        .font(.footnote)
                    }
                    if let days = ExpireDate.daysLeft(item.expire) {
                        Text(ExpireDate.statusText(daysLeft: days))
                            .font(.footnote)
                            .foregroundStyle(days <= 3 ? Color.red : (days < 0 ? Color.primary : Color.green))
                    } else if !item.expire.isEmpty {
                        Text("日期格式无法识别（支持 2026-10-23 / 2026/10/23 / 2026年10月23日 / 20261023）")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                }

                Section("备注") {
                    TextField("备注", text: $item.note, axis: .vertical)
                        .lineLimit(1...4)
                }

                if let message = validationMessage {
                    Section {
                        Text(message).foregroundStyle(.red).font(.footnote)
                    }
                }
            }
            .navigationTitle(isNew ? "添加服务器" : "编辑服务器")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                }
            }
        }
    }

    private func save() {
        item.dxIP = item.dxIP.trimmingCharacters(in: .whitespaces)
        item.wtIP = item.wtIP.trimmingCharacters(in: .whitespaces)
        guard item.hasHost else {
            validationMessage = "请至少填写电信 IP 或网通 IP"
            return
        }
        let portValue = Int(portText.trimmingCharacters(in: .whitespaces)) ?? 0
        guard portValue >= 1 && portValue <= 65535 else {
            validationMessage = "端口必须在 1 ~ 65535 之间"
            return
        }
        item.port = portValue
        if isNew {
            store.add(item)
        } else {
            store.update(item)
        }
        dismiss()
    }
}
