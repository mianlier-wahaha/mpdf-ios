import SwiftUI

@main
struct mPDFApp: App {
    @StateObject private var library = SealLibrary()
    @StateObject private var store = DocumentStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(store)
                .tint(.accentColor)
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var library: SealLibrary
    @EnvironmentObject private var store: DocumentStore

    var body: some View {
        TabView {
            NavigationStack {
                HomeView()
            }
            .tabItem { Label("文档", systemImage: "doc.text") }

            NavigationStack {
                SealLibraryView()
            }
            .tabItem { Label("印章库", systemImage: "seal") }
        }
    }
}
