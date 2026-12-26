import Flutter
import UIKit

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: options)
    Phone.shared.open(options.urlContexts.map(\.url))
  }

  override func scene(_ scene: UIScene, openURLContexts contexts: Set<UIOpenURLContext>) {
    super.scene(scene, openURLContexts: contexts)
    Phone.shared.open(contexts.map(\.url))
  }

  override func sceneDidEnterBackground(_ scene: UIScene) {
    Phone.shared.hidden(true)
    super.sceneDidEnterBackground(scene)
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    super.sceneWillEnterForeground(scene)
    Phone.shared.hidden(false)
  }
}
