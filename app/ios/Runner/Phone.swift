import Flutter
import Network
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// What `PhoneDevice` (lib/platform.dart) asks from the iPhone. The names are those of MainActivity.kt.
final class Phone: NSObject {
  static let shared = Phone()

  private var channel: FlutterMethodChannel?
  private var textures: FlutterTextureRegistry?
  private var texture: PlateTexture?

  /// Who waits for the choice of a file.
  private var pending: FlutterResult?

  /// What was opened or touched before Dart listened.
  private var early: [(String, Any?)] = []
  private var listening = false

  private let worker = DispatchQueue(label: "slicer.files")
  private let network = NWPathMonitor()
  private var count = 0
  private var task = UIBackgroundTaskIdentifier.invalid

  private let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
  private var copies: URL { caches.appendingPathComponent("opened") }

  func start(_ registrar: FlutterPluginRegistrar) {
    try? FileManager.default.removeItem(at: copies)
    network.start(queue: worker)
    UNUserNotificationCenter.current().delegate = self
    textures = registrar.textures()
    channel = FlutterMethodChannel(name: "slicer/device", binaryMessenger: registrar.messenger())
    channel!.setMethodCallHandler { [unowned self] call, result in
      handle(call.method, call.arguments as? [String: Any] ?? [:], result)
    }
  }

  private func handle(_ method: String, _ given: [String: Any], _ result: @escaping FlutterResult) {
    switch method {
    case "folders":
      do {
        let data = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        result(["library": Engine.library, "data": data.path, "cache": caches.path])
      } catch {
        result(failed(error))
      }
      listening = true
      for (method, arguments) in early { channel?.invokeMethod(method, arguments: arguments) }
      early = []
    case "pick":
      if given["type"] as? String == "image/*" { return pickPictures(result) }
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
      picker.allowsMultipleSelection = true
      ask(picker, result)
    case "save":
      copy(given, result) { [self] file in ask(UIDocumentPickerViewController(forExporting: [file], asCopy: true), result) }
    case "share":
      copy(given, result) { [self] file in
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        if let view = top?.view {
          sheet.popoverPresentationController?.sourceView = view
          sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        }
        top?.present(sheet, animated: true)
        result(nil)
      }
    case "texture.create":
      texture?.release()
      texture = PlateTexture(textures: textures!, engine: given["engine"] as! Int, width: given["width"] as! Int, height: given["height"] as! Int)
      result(texture?.id)
    case "texture.resize":
      texture?.resize(width: given["width"] as! Int, height: given["height"] as! Int)
      result(nil)
    case "texture.release":
      texture?.release()
      texture = nil
      result(nil)
    case "working":
      let going = given["percent"] as? Int != nil, title = given["title"] as? String ?? ""
      if going {
        allowNotifications {}
        stayAwake()
      } else {
        if !title.isEmpty, UIApplication.shared.applicationState != .active { notify(title, "") }
        rest()
      }
      result(nil)
    // The iPhone stops an app that nobody sees: nothing can be followed from there.
    case "follow": result(false)
    case "unfollow": result(nil)
    case "alert":
      allowNotifications { [self] in notify(given["title"] as? String ?? "", given["text"] as? String ?? "") }
      result(nil)
    case "browse":
      guard let address = URL(string: given["address"] as? String ?? "") else { return result(FlutterError(code: "failed", message: nil, details: nil)) }
      UIApplication.shared.open(address) { done in result(done ? nil : FlutterError(code: "failed", message: nil, details: nil)) }
    case "troubles":
      var system = utsname()
      uname(&system)
      let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
      result([
        "phone": model, "system": "iOS \(UIDevice.current.systemVersion)", "chip": "Apple",
        "memory": Int(ProcessInfo.processInfo.physicalMemory >> 20), "stops": [Any](),
      ])
    case "metered": result(network.currentPath.isExpensive || network.currentPath.isConstrained)
    // Its versions come another way.
    case "install.allowed", "install.later": result(false)
    case "install": result("failed")
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func failed(_ error: Error) -> FlutterError { FlutterError(code: "failed", message: error.localizedDescription, details: nil) }

  // ---- Life

  private func scene(_ state: UIScene.ActivationState) -> UIWindowScene? {
    UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == state }
  }

  private var top: UIViewController? {
    let scene = scene(.foregroundActive) ?? scene(.foregroundInactive)
    var found = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
    while let next = found?.presentedViewController { found = next }
    return found
  }

  /// The iPhone ends an app that draws while nobody sees it.
  func hidden(_ hidden: Bool) {
    if let engine = texture?.engine { Engine.pause(engine, hidden ? 1 : 0) }
  }

  /// A slicing or a sending goes on for a moment in the background.
  private func stayAwake() {
    guard task == .invalid else { return }
    task = UIApplication.shared.beginBackgroundTask { [unowned self] in rest() }
  }

  private func rest() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }

