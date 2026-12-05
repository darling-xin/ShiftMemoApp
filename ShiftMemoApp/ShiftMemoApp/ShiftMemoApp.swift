import SwiftUI
import SwiftData
import UIKit
import UserNotifications

/// 让 App 在前台时也能弹出订阅/倒计时通知横幅
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

@main
struct ShiftMemoApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let modelContainer: ModelContainer

    init() {
        do {
            let schema = Schema([
                ShiftEntry.self,
                WeeklyImportBatch.self,
                MediaMemoItem.self,
                SubscriptionItem.self,
                CountdownEvent.self,
                WishBuyItem.self,
                PlaceToVisit.self,
                PlaceActivity.self
            ])
            let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
            let container = try ModelContainer(for: schema, configurations: [config])
            SampleDataSeeder.seedIfNeeded(context: container.mainContext)
            self.modelContainer = container
        } catch {
            fatalError("无法初始化 SwiftData 容器: \(error)")
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(modelContainer)
    }
}
