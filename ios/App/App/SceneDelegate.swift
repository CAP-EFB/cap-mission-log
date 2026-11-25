import UIKit
import SwiftUI

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        window = UIWindow(windowScene: windowScene)
        AppState.shared.load()
        window?.rootViewController = UIHostingController(rootView: RootView())
        window?.makeKeyAndVisible()
        // logs kept by the app before it was native, picked up once
        WebMigration.runIfNeeded { state in
            if let state, (try? MissionStore.shared.load()) == nil { WebMigration.adopt(state) }
            Terms.gateIfNeeded()
        }
        connectionOptions.urlContexts.forEach { Incoming.open($0.url) }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        AppState.shared.flush()   // a pending save is written at once
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        URLContexts.forEach { Incoming.open($0.url) }
    }
}
