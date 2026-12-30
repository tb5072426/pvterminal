import UIKit
import UserNotifications

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        GwConfig.registerDefaults()
        print("PVBUILD-MARKER-v11-DIAGNOSTIC-LONG-STRING-CHECK")
        UNUserNotificationCenter.current().delegate = GwLocalNotifier.shared
        GwLocalNotifier.shared.requestAuth()
        return true
    }

    func application(_ application: UIApplication,
                     configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        return UISceneConfiguration(name: "Default Configuration", sessionRole: connectingSceneSession.role)
    }
}
