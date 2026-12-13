import SwiftUI

struct RootTabView: View {
    @ObservedObject var store: GameLibraryStore
    @AppStorage("lilas.appearanceMode") private var appearanceRaw: String = AppearanceMode.system.rawValue

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        // [Codex 2026-12-14] 设置已移至首页，移除旧 TabView 示例。
        LibraryView(store: store)
        .tint(LilaSTheme.lilac)
        .preferredColorScheme(appearanceMode.colorScheme)
    }
}
