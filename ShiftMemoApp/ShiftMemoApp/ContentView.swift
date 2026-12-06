import SwiftUI

/// 应用根视图：四标签结构（首页 / 排班 / 订阅倒数 / 心愿清单）
public struct ContentView: View {
    private enum AppTab: Hashable {
        case home
        case shifts
        case subscriptions
        case wishlist
    }

    @State private var themeManager = ThemeManager.shared
    @State private var selectedTab: AppTab = .home
    @State private var shiftSelectedDate: Date = Calendar.mondayFirst.startOfDay(for: .now)

    public init() {}

    public var body: some View {
        let baseTabView = TabView(selection: $selectedTab) {
            HomeDashboardView { targetDate in
                shiftSelectedDate = targetDate
                selectedTab = .shifts
            }
            .tabItem {
                Label("首页", systemImage: "house")
            }
            .tag(AppTab.home)

            TodayShiftsView(selectedDate: $shiftSelectedDate)
                .tabItem {
                    Label("排班", systemImage: "calendar")
                }
                .tag(AppTab.shifts)

            SubscriptionAndCountdownView()
                .tabItem {
                    Label("订阅倒数", systemImage: "square.grid.2x2")
                }
                .tag(AppTab.subscriptions)

            WishlistHubView()
                .tabItem {
                    Label("心愿清单", systemImage: "bookmark")
                }
                .tag(AppTab.wishlist)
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
