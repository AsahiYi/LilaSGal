import SwiftUI

struct RootTabView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        // [Codex 2026-12-13] 将设置移至专辑右上方，底部空间让给选盘条。旧双标签入口保留。
        /*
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
        */
        LibraryView(store: store)
        .tint(LilaSTheme.lilac)
        .preferredColorScheme(appearanceMode.colorScheme)
    }
}