  // ---- Files

  private func ask(_ picker: UIDocumentPickerViewController, _ result: @escaping FlutterResult) {
    wait(result)
    picker.delegate = self
    top?.present(picker, animated: true)
  }

  private func pickPictures(_ result: @escaping FlutterResult) {
    wait(result)
    var wanted = PHPickerConfiguration()
    wanted.filter = .images
    wanted.selectionLimit = 0
    let picker = PHPickerViewController(configuration: wanted)
    picker.delegate = self
    top?.present(picker, animated: true)
  }

  private func wait(_ result: @escaping FlutterResult) {
    pending?(nil)
    pending = result
  }

  private func answer(_ value: Any?) {
    pending?(value)
    pending = nil
  }

  /// A copy where the engine can read it. What it is, the app finds out.
  private func keep(_ url: URL, name: String? = nil) -> [String: String]? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let name = (name ?? url.lastPathComponent).replacingOccurrences(of: "/", with: "_")
    let folder: URL = objc_sync(self) {
      count += 1
      return copies.appendingPathComponent("\(count)")
    }
    let target = folder.appendingPathComponent(name.isEmpty ? "modele" : name)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      try FileManager.default.copyItem(at: url, to: target)
      return ["path": target.path, "name": target.lastPathComponent]
    } catch {
      return nil
    }
  }

  private func objc_sync<T>(_ lock: Any, _ work: () -> T) -> T {
    objc_sync_enter(lock)
    defer { objc_sync_exit(lock) }
    return work()
  }

  /// Under the name that the other app shows.
  private func copy(_ given: [String: Any], _ result: @escaping FlutterResult, then: @escaping (URL) -> Void) {
    let source = URL(fileURLWithPath: given["path"] as! String), name = (given["name"] as! String).replacingOccurrences(of: "/", with: "_")
    let folder = caches.appendingPathComponent("shared")
    worker.async { [self] in
      do {
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: source, to: target)
        DispatchQueue.main.async { then(target) }
      } catch {
        DispatchQueue.main.async { [self] in result(failed(error)) }
      }
    }
  }

  /// Files opened with the app from elsewhere.
  func open(_ urls: [URL]) {
    worker.async { [self] in
      let kept = urls.filter(\.isFileURL).compactMap { keep($0) }
      DispatchQueue.main.async { [self] in kept.forEach { tell("opened", $0) } }
    }
  }

  private func tell(_ method: String, _ arguments: Any?) {
    if listening { channel?.invokeMethod(method, arguments: arguments) } else { early.append((method, arguments)) }
  }

  // ---- Notifications

  /// Asks once, then goes on whatever the answer is.
  private func allowNotifications(_ next: @escaping () -> Void) {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in DispatchQueue.main.async(execute: next) }
  }

  private func notify(_ title: String, _ text: String) {
    let content = UNMutableNotificationContent()
    content.title = title
    content.body = text
    content.sound = .default
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
  }
}

extension Phone: UIDocumentPickerDelegate, PHPickerViewControllerDelegate, UNUserNotificationCenterDelegate {
  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { answer(nil) }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    // Without a copy to bring back: it was one that went away.
    if controller.allowsMultipleSelection == false { return answer(true) }
    worker.async { [self] in
      let kept = urls.compactMap { keep($0) }
      DispatchQueue.main.async { [self] in answer(kept) }
    }
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    let group = DispatchGroup()
    var kept = [[String: String]?](repeating: nil, count: results.count)
    for (i, one) in results.enumerated() {
      group.enter()
      let name = one.itemProvider.suggestedName
      // The file only lives until the end of this block.
      one.itemProvider.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { [self] url, _ in
        let copy = url.flatMap { from in keep(from, name: name.map { "\($0).\(from.pathExtension)" }) }
        DispatchQueue.main.async {
          kept[i] = copy
          group.leave()
        }
      }
    }
    group.notify(queue: .main) { [self] in answer(kept.compactMap { $0 }) }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void
  ) {
    tell("recalled", nil)
    done()
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
    withCompletionHandler show: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    show([.banner, .sound])
  }
}
