import AVKit
import Cocoa
import CoreImage
import FlutterMacOS

// media_kit 将解码好的画面注册为 FlutterTexture。只转接该插件的公开纹理接口，
// 其他插件照常注册。未开启画中画时既不读取像素也不启动额外的渲染循环。
final class PlayerPluginRegistry: NSObject, FlutterPluginRegistry {
  private let registry: FlutterPluginRegistry
  private let frames: PlayerVideoFrames

  init(_ registry: FlutterPluginRegistry, frames: PlayerVideoFrames) {
    self.registry = registry
    self.frames = frames
  }

  func registrar(forPlugin key: String) -> FlutterPluginRegistrar {
    let origin = registry.registrar(forPlugin: key)
    guard key == "MediaKitVideoPlugin" else { return origin }
    return VideoRegistrar(origin, frames: frames)
  }

  func valuePublished(byPlugin key: String) -> NSObject? {
    registry.valuePublished(byPlugin: key)
  }
}

private final class VideoRegistrar: NSObject, FlutterPluginRegistrar {
  private let origin: FlutterPluginRegistrar
  let textures: FlutterTextureRegistry

  init(_ origin: FlutterPluginRegistrar, frames: PlayerVideoFrames) {
    self.origin = origin
    frames.registry = origin.textures
    textures = frames
  }

  var messenger: FlutterBinaryMessenger { origin.messenger }
  var view: NSView? { origin.view }
  var viewController: NSViewController? { origin.viewController }
  func addMethodCallDelegate(_ delegate: FlutterPlugin, channel: FlutterMethodChannel) {
    origin.addMethodCallDelegate(delegate, channel: channel)
  }
  func addApplicationDelegate(_ delegate: FlutterAppLifecycleDelegate) {
    origin.addApplicationDelegate(delegate)
  }
  func register(_ factory: FlutterPlatformViewFactory, withId id: String) {
    origin.register(factory, withId: id)
  }
  func publish(_ value: NSObject) { origin.publish(value) }
  func lookupKey(forAsset name: String) -> String { origin.lookupKey(forAsset: name) }
  func lookupKey(forAsset name: String, fromPackage package: String) -> String {
    origin.lookupKey(forAsset: name, fromPackage: package)
  }
}

final class PlayerVideoFrames: NSObject, FlutterTextureRegistry {
  fileprivate var registry: FlutterTextureRegistry!
  private var textures: [Int64: FlutterTexture] = [:]
  weak var output: PlayerPictureInPicture?

  func register(_ texture: FlutterTexture) -> Int64 {
    let id = registry.register(texture)
    textures[id] = texture
    return id
  }

  func unregisterTexture(_ id: Int64) {
    textures[id] = nil
    registry.unregisterTexture(id)
  }

  func textureFrameAvailable(_ id: Int64) {
    registry.textureFrameAvailable(id)
    guard let output, output.textureID == id else { return }
    output.displayFrame()
  }

  func image(_ id: Int64) -> CVPixelBuffer? {
    textures[id]?.copyPixelBuffer()?.takeRetainedValue()
  }
}

