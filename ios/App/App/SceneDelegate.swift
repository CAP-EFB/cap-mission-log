import UIKit
import SwiftUI
import Capacitor

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }

        window = UIWindow(windowScene: windowScene)
        if ProcessInfo.processInfo.arguments.contains("-nativeShell") {
            // the native app, while it is being built (launch argument)
            AppState.shared.load()
            window?.rootViewController = UIHostingController(rootView: RootView())
        } else {
            window?.rootViewController = MainViewController()   // registers MissionLogPlugin
        }
        window?.makeKeyAndVisible()

        SceneDelegateProxy.shared.scene(scene, willConnectTo: session, options: connectionOptions)
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        AppState.shared.flush()   // a pending save is written at once
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if ProcessInfo.processInfo.arguments.contains("-nativeShell") {
            URLContexts.forEach { Incoming.open($0.url) }
            return
        }
        SceneDelegateProxy.shared.scene(scene, openURLContexts: URLContexts)
    }

    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        SceneDelegateProxy.shared.scene(scene, continue: userActivity)
    }
}
