import SwiftUI

struct ContentView: View {
    @State private var ttsManager = TTSPlaybackManager.shared
    @State private var settings = ReaderSettings.shared

    var body: some View {
        TabView {
            BookshelfView()
                .tabItem {
                    Label("书架", systemImage: "book.closed.fill")
                }

            DiscoverView()
                .tabItem {
                    Label("发现", systemImage: "safari.fill")
                }

            ReadingStatsView()
                .tabItem {
                    Label("统计", systemImage: "chart.bar.fill")
                }

            SettingsView()
                .tabItem {
                    Label("我的", systemImage: "person.circle.fill")
                }
        }
        .tint(.orange)
        .overlay(alignment: .bottom) {
            if ttsManager.isActive {
                TTSPlayerOverlay(ttsManager: ttsManager, settings: settings)
                    .padding(.bottom, 54)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }
}
