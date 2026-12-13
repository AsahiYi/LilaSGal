// [Codex 2026-12-14] 独立测试宿主，避免将测试资源编入 IPA。
import SwiftUI
@main struct Host: App { var body: some Scene { WindowGroup { Text("Harness") } } }