/// AVKit 接管系统小窗。音频、播放时钟和控制权始终留在同一个 media_kit 播放器中。
final class PlayerPictureInPicture: NSObject, AVPictureInPictureControllerDelegate,
    AVPictureInPictureSampleBufferPlaybackDelegate {
  private let frames: PlayerVideoFrames
  private weak var window: NSWindow?
  private weak var channel: FlutterMethodChannel?
  private let host = CALayer()
  private let layer = AVSampleBufferDisplayLayer()
  private var previousPanels = Set<ObjectIdentifier>()
  private weak var picturePanel: NSPanel?
  private var floatingPanel: NSPanel?
  private let context = CIContext(options: [.cacheIntermediates: false])
  private var controller: AVPictureInPictureController!
  private var possible: NSKeyValueObservation?
  private var timeout: DispatchWorkItem?
  private var pool: CVPixelBufferPool?
  private var outputSize = CGSize.zero
  private var caption = ""
  private var overlay: CIImage?
  private var playing = false
  private var duration = 0.0
  private var lastFrame = 0.0
  private var requested = false
  private var reorienting = false
  private var stopping = false
  private var ended = false
  private(set) var textureID: Int64
  var isActive: Bool { !isFloating && controller.isPictureInPictureActive }
  var isFloating: Bool { floatingPanel != nil }
  var onState: ((String) -> Void)?

  init?(window: NSWindow, channel: FlutterMethodChannel, frames: PlayerVideoFrames,
        textureID: Int64, caption: String) {
    guard AVPictureInPictureController.isPictureInPictureSupported(),
          let parent = window.contentView?.layer else { return nil }
    self.window = window
    self.channel = channel
    self.frames = frames
    self.textureID = textureID
    self.caption = caption
    super.init()
    // 宿主只提供画中画进出动画的几何位置，不遮挡 Flutter 的视频、文稿与控制栏。
    host.frame = parent.bounds
    host.opacity = 0
    parent.addSublayer(host)
    layer.frame = host.bounds
    host.addSublayer(layer)
    var timebase: CMTimebase?
    CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault,
                                    sourceClock: CMClockGetHostTimeClock(),
                                    timebaseOut: &timebase)
    layer.controlTimebase = timebase
    let source = AVPictureInPictureController.ContentSource(
      sampleBufferDisplayLayer: layer, playbackDelegate: self)
    controller = AVPictureInPictureController(contentSource: source)
    controller.delegate = self
  }

  func start(_ playback: [String: Any]) {
    frames.output = self
    update(playback)
    begin()
  }

  private func begin() {
    guard !ended, !stopping else { return }
    possible = controller.observe(\.isPictureInPicturePossible, options: [.new]) {
      [weak self] _, _ in
      DispatchQueue.main.async { self?.startIfReady() }
    }
    let timer = DispatchWorkItem { [weak self] in self?.startTimedOut() }
    timeout = timer
    DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timer)
    displayFrame(force: true)
    startIfReady()
  }

  private func startIfReady() {
    guard !ended, !stopping, !requested, controller.isPictureInPicturePossible else { return }
    requested = true
    possible = nil
    previousPanels = Set(NSApp.windows.filter { $0 is NSPanel && $0.isVisible }.map(ObjectIdentifier.init))
    controller.startPictureInPicture()
  }

  // 系统画中画服务重启时，AVKit 可能既不报错也不回调。只在已有画面且
  // 启动请求仍有效时接管显示层，沿用同一解码器、时钟和字幕。
  private func startTimedOut() {
    guard !ended, !stopping, !isActive, !isFloating else { return }
    guard requested, outputSize.width > 0, outputSize.height > 0,
          let screen = window?.screen else { finish("unavailable"); return }
    let area = screen.visibleFrame.insetBy(dx: 14, dy: 14)
    let scale = min(420 / outputSize.width, 350 / outputSize.height)
    let size = NSSize(width: max(220, (outputSize.width * scale).rounded()),
                      height: max(135, (outputSize.height * scale).rounded()))
    let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                        styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                        backing: .buffered, defer: false)
    guard let view = panel.contentView else { finish("unavailable"); return }
    panel.title = "视频小窗"
    panel.isReleasedWhenClosed = false
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentMinSize = NSSize(width: 220, height: 135)
    panel.backgroundColor = .black
    panel.setFrameTopLeftPoint(NSPoint(x: area.maxX - size.width, y: area.maxY))
    floatingPanel = panel
    controller.delegate = nil
    controller.contentSource = nil
    host.removeFromSuperlayer()
    layer.removeFromSuperlayer()
    layer.frame = view.bounds
    view.layer = layer
    view.wantsLayer = true
    view.toolTip = "单击播放或暂停"
    view.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(togglePlayback)))
    NotificationCenter.default.addObserver(
      self, selector: #selector(floatingPanelClosed), name: NSWindow.willCloseNotification, object: panel)
    panel.orderFront(nil)
    displayFrame(force: true)
    onState?("floating")
  }

  @objc private func togglePlayback() {
    channel?.invokeMethod("remoteCommand", arguments: ["action": "toggle"])
  }

  @objc private func floatingPanelClosed() {
    floatingPanel = nil
    restoreMainWindow()
    finish("off")
  }

  func stop() {
    stopping = true
    reorienting = false
    if isActive {
      controller.stopPictureInPicture()
    } else {
      finish("off")
    }
  }

  private func finish(_ state: String) {
    guard !ended else { return }
    ended = true
    NotificationCenter.default.removeObserver(self)
    floatingPanel?.close()
    floatingPanel = nil
    timeout?.cancel()
    possible = nil
    if frames.output === self { frames.output = nil }
    controller.delegate = nil
    if controller.isPictureInPictureActive { controller.stopPictureInPicture() }
    layer.flushAndRemoveImage()
    host.removeFromSuperlayer()
    onState?(state)
  }

  func update(_ playback: [String: Any]) {
    if playback["audio"] as? Bool == true { stop(); return }
    if let id = playback["texture"] as? Int64, textureID != id {
      textureID = id
      layer.flushAndRemoveImage()
    }
    playing = playback["playing"] as? Bool ?? false
    duration = playback["duration"] as? Double ?? 0
    let seconds = playback["position"] as? Double ?? 0
    if let clock = layer.controlTimebase {
      CMTimebaseSetRateAndAnchorTime(
        clock, rate: playing ? (playback["rate"] as? Double ?? 1) : 0,
        anchorTime: CMTime(seconds: seconds, preferredTimescale: 1000),
        immediateSourceTime: CMClockGetTime(CMClockGetHostTimeClock()))
    }
    if !isFloating { controller.invalidatePlaybackState() }
  }

  func setCaption(_ text: String) {
    guard text != caption else { return }
    caption = text
    overlay = nil
    displayFrame(force: true)
  }

  // 纹理循环复用，不可将其原样长时间交给 AVKit。只在小窗活跃时缩放至独立缓冲池，
  // 避免保留 4K 源帧；渲染器背压时丢弃旧帧，不积压音画延迟。
  func displayFrame(force: Bool = false) {
    let now = CACurrentMediaTime()
    guard !ended, !stopping, !reorienting, force || !playing || now - lastFrame >= 1.0 / 40,
          layer.isReadyForMoreMediaData, let image = frames.image(textureID) else { return }
    lastFrame = now
    let source = CIImage(cvPixelBuffer: image)
    let size = source.extent.size
    guard size.width > 1, size.height > 1 else { return }
    let scale = min(1, 960 / max(size.width, size.height))
    let target = CGSize(width: max(2, round(size.width * scale)),
                        height: max(2, round(size.height * scale)))
    // 从竖片切回宽屏时，AVKit 可能裁掉画面上部。仅让系统小窗重新协商宽高，
    // 解码器、播放进度和暂停状态均保留。用户主动退出则不再重开。
    if isActive && outputSize.height > outputSize.width && target.width > target.height {
      reorienting = true
      controller.stopPictureInPicture()
      return
    }
    if target != outputSize || pool == nil {
      outputSize = target
      overlay = nil
      let attributes: [CFString: Any] = [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey: Int(target.width), kCVPixelBufferHeightKey: Int(target.height),
        kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferMetalCompatibilityKey: true
      ]
      CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
    }
    var buffer: CVPixelBuffer?
    let limits = [kCVPixelBufferPoolAllocationThresholdKey: 5] as CFDictionary
    guard let pool, CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(
      nil, pool, limits, &buffer) == kCVReturnSuccess, let buffer else { return }
    var picture = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    if !caption.isEmpty {
      if overlay == nil { overlay = makeCaption() }
      if let overlay { picture = overlay.composited(over: picture) }
    }
    context.render(picture, to: buffer)
    var description: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescriptionOut: &description
    ) == noErr, let description else { return }
    let pts = layer.controlTimebase.map { CMTimebaseGetTime($0) } ?? .zero
    var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts,
                                    decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault, imageBuffer: buffer, formatDescription: description,
      sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { return }
    let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
      as? [NSMutableDictionary]
    attachments?.first?[kCMSampleAttachmentKey_DisplayImmediately] = true
    if layer.status == .failed { layer.flush() }
    layer.enqueue(sample)
  }

  // 原文、译文及时间偏移由播放器统一决定。只在换句或分辨率变化时栅格化文字。
  private func makeCaption() -> CIImage? {
    let width = outputSize.width
    let font = NSFont.systemFont(ofSize: max(12, min(width * 0.045, outputSize.height * 0.066)),
                                 weight: .semibold)
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    let text = NSAttributedString(string: caption, attributes: [
      .font: font, .foregroundColor: NSColor.white, .paragraphStyle: style
    ])
    let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading,
                                            .truncatesLastVisibleLine]
    let box = text.boundingRect(with: CGSize(width: width * 0.91, height: outputSize.height * 0.38),
                                options: options).integral
    let size = CGSize(width: min(width, box.width + 16), height: box.height + 8)
    guard let bitmap = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                                 bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
    let rect = CGRect(origin: .zero, size: size)
    NSColor.black.withAlphaComponent(0.65).setFill()
    NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
    text.draw(with: rect.insetBy(dx: 8, dy: 4), options: options)
    NSGraphicsContext.restoreGraphicsState()
    guard let image = bitmap.makeImage() else { return nil }
    return CIImage(cgImage: image).transformed(by: CGAffineTransform(
      translationX: round((width - size.width) / 2), y: round(outputSize.height * 0.075)))
  }

  func pictureInPictureControllerDidStartPictureInPicture(_ pip: AVPictureInPictureController) {
    guard !ended, !stopping, !isFloating else { pip.stopPictureInPicture(); return }
    timeout?.cancel()
    watchPicturePanel()
    onState?("active")
  }

  // macOS 可能按主窗口原尺寸镜像自定义视频层，启动动画结束和拖动缩放时
  // 不一定回报新的渲染尺寸。只跟随本次启动新显示的应用内面板，不改变系统窗口。
  private func watchPicturePanel() {
    guard !ended, picturePanel == nil,
          let panel = NSApp.windows.compactMap({ $0 as? NSPanel }).first(where: {
            $0.isVisible && !$0.isSheet && !previousPanels.contains(ObjectIdentifier($0))
          }), let view = panel.contentView else { return }
    picturePanel = panel
    for (name, source) in [(NSWindow.didResizeNotification, panel as NSObject),
                           (NSView.frameDidChangeNotification, view as NSObject)] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(fitPicture), name: name, object: source)
    }
    fitPicture()
  }

  @objc private func fitPicture() {
    guard !ended, let size = picturePanel?.contentView?.bounds.size,
          size.width > 1, size.height > 1, size != layer.bounds.size else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    host.frame = CGRect(origin: .zero, size: size)
    layer.frame = host.bounds
    CATransaction.commit()
    if !playing { displayFrame(force: true) }
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
                                  failedToStartPictureInPictureWithError error: Error) {
    guard !isFloating else { return }
    finish("unavailable")
  }

  func pictureInPictureControllerDidStopPictureInPicture(_ pip: AVPictureInPictureController) {
    guard !ended, !isFloating else { return }
    if reorienting && !stopping && !ended {
      NotificationCenter.default.removeObserver(self)
      picturePanel = nil
      requested = false
      reorienting = false
      layer.flushAndRemoveImage()
      host.frame = host.superlayer?.bounds ?? host.frame
      layer.frame = host.bounds
      outputSize = .zero
      DispatchQueue.main.async { [weak self] in self?.begin() }
      return
    }
    finish("off")
  }

  private func restoreMainWindow() {
    if window?.isMiniaturized == true { window?.deminiaturize(nil) }
    window?.makeKeyAndOrderFront(nil)
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
      restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
    if reorienting { completion(true); return }
    restoreMainWindow()
    completion(window != nil)
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController, setPlaying play: Bool) {
    channel?.invokeMethod("remoteCommand", arguments: ["action": play ? "play" : "pause"])
  }

  func pictureInPictureControllerTimeRangeForPlayback(_ pip: AVPictureInPictureController) -> CMTimeRange {
    CMTimeRange(start: .zero, duration: duration > 0
      ? CMTime(seconds: duration, preferredTimescale: 1000) : .positiveInfinity)
  }

  func pictureInPictureControllerIsPlaybackPaused(_ pip: AVPictureInPictureController) -> Bool {
    !playing
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController,
                                  didTransitionToRenderSize size: CMVideoDimensions) {
    if pip.isPictureInPictureActive { watchPicturePanel() }
    fitPicture()
  }

  func pictureInPictureController(_ pip: AVPictureInPictureController, skipByInterval interval: CMTime,
                                  completion: @escaping () -> Void) {
    guard let channel, interval.seconds.isFinite else { completion(); return }
    channel.invokeMethod("remoteCommand", arguments: [
      "action": interval.seconds < 0 ? "back" : "forward", "seconds": interval.seconds
    ]) { _ in completion() }
  }
}
