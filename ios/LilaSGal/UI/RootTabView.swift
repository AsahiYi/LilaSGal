import SwiftUI

struct RootTabView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        TabView {
            LibraryView(store: store)
                .tabItem {
                    Label("游戏库", systemImage: "books.vertical.fill")
                }

            SettingsView(store: store)
                .tabItem {
                    Label("设置", systemImage: "slider.horizontal.3")
                }
        }
        .tint(LilaSTheme.lilac)
        .lilasTabBarMinimizeOnScroll()
        .preferredColorScheme(appearanceMode.colorScheme)
    }
}
