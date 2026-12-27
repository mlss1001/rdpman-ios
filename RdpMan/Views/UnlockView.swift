import SwiftUI

struct UnlockView: View {
    @EnvironmentObject var store: ServerStore

    @State private var password = ""
    @State private var errorText: String?
    @State private var isWorking = false

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.tint)
            Text("RdpMan 已锁定")
                .font(.title2.bold())
            Text("请输入启动密码解锁服务器列表")
                .font(.footnote)
                .foregroundStyle(.secondary)
            SecureField("启动密码", text: $password)
                .textFieldStyle(.roundedBorder)
                .onSubmit { unlock() }
                .frame(maxWidth: 320)
            if let errorText = errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button {
                unlock()
            } label: {
                if isWorking {
                    ProgressView()
                } else {
                    Text("解锁").frame(maxWidth: 200)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(password.isEmpty || isWorking)
        }
        .padding(32)
    }

    private func unlock() {
        guard !password.isEmpty else { return }
        isWorking = true
        errorText = nil
        let attempt = password
        DispatchQueue.main.async {
            do {
                try store.unlock(password: attempt)
                password = ""
            } catch {
                errorText = (error as? LocalizedError)?.errorDescription ?? "解锁失败"
            }
            isWorking = false
        }
    }
}
