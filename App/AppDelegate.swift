import UIKit
import GoogleSignIn
import FirebaseAuth
import FirebaseCore

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ app: UIApplication,
        open url: URL,
        options: [UIApplication.OpenURLOptionsKey: Any] = [:]
    ) -> Bool {
        Self.handleAuthenticationURL(url)
    }

    static func handleAuthenticationURL(_ url: URL) -> Bool {
        if FirebaseApp.app() != nil, Auth.auth().canHandle(url) { return true }
        return GIDSignIn.sharedInstance.handle(url)
    }
}
