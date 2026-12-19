import UIKit
import Flutter

class SceneDelegate: UIResponder, UIWindowSceneDelegate {
	var window: UIWindow?

	func scene(_ scene: UIScene,
			   willConnectTo session: UISceneSession,
			   options connectionOptions: UIScene.ConnectionOptions) {
		guard let windowScene = scene as? UIWindowScene else { return }

		// Reuse the shared Flutter engine created in AppDelegate
		let appDelegate = UIApplication.shared.delegate as? AppDelegate

		if let engine = appDelegate?.flutterEngine {
			let flutterViewController = FlutterViewController(engine: engine, nibName: nil, bundle: nil)
			let window = UIWindow(windowScene: windowScene)
			window.rootViewController = flutterViewController
			self.window = window
			window.makeKeyAndVisible()
		} else {
			// Fallback: create a FlutterViewController without a shared engine
			let flutterViewController = FlutterViewController()
			let window = UIWindow(windowScene: windowScene)
			window.rootViewController = flutterViewController
			self.window = window
			window.makeKeyAndVisible()
		}
	}
}
