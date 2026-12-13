import SwiftUI
import BenterCore

@main
struct BenterApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(.dark)
                .tint(.white)
                #if os(macOS)
                .frame(minWidth: 460, idealWidth: 560, minHeight: 700, idealHeight: 900)
                #endif
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                store.flush()
                if phase == .background, UserDefaults.standard.bool(forKey: "autoBackup") {
                    Task { try? await store.backUp() }
                }
            }
        }
        #if os(macOS)
        .defaultSize(width: 560, height: 900)
        #endif
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        ZStack {
            if store.state.onboarded {
                MainTabs()
            } else {
                OnboardingView()
            }
        }
        .overlay(alignment: .top) { ToastView(text: store.toast) }
        .animation(.easeOut(duration: 0.25), value: store.state.onboarded)
        .animation(.easeOut(duration: 0.2), value: store.toast)
    }
}

struct MainTabs: View {
    @State private var tab = ["bets": 1, "model": 2, "guide": 3][Demo.screen ?? ""] ?? 0

    var body: some View {
        TabView(selection: $tab) {
            RacesView().tabItem { Label("Races", systemImage: "flag.checkered") }.tag(0)
            BetsView().tabItem { Label("Bets", systemImage: "list.bullet.rectangle") }.tag(1)
            ModelView().tabItem { Label("Model", systemImage: "slider.horizontal.3") }.tag(2)
            GuideView().tabItem { Label("Guide", systemImage: "book") }.tag(3)
        }
        #if os(iOS)
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Color.black.opacity(0.85), for: .tabBar)
        #endif
    }
}

struct ToastView: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Capsule().fill(Color(white: 0.12)))
                .overlay(Capsule().strokeBorder(Palette.hairline))
                .padding(.top, 8)
                .padding(.horizontal, 20)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityAddTraits(.isStaticText)
        }
    }
}
