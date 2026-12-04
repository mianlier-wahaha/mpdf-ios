import SwiftUI

@main
struct mPDFApp: App {
    @StateObject private var library = SealLibrary()
    @StateObject private var store = DocumentStore()
    @AppStorage("appearance") private var appearanceRaw = AppearanceMode.dark.rawValue

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(store)
                .tint(Theme.accent)
                .preferredColorScheme(AppearanceMode(rawValue: appearanceRaw)?.colorScheme)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: SealLibrary
    @EnvironmentObject private var store: DocumentStore

    /// 调试：--open-pages / --open-stamp 直接进第一个文档的对应分段（仅用于截图核对）
    private var debugMode: WorkspaceMode? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-pages") { return .pages }
        if args.contains("--open-stamp") { return .stamp }
        return nil
    }

    private var debugTab: Int? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-seals") { return 1 }
        if args.contains("--open-settings") { return 2 }
        return nil
    }

    /// 调试：--open-doc 直接把第一个文档推进首页的导航栈（保留底部 TabView，用于核对遮挡）
    @State private var homePath: [DocumentItem] = []

    var body: some View {
        if let mode = debugMode, let first = store.items.first {
            NavigationStack {
                WorkspaceView(item: first, library: library, initialMode: mode)
            }
        } else {
            tabs
        }
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { debugTab ?? 0 }, set: { _ in })) {
            NavigationStack(path: $homePath) {
                HomeView()
                    .navigationDestination(for: DocumentItem.self) { item in
                        WorkspaceView(item: item, library: library)
                    }
            }
            .tabItem { Label("文档", systemImage: "doc.text") }
            .tag(0)

            NavigationStack {
                SealLibraryView()
            }
            .tabItem { Label("印章库", systemImage: "seal") }
            .tag(1)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(2)
        }
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("--open-doc"),
               homePath.isEmpty, let first = store.items.first {
                homePath = [first]
            }
        }
    }
}
