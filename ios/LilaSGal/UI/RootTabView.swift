import SwiftUI

struct RootTabView: View {
    @ObservedObject var store: GameLibraryStore

    var body: some View {
        TabView {
            LibraryView(store: store)
                .tabItem {
                    Label("游戏库", systemImage: "square.grid.2x2.fill")
                }

            SettingsView(store: store)
                .tabItem {
                    Label("设置", systemImage: "gearshape.fill")
                }
        }
    }
}
