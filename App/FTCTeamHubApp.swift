import SwiftUI

@main
@MainActor
struct FTCTeamHubApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var auth = AuthenticationViewModel()
    @AppStorage("appearance") private var appearance = Appearance.system.rawValue

    @State private var showingLaunch = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some Scene {
        WindowGroup {
            ZStack {
                ContentView()
                if showingLaunch && !ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-testing") }) {
                    WildCircuitsLaunchView().transition(.opacity).zIndex(1)
                }
            }
                .environment(auth)
                .preferredColorScheme(Appearance(rawValue: appearance)?.scheme)
                .tint(DS.Color.accent)
                .task { auth.restore() }
                .task {
                    try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 1850))
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { showingLaunch = false }
                }
                .onOpenURL { _ = AppDelegate.handleAuthenticationURL($0) }
        }
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
