import CoreVideo
import Flutter

/// The functions of engine/src/engine.h that the phone calls itself. Dart opens the same library.
enum Engine {
  static let library = Bundle.main.privateFrameworksPath! + "/slicer_engine.framework/slicer_engine"
  private static let handle = dlopen(library, RTLD_NOW)

  private static func function<T>(_ name: String, as type: T.Type) -> T {
    guard let found = dlsym(handle, name) else { fatalError("The engine has no \(name)") }
    return unsafeBitCast(found, to: type)
  }

  static let window = function(
    "sc_view_window", as: (@convention(c) (OpaquePointer?, UnsafeMutablePointer<sc_window>?, Int32, Int32) -> Int32).self)
  static let pause = function("sc_view_pause", as: (@convention(c) (OpaquePointer?, Int32) -> Void).self)
}

/// The Flutter texture that the 3D view of the engine draws into. Its first row is at the bottom: Dart turns it over.
final class PlateTexture: NSObject, FlutterTexture {
  private let textures: FlutterTextureRegistry
  let engine: OpaquePointer
  private(set) var id: Int64 = 0

  private let lock = NSLock()
  private var picture: CVPixelBuffer?

  init?(textures: FlutterTextureRegistry, engine: Int, width: Int, height: Int) {
    guard let engine = OpaquePointer(bitPattern: engine) else { return nil }
    self.textures = textures
    self.engine = engine
    super.init()
    id = textures.register(self)
    resize(width: width, height: height)
  }

  func resize(width: Int, height: Int) {
    // The engine gives it back once it draws no more.
    var window = sc_window(
      show: { owner, picture in
        Unmanaged<PlateTexture>.fromOpaque(owner!).takeUnretainedValue()
          .show(Unmanaged<CVPixelBuffer>.fromOpaque(picture!).takeUnretainedValue())
      },
      release: { owner in Unmanaged<PlateTexture>.fromOpaque(owner!).release() },
      owner: Unmanaged.passRetained(self).toOpaque())
    _ = Engine.window(engine, &window, Int32(width), Int32(height))
  }

  func release() {
    _ = Engine.window(engine, nil, 0, 0)
    textures.unregisterTexture(id)
  }

  /// From the thread of the view.
  private func show(_ next: CVPixelBuffer) {
    lock.lock()
    picture = next
    lock.unlock()
    DispatchQueue.main.async { [textures, id] in textures.textureFrameAvailable(id) }
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    lock.lock()
    defer { lock.unlock() }
    return picture.map { Unmanaged.passRetained($0) }
  }
}
