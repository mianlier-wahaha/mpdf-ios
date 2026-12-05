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
    private static var debugMode: WorkspaceMode? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-pages") { return .pages }
        if args.contains("--open-stamp") { return .stamp }
        if args.contains("--open-edit") { return .edit }
        return nil
    }

    private var debugTab: Int? {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--open-seals") { return 1 }
        if args.contains("--open-settings") { return 2 }
        return nil
    }

    /// 调试：--open-doc / --open-stamp / --open-pages 把首个文档推进首页导航栈。
    /// 注意必须走「首页 → push 工作区」这条真实路径：早前调试入口把工作区直接当导航栈根，
    /// 左上角就没有系统返回按钮，截图与真机实际表现不一致，容易误判。
    @State private var homePath: [DocumentItem] = []

    var body: some View {
        tabs
    }

    private var tabs: some View {
        TabView(selection: Binding(get: { debugTab ?? 0 }, set: { _ in })) {
            NavigationStack(path: $homePath) {
                HomeView()
                    .navigationDestination(for: DocumentItem.self) { item in
                        WorkspaceView(item: item, library: library,
                                      initialMode: Self.debugMode ?? .preview)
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
            let args = ProcessInfo.processInfo.arguments
            let wantsDoc = args.contains("--open-doc")
                || args.contains("--open-stamp")
                || args.contains("--open-pages")
                || args.contains("--open-edit")
                || args.contains("--open-export")
                || args.contains("--open-measure")
            if wantsDoc, homePath.isEmpty, let first = store.items.first {
                homePath = [first]
            }
        }
    }
}
