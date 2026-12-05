import SwiftUI

/// 应用根视图：采用 Apple HIG 四标签结构（排班 / 订阅倒数 / 心愿清单 / 导入与我）
public struct ContentView: View {
    @State private var themeManager = ThemeManager.shared

    public init() {}

    public var body: some View {
        let baseTabView = TabView {
            TodayShiftsView()
                .tabItem {
                    Label("排班", systemImage: "calendar")
                }

            SubscriptionAndCountdownView()
                .tabItem {
                    Label("订阅倒数", systemImage: "square.grid.2x2")
                }

            WishlistHubView()
                .tabItem {
                    Label("心愿清单", systemImage: "bookmark")
                }

            NavigationStack {
                ScheduleImportView()
            }
            .tabItem {
                Label("导入与我", systemImage: "tray.and.arrow.down")
            }
        }
        .tint(AppTheme.accent)
        .preferredColorScheme(themeManager.appearance.colorScheme)

        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            baseTabView.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            baseTabView
        }
        #else
        baseTabView
        #endif
    }
}
