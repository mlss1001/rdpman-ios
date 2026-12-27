import SwiftUI

struct SessionRequest: Identifiable {
    let id = UUID()
    let server: ServerItem
    let password: String
}

struct RootView: View {
    @EnvironmentObject var store: ServerStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var activeSession: SessionRequest?
    @State private var showSettings = false
    @State private var showReminder = false
    @State private var reminderOnStartup = true
    @State private var didCheckStartup = false

    var body: some View {
        Group {
            if store.isLocked {
                UnlockView()
            } else {
                ServerListView(
                    onConnect: { server, password in
                        activeSession = SessionRequest(server: server, password: password)
                    },
                    onOpenSettings: { showSettings = true }
                )
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
        .sheet(isPresented: $showReminder) {
            ExpireReminderView(isStartup: reminderOnStartup)
        }
        .fullScreenCover(item: $activeSession) { request in
            SessionView(request: request)
        }
        .onAppear {
            checkStartupReminder()
        }
        .onChange(of: scenePhase) { phase in
            handleScenePhase(phase)
        }
    }

    private func checkStartupReminder() {
        guard !didCheckStartup else { return }
        didCheckStartup = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            guard !store.isLocked else { return }
            if !store.expiringServers().isEmpty {
                reminderOnStartup = true
                showReminder = true
            }
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            store.saveToDisk()
            if !store.isLocked && !store.expiringServers().isEmpty {
                reminderOnStartup = false
                showReminder = true
            }
        case .active:
            if !didCheckStartup { checkStartupReminder() }
        default:
            break
        }
    }
}
