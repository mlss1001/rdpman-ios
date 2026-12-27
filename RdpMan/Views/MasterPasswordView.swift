import SwiftUI

struct MasterPasswordView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.dismiss) private var dismiss

    @State private var oldPassword = ""
    @State private var newPassword = ""
    @State private var confirmPassword = ""
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if store.keyMode == .password {
                        SecureField("旧密码", text: $oldPassword)
                    }
                    SecureField("新密码（留空 = 取消启动密码）", text: $newPassword)
                    SecureField("确认新密码", text: $confirmPassword)
                } header: {
                    Text("修改启动密码")
                } footer: {
                    Text("启动密码只用于派生加密密钥，不会保存密码本身；忘了密码数据无法解开。取消启动密码后改回本机 Keychain 免密。")
                }
                if let message = message {
                    Section {
                        Text(message).foregroundStyle(isError ? Color.red : Color.secondary).font(.footnote)
                    }
                }
                Section {
                    Button("保存") { save() }
                }
            }
            .navigationTitle("启动密码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }

    private func save() {
        if newPassword != confirmPassword {
            isError = true
            message = "两次输入的新密码不一致"
            return
        }
        if store.keyMode == .password && oldPassword.isEmpty {
            isError = true
            message = "请输入旧密码"
            return
        }
        do {
            if store.keyMode == .password {
                try store.changeMasterPassword(oldPassword: oldPassword, newPassword: newPassword)
            } else {
                try store.setMasterPassword(newPassword)
            }
            isError = false
            message = newPassword.isEmpty ? "已取消启动密码" : "启动密码已保存"
            oldPassword = ""
            newPassword = ""
            confirmPassword = ""
            dismiss()
        } catch {
            isError = true
            message = (error as? LocalizedError)?.errorDescription ?? "保存失败"
        }
    }
}
