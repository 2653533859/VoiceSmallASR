import AVFoundation
import Cocoa
import Carbon.HIToolbox
import CryptoKit
import FlutterMacOS
import MediaPlayer
import UniformTypeIdentifiers

class MainFlutterWindow: NSWindow, NSWindowDelegate {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    self.title = "VoiceSmallASR"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.collectionBehavior.insert(.fullScreenPrimary)
    self.isOpaque = false
    self.backgroundColor = .windowBackgroundColor

    registerPlayerWindow(messenger: flutterViewController.engine.binaryMessenger)
    RegisterGeneratedPlugins(registry: PlayerPluginRegistry(flutterViewController, frames: videoFrames))
    AudioDecoderChannel.register(messenger: flutterViewController.engine.binaryMessenger)
    ModelIntegrityChannel.register(messenger: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
    delegate = self
  }

  // AppKit 会独立恢复上次的窗口。启动时还没有迷你播放器，不能把临时小窗当作片库。
  private static let normalFrameKey = "player.normalFrame"

  override func encodeRestorableState(with coder: NSCoder) {
    super.encodeRestorableState(with: coder)
    if let previous = miniRestore {
      coder.encode(libraryFrame ?? previous.frame, forKey: Self.normalFrameKey)
    }
  }

  override func restoreState(with coder: NSCoder) {
    let initial = frame
    super.restoreState(with: coder)
    let hasNormalFrame = coder.containsValue(forKey: Self.normalFrameKey)
    // 兼容旧版留下的 132 点迷你窗口和低于片库侧栏高度的播放窗口。
    guard hasNormalFrame || frame.height < 200 else { return }
    let normal = hasNormalFrame ? coder.decodeRect(forKey: Self.normalFrameKey) : initial
    setFrame(constrainFrameRect(normal.height >= 200 ? normal : initial, to: screen), display: true)
  }

  // 关闭主窗口也走 Flutter 的异步退出请求，避免先销毁播放器再保存进度。
  func windowShouldClose(_ sender: NSWindow) -> Bool {
    NSApp.terminate(sender)
    return false
  }

  // 整个播放器随窗口进入全屏，保留 Flutter 里的控制条、字幕和检查器。
  private var playerWindow: FlutterMethodChannel?
  private let systemPlayback = SystemPlayback()
  private let videoFrames = PlayerVideoFrames()
  private var picture: PlayerPictureInPicture?
  private var playback: [String: Any] = [:]
  private var pinMode = "off"
  private var miniPinned = true
  private var miniRestore: (frame: NSRect, min: NSSize, max: NSSize, behavior: CollectionBehavior)?
  private var foldedMiniFrame: NSRect?
  private var miniBeforeTranscript: (frame: NSRect, expandedSize: NSSize)?
  private var frameBeforeAudio: NSRect?
  private weak var pinMenu: NSMenuItem?
  private weak var playingPinMenu: NSMenuItem?
  private weak var pictureMenu: NSMenuItem?
  private weak var fitMenu: NSMenuItem?
  private weak var controlsMenu: NSMenuItem?
  private weak var resetControlsMenu: NSMenuItem?
  private weak var fullscreenMenu: NSMenuItem?
  private var buttonsHiddenByPlayer = false
  private var libraryFrame: NSRect?
  private var playerActive = false
  private var transcriptSearchActive = false
  private var savedMinimum: NSSize?
  private var mouseDownEvent: NSEvent?
  private var manuallySized = false
  private var changingFullscreen = false

  private func registerPlayerWindow(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "vsasr/player_window", binaryMessenger: messenger)
    playerWindow = channel
    let timeline = FlutterMethodChannel(name: "vsasr/timeline_menu", binaryMessenger: messenger)
    timelineMenu = timeline
    timeline.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setActive", let active = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      if active { self?.installMediaMenus() }
      self?.timelineCommands.forEach { $0.isHidden = !active }
      result(nil)
    }
    let files = FlutterMethodChannel(name: "vsasr/file_menu", binaryMessenger: messenger)
    fileMenu = files
    files.setMethodCallHandler { [weak self] call, result in
      let delegate = NSApp.delegate as? AppDelegate
      switch call.method {
      case "attach":
        self?.installMediaMenus()
        result(nil)
      case "timelineFile":
        guard let window = self, let args = call.arguments as? [String: Any],
              let title = args["title"] as? String,
              let extensions = args["extensions"] as? [String],
              !extensions.isEmpty else {
          result(FlutterError(code: "timeline-file", message: "无法打开文件面板", details: nil))
          return
        }
        // 只选择位置。目标可能是已存在的成片，等编码完成后再替换。
        let panel: NSSavePanel
        let suggestedName = args["name"] as? String
        if suggestedName != nil {
          panel = NSSavePanel()
          panel.canCreateDirectories = true
        } else {
          let open = NSOpenPanel()
          open.canChooseDirectories = false
          open.allowsMultipleSelection = false
          panel = open
        }
        panel.title = title
        panel.message = title
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsOtherFileTypes = false
        if let name = suggestedName {
          // 先确定文件类型，再填文件名，避免系统为自定义工程格式重复补后缀。
          panel.isExtensionHidden = false
          panel.nameFieldStringValue = name
        }
        panel.beginSheetModal(for: window) { response in
          result(response == .OK ? panel.url?.path : nil)
        }
      case "hasOpenFiles":
        result(delegate?.hasOpenFiles ?? false)
      case "takeOpenFiles":
        result(delegate?.takeOpenFiles() ?? [])
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    for event in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(fullscreenChanged), name: event, object: self)
    }
    for event in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(fullscreenChanging), name: event, object: self)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(userResizing), name: NSWindow.willStartLiveResizeNotification,
      object: self)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      switch call.method {
      case "directThumbnail":
        guard let args = call.arguments as? [String: Any],
              let path = args["path"] as? String, path.hasPrefix("/"),
              let ms = args["ms"] as? Int, ms >= 0 else {
          result(nil)
          return
        }
        Self.directThumbnail(path, milliseconds: ms, result: result)
      case "playerActive":
        let active = call.arguments as? Bool == true
        self.playerActive = active
        self.showPlayerMenus(active)
        if active && self.savedMinimum == nil {
          self.savedMinimum = self.minSize
          self.minSize = NSSize(
            width: max(320, self.minSize.width), height: max(180, self.minSize.height))
        } else if !active {
          self.setPlayerButtonsHidden(false)
          self.picture?.stop()
          self.setMini(false)
          self.playback = [:]
          self.pinMode = "off"
          self.miniPinned = true
          self.applyWindowLevel()
          if let size = self.savedMinimum { self.minSize = size }
          self.savedMinimum = nil
          self.mouseDownEvent = nil
          self.transcriptSearchActive = false
          self.endWindowFit()
          self.systemPlayback.stop()
        }
        result(nil)
      case "playerControls":
        let state = call.arguments as? [String: Bool]
        let active = self.playerActive && state?["active"] == true
        self.controlsMenu?.isHidden = !active
        self.controlsMenu?.title = state?["hidden"] == true ? "显示播放控件" : "隐藏播放控件"
        self.resetControlsMenu?.isHidden = !active || state?["moved"] != true
        self.setPlayerButtonsHidden(active && state?["hideButtons"] == true)
        result(nil)
      case "transcriptSearchActive":
        self.transcriptSearchActive = call.arguments as? Bool == true
        result(nil)
      case "dragWindow":
        if let event = self.mouseDownEvent, !self.changingFullscreen,
           !self.styleMask.contains(.fullScreen), NSEvent.pressedMouseButtons & 1 != 0 {
          self.mouseDownEvent = nil
          self.performDrag(with: event)
        }
        result(nil)
      case "fitAudio":
        result(self.fitAudio())
      case "fitVideo":
        guard let args = call.arguments as? [String: Any],
              let ratio = args["ratio"] as? Double else { result(false); return }
        result(self.fitVideo(ratio, requested: args["requested"] as? Bool == true))
      case "nowPlaying":
        if self.playerActive, let channel = self.playerWindow,
           let info = call.arguments as? [String: Any] {
          self.playback = info
          self.picture?.update(info)
          self.applyWindowLevel()
          self.systemPlayback.update(info, channel: channel)
        }
        result(nil)
      case "isFullscreen":
        result(self.styleMask.contains(.fullScreen))
      case "toggleFullscreen":
        self.setMini(false)
        if !self.changingFullscreen { self.toggleFullScreen(nil) }
        result(nil)
      case "setPinned":
        let pin = call.arguments as? Bool == true
        if self.miniRestore != nil {
          self.miniPinned = pin
        } else {
          self.pinMode = pin ? "always" : "off"
        }
        self.applyWindowLevel()
        result(self.level == .floating)
      case "setPinMode":
        if let mode = call.arguments as? String, ["off", "always", "playing"].contains(mode) {
          self.pinMode = mode
          self.applyWindowLevel()
        }
        result(self.pinMode)
      case "windowState":
        result(["pinned": self.level == .floating, "pinMode": self.pinMode,
                "buttonsHidden": self.standardWindowButton(.closeButton)?.isHidden == true,
                "audioWindow": self.frameBeforeAudio != nil,
                "frame": [self.frame.minX, self.frame.minY, self.frame.width, self.frame.height],
                "mini": self.miniRestore != nil, "picture": self.picture?.isActive ?? false,
                "floatingPicture": self.picture?.isFloating ?? false])
      case "setMiniPlaylist":
        self.setMiniPlaylist(rows: call.arguments as? Int ?? 0)
        result(self.foldedMiniFrame != nil)
      case "setMini", "setMiniForTranscript":
        self.setMini(call.arguments as? Bool == true, temporary: call.method == "setMiniForTranscript")
        result(self.miniRestore != nil)
      case "startPicture":
        let args = call.arguments as? [String: Any] ?? [:]
        result(self.startPicture(args))
      case "stopPicture":
        self.picture?.stop()
        result(nil)
      case "pictureCaption":
        self.picture?.setCaption(call.arguments as? String ?? "")
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // 直接播放历史只向 Flutter 返回缩小的当前帧，不生成永久封面，也不占用播放器。
  private static func directThumbnail(_ path: String, milliseconds: Int, result: @escaping FlutterResult) {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let generator = AVAssetImageGenerator(asset: asset)
    generator.appliesPreferredTrackTransform = true
    generator.maximumSize = CGSize(width: 480, height: 480)
    let time = CMTime(value: CMTimeValue(milliseconds), timescale: 1000)
    generator.generateCGImagesAsynchronously(forTimes: [NSValue(time: time)]) {
      _, frame, _, _, _ in
      let jpeg = frame.flatMap {
        NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
      }
      DispatchQueue.main.async { result(jpeg.map { FlutterStandardTypedData(bytes: $0) }) }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { generator.cancelAllCGImageGeneration() }
  }

  // 全屏空间由 AppKit 管理。仅恢复影院主动隐藏过的窗口按钮。
  private func setPlayerButtonsHidden(_ requested: Bool) {
    let hidden = requested && miniRestore == nil && !changingFullscreen &&
      !styleMask.contains(.fullScreen) && attachedSheet == nil
    guard hidden != buttonsHiddenByPlayer else { return }
    buttonsHiddenByPlayer = hidden
    for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      standardWindowButton(kind)?.isHidden = hidden
    }
  }

  private func applyWindowLevel() {
    let small = miniRestore != nil
    let fullscreen = changingFullscreen || styleMask.contains(.fullScreen)
    let pinned = small ? miniPinned :
      (pinMode == "always" || (pinMode == "playing" && playback["playing"] as? Bool == true))
    let floating = pinned && picture == nil && !fullscreen
    let target: NSWindow.Level = floating ? .floating : .normal
    if level != target { level = target }
    fitMenu?.isHidden = small || fullscreen || picture != nil
    pinMenu?.isHidden = fullscreen
    pinMenu?.state = (small ? miniPinned : pinMode == "always") ? .on : .off
    playingPinMenu?.isHidden = small || fullscreen
    playingPinMenu?.state = pinMode == "playing" ? .on : .off
    if small {
      pictureMenu?.title = "还原播放器"
    } else if picture?.isFloating == true {
      pictureMenu?.title = "退出视频小窗"
    } else if playback["audio"] as? Bool == true {
      pictureMenu?.title = "音频迷你播放器"
    } else {
      pictureMenu?.title = picture == nil ? "进入画中画" : "退出画中画"
    }
  }

  private func startPicture(_ args: [String: Any]) -> Bool {
    guard playerActive, picture == nil, miniRestore == nil, let channel = playerWindow,
          let id = args["texture"] as? Int64,
          let pip = PlayerPictureInPicture(window: self, channel: channel, frames: videoFrames,
            textureID: id, caption: args["caption"] as? String ?? "") else { return false }
    picture = pip
    pip.onState = { [weak self, weak pip] state in
      guard let self, self.picture === pip else { return }
      if state != "active" && state != "floating" { self.picture = nil }
      self.applyWindowLevel()
      self.playerWindow?.invokeMethod("pictureChanged", arguments: state)
    }
    applyWindowLevel()
    pip.start(playback)
    return true
  }

  // setFrame 等待 Flutter 重绘时可能收到下一次尺寸请求。避免嵌套调整，
  // 当前画面提交后只应用最后一次请求（例如追加文件后马上收起列表）。
  private var applyingPlayerFrame = false
  private var pendingPlayerFrame: NSRect?

  private func setPlayerFrame(_ target: NSRect) {
    pendingPlayerFrame = target
    guard !applyingPlayerFrame else { return }
    applyingPlayerFrame = true
    defer { applyingPlayerFrame = false }
    while let next = pendingPlayerFrame {
      pendingPlayerFrame = nil
      if frame != next { setFrame(next, display: true) }
    }
  }

  // 音频沿用原窗口和解码器；退出后恢复用户手动调整过的位置、尺寸和置顶偏好。
  private func setMini(_ enabled: Bool, temporary: Bool = false) {
    // 仅从迷你播放器临时查看文稿时恢复原坐标。用户缩放过普通窗口就留在该窗口。
    let saved = miniBeforeTranscript
    miniBeforeTranscript = nil
    if enabled {
      if temporary && saved?.expandedSize != frame.size { return }
      guard playerActive, miniRestore == nil, picture == nil, !changingFullscreen,
            !styleMask.contains(.fullScreen), let screen else { return }
      miniRestore = (frame, minSize, maxSize, collectionBehavior)
      let area = screen.visibleFrame.insetBy(dx: 14, dy: 14)
      let size = NSSize(width: 390, height: 132)
      minSize = NSSize(width: 320, height: 132)
      maxSize = NSSize(width: 640, height: 132)
      collectionBehavior = collectionBehavior.subtracting([.fullScreenPrimary, .moveToActiveSpace])
        .union([.fullScreenAuxiliary, .canJoinAllSpaces])
      standardWindowButton(.zoomButton)?.isEnabled = false
      // 切换尺寸时 AppKit 可能同步请求 Flutter 重绘，先恢复迷你窗口自己的置顶选择。
      applyWindowLevel()
      let initial = NSRect(x: area.maxX - size.width, y: area.maxY - size.height,
                           width: size.width, height: size.height)
      let target = temporary ? saved?.frame ?? initial : initial
      setPlayerFrame(constrainFrameRect(target, to: self.screen))
    } else if let previous = miniRestore {
      let compact = foldedMiniFrame ?? frame
      foldedMiniFrame = nil
      miniRestore = nil
      maxSize = previous.max
      minSize = previous.min
      collectionBehavior = previous.behavior
      standardWindowButton(.zoomButton)?.isEnabled = true
      applyWindowLevel()
      let expanded = constrainFrameRect(previous.frame, to: screen)
      if temporary { miniBeforeTranscript = (compact, expanded.size) }
      setPlayerFrame(expanded)
    }
  }

  // 列表在迷你窗口下方展开。靠近屏幕下沿时只临时上移，不改动原窗口的还原信息。
  private func setMiniPlaylist(rows: Int) {
    guard miniRestore != nil, let screen else { return }
    let target: NSRect
    if rows > 0 {
      let compact = foldedMiniFrame ?? frame
      foldedMiniFrame = compact
      let area = screen.visibleFrame
      let height = min(area.height, compact.height + (rows == 1 ? 54 : 94) + CGFloat(min(5, rows)) * 48)
      target = NSRect(x: compact.minX, y: max(area.minY, compact.maxY - height),
                      width: compact.width, height: height)
    } else {
      guard let previous = foldedMiniFrame else { return }
      foldedMiniFrame = nil
      target = previous
    }
    minSize = NSSize(width: 320, height: 132)
    maxSize = NSSize(width: 640, height: target.height)
    minSize = NSSize(width: 320, height: target.height)
    setPlayerFrame(constrainFrameRect(target, to: screen))
  }

  // 辅助键盘可能只在按键事件上携带修饰键。仅文稿查找框接收组合键，组词时交还输入法。
  private func handleTranscriptShortcut(_ event: NSEvent) -> Bool {
    guard playerActive, transcriptSearchActive, event.type == .keyDown,
          attachedSheet == nil, let channel = playerWindow,
          (firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
    let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
    let enter = [kVK_Return, kVK_ANSI_KeypadEnter].contains(Int(event.keyCode))
    let find = (flags == .command || flags == [.command, .shift]) &&
      event.characters(byApplyingModifiers: .command)?.lowercased() == "g"
    guard (enter && flags == .shift) || find else { return false }
    if !event.isARepeat {
      channel.invokeMethod("command", arguments: flags.contains(.shift) ? "previousMatch" : "nextMatch")
    }
    return true
  }

  // Flutter 判定画面上的鼠标拖动后，把原始按下事件交给窗口服务器。
  // 不截获点击，控制栏、进度条、字幕和触控板手势仍由各自的组件处理。
  override func sendEvent(_ event: NSEvent) {
    if handleTranscriptShortcut(event) { return }
    if playerActive {
      if event.type == .leftMouseDown { mouseDownEvent = event }
      if event.type == .leftMouseUp { mouseDownEvent = nil }
    }
    super.sendEvent(event)
  }

  @objc private func userResizing() {
    miniBeforeTranscript = nil
    if playerActive && miniRestore == nil && frameBeforeAudio == nil &&
        !changingFullscreen && !styleMask.contains(.fullScreen) {
      manuallySized = true
    }
  }

  func windowDidEndLiveResize(_ notification: Notification) {
    guard frameBeforeAudio != nil, miniRestore == nil, !changingFullscreen,
          !styleMask.contains(.fullScreen) else { return }
    let defaults = UserDefaults.standard
    defaults.set(Double(frame.width), forKey: "player.audioWindow.width")
    defaults.set(Double(frame.height), forKey: "player.audioWindow.height")
  }

  private func fitAudio() -> Bool {
    guard playerActive, miniRestore == nil, picture == nil, !changingFullscreen,
          !styleMask.contains(.fullScreen), !inLiveResize, !isMiniaturized,
          let screen else { return false }
    if frameBeforeAudio != nil { return true }
    let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
    let defaults = UserDefaults.standard
    let w = CGFloat(defaults.double(forKey: "player.audioWindow.width"))
    let h = CGFloat(defaults.double(forKey: "player.audioWindow.height"))
    let width = min(w >= 320 ? w : 720, area.width)
    let height = min(h >= 180 ? h : 384, area.height)
    frameBeforeAudio = frame
    if libraryFrame == nil { libraryFrame = frame }
    let target = NSRect(
      x: min(max(area.minX, (frame.midX - width / 2).rounded()), area.maxX - width),
      y: min(max(area.minY, (frame.midY - height / 2).rounded()), area.maxY - height),
      width: width, height: height)
    setPlayerFrame(target)
    return true
  }

  // 只在打开影片时适配一次，不设置 NSWindow.aspectRatio，用户仍可自由缩放。
  // 用同一份初始面积算横屏和竖屏，反复换片不会把窗口越缩越小。
  private func fitVideo(_ ratio: Double, requested: Bool) -> Bool {
    guard ratio.isFinite, ratio > 0, miniRestore == nil, picture == nil,
          !changingFullscreen, !styleMask.contains(.fullScreen),
          !inLiveResize, !isMiniaturized, let screen = screen else { return false }
    if let previous = frameBeforeAudio {
      frameBeforeAudio = nil
      if manuallySized && !requested {
        setPlayerFrame(constrainFrameRect(previous, to: screen))
        return true
      }
    }
    guard requested || (!manuallySized && !isZoomed) else { return false }
    let area = screen.visibleFrame.insetBy(dx: 12, dy: 12)
    if requested { manuallySized = false }
    if libraryFrame == nil { libraryFrame = frame }
    let base = requested ? frame : (libraryFrame ?? frame)
    let aspect = CGFloat(ratio)
    let ideal = sqrt(base.width * base.height * aspect)
    let width = min(max(ideal, 340, 210 * aspect), area.width, area.height * aspect)
    // 极端长宽比保留少量黑边，确保仍能操作播放栏。
    let size = NSSize(width: max(320, width.rounded()), height: max(180, (width / aspect).rounded()))
    let origin = NSPoint(
      x: min(max(area.minX, (frame.midX - size.width / 2).rounded()), area.maxX - size.width),
      y: min(max(area.minY, (frame.midY - size.height / 2).rounded()), area.maxY - size.height))
    let target = NSRect(origin: origin, size: size)
    setPlayerFrame(target)
    return true
  }

  private func endWindowFit() {
    defer {
      frameBeforeAudio = nil
      libraryFrame = nil
      manuallySized = false
    }
    guard let original = manuallySized ? frameBeforeAudio : libraryFrame, !changingFullscreen,
          !styleMask.contains(.fullScreen), !isZoomed, let screen = screen else { return }
    setPlayerFrame(constrainFrameRect(original, to: screen))
  }

  private var fileMenu: FlutterMethodChannel?
  private var timelineMenu: FlutterMethodChannel?
  private var timelineCommands: [NSMenuItem] = []

  func filesAvailable() {
    fileMenu?.invokeMethod("filesAvailable", arguments: nil)
  }

  private var playerMenus: [NSMenuItem] = []
  private var mediaShortcuts: [NSMenuItem] = []
  private weak var editorJump: NSMenuItem?
  private weak var playbackJump: NSMenuItem?
  private weak var editorFind: NSMenuItem?
  private weak var transcriptFind: NSMenuItem?

  private func showPlayerMenus(_ active: Bool) {
    // AppKit 会清空重复的快捷键，先释放当前页面的 ⌘J 和 ⌘F 再交给新页面。
    if active {
      editorJump?.keyEquivalent = ""
      editorFind?.keyEquivalent = ""
    } else {
      playbackJump?.keyEquivalent = ""
      transcriptFind?.keyEquivalent = ""
    }
    playerMenus.forEach { $0.isHidden = !active }
    if active {
      playbackJump?.keyEquivalent = "j"
      transcriptFind?.keyEquivalent = "f"
    } else {
      editorJump?.keyEquivalent = "j"
      editorFind?.keyEquivalent = "f"
    }
  }

  // Flutter 未处理的 Esc 会交回 NSWindow。AppKit 可能在处理它时再生成一个
  // Esc 等效按键，不能把它重新送进 Flutter 的响应链。
  private var forwardingEscape = false

  override func keyDown(with event: NSEvent) {
    guard Int(event.keyCode) == kVK_Escape else {
      super.keyDown(with: event)
      return
    }
    forwardingEscape = true
    defer { forwardingEscape = false }
    super.keyDown(with: event)
  }

  // macOS 可能把带 Command 的按键先交给 Flutter 的单键快捷键。
  // 只优先派发本窗口已显示的媒体菜单命令，保留系统的编辑快捷键。
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if forwardingEscape && Int(event.keyCode) == kVK_Escape { return false }
    if handleTranscriptShortcut(event) { return true }
    let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
    // 辅助键盘的修饰键可能晚于 F 到达 Flutter。先识别系统全屏键，避免误开文稿。
    if playerActive, flags == [.control, .command], attachedSheet == nil,
       event.characters(byApplyingModifiers: .command)?.lowercased() == "f" {
      if !event.isARepeat && !changingFullscreen {
        playerWindow?.invokeMethod("command", arguments: "fullscreen")
      }
      return true
    }
    guard flags == .command || flags == [.command, .shift] else {
      return super.performKeyEquivalent(with: event)
    }
    // 输入法或辅助键盘送出的事件可能没有字符。按当前键盘布局还原按键，
    // Shift 单独匹配菜单修饰键，以免与同键的另一条命令混淆。
    let key: String?
    switch Int(event.keyCode) {
    case kVK_LeftArrow:
      key = String(NSEvent.SpecialKey.leftArrow.unicodeScalar)
    case kVK_RightArrow:
      key = String(NSEvent.SpecialKey.rightArrow.unicodeScalar)
    default:
      key = (event.characters(byApplyingModifiers: .command)
        ?? event.charactersIgnoringModifiers)?.lowercased()
    }
    if firstResponder is NSTextView { return super.performKeyEquivalent(with: event) }
    // 剪辑页暂时接管系统撤销键。文本框、模态窗口和其他页面保留系统行为。
    if key == "z", timelineCommands.first?.isHidden == false, attachedSheet == nil {
      if !event.isARepeat {
        timelineMenu?.invokeMethod("command", arguments:
          flags.contains(.shift) ? "timeline.redo" : "timeline.undo")
      }
      return true
    }
    // 先交给 AppKit 最小化，避免 Flutter 在修饰键事件到达前把 ⌘M 当作静音。
    if playerActive && flags == .command && key == "m" {
      if !event.isARepeat && !changingFullscreen && !styleMask.contains(.fullScreen) {
        performMiniaturize(nil)
      }
      return true
    }
    // 在窗口层统一处理片库快捷键，避免 Flutter 先收到数字键、后收到 Command。
    // 播放器仍用 ⌘F 查找文稿，原生文本框保留系统快捷键。
    if !playerActive && flags == .command, let files = fileMenu, let key = key,
       let command = ["f": "file.find", "1": "file.grid", "2": "file.list"][key] {
      if !event.isARepeat { files.invokeMethod("command", arguments: command) }
      return true
    }
    if let item = mediaShortcuts.first(where: {
      $0.keyEquivalent.lowercased() == key && $0.keyEquivalentModifierMask == flags &&
        !$0.isHiddenOrHasHiddenAncestor && $0.isEnabled
    }) {
      if !event.isARepeat { mediaCommand(item) }
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  // 保留系统的编辑、窗口和服务菜单。文件入口常驻，播放与字幕只在打开媒体后出现。
  private func installMediaMenus() {
    guard let main = NSApp.mainMenu, playerMenus.isEmpty else { return }
    func editorShortcut(in menu: NSMenu, key: String, action: Selector) -> NSMenuItem? {
      for item in menu.items {
        if item.action == action, item.keyEquivalent == key,
           item.keyEquivalentModifierMask == .command {
          return item
        }
        if let submenu = item.submenu,
           let match = editorShortcut(in: submenu, key: key, action: action) { return match }
      }
      return nil
    }
    editorJump = editorShortcut(in: main, key: "j",
                                action: #selector(NSResponder.centerSelectionInVisibleArea(_:)))
    editorFind = editorShortcut(in: main, key: "f",
                                action: #selector(NSTextView.performFindPanelAction(_:)))

    func menu(_ title: String, _ index: Int, player: Bool = true) -> NSMenu {
      let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
      let submenu = NSMenu(title: title)
      item.submenu = submenu
      main.insertItem(item, at: min(index, main.items.count))
      if player {
        item.isHidden = true
        playerMenus.append(item)
      }
      return submenu
    }
    @discardableResult
    func command(_ menu: NSMenu, _ title: String, _ name: String, key: String = "",
                 shift: Bool = false) -> NSMenuItem {
      let item = menu.addItem(
        withTitle: title, action: #selector(mediaCommand(_:)), keyEquivalent: key)
      item.target = self
      item.representedObject = name
      if !key.isEmpty {
        item.keyEquivalentModifierMask = shift ? [.command, .shift] : [.command]
        mediaShortcuts.append(item)
      }
      return item
    }

    let file = menu("文件", 1, player: false)
    command(file, "打开文件播放…", "file.open", key: "o")
    command(file, "打开网址…", "file.stream", key: "o", shift: true)
    timelineCommands = [
      command(file, "保存剪辑工程", "timeline.save", key: "s"),
      command(file, "剪辑工程另存为…", "timeline.saveAs", key: "s", shift: true),
    ]
    timelineCommands.forEach { $0.isHidden = true }
    file.addItem(.separator())
    command(file, "加入影视库…", "file.import")
    command(file, "打开剪辑工程…", "file.project")
    command(file, "识别模型…", "file.models")
    file.addItem(.separator())
    file.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)),
                 keyEquivalent: "w")
    if let preferences = main.items.first?.submenu?.items.first(where: { $0.keyEquivalent == "," }) {
      preferences.title = "设置…"
      preferences.target = self
      preferences.action = #selector(mediaCommand(_:))
      preferences.representedObject = "file.settings"
      // 这个 XIB 占位项在第一次打开应用菜单前可能仍处于禁用状态。
      preferences.isEnabled = true
      mediaShortcuts.append(preferences)
    }

    let playback = menu("播放", 3)
    command(playback, "播放 / 暂停", "play")
    command(playback, "上一项", "previousItem", key: String(NSEvent.SpecialKey.leftArrow.unicodeScalar))
    command(playback, "下一项", "nextItem", key: String(NSEvent.SpecialKey.rightArrow.unicodeScalar))
    command(playback, "后退 5 秒", "back")
    command(playback, "前进 5 秒", "forward")
    let jump = command(playback, "跳转至…", "jump")
    playbackJump = jump
    mediaShortcuts.append(jump)
    playback.addItem(.separator())
    command(playback, "上一帧", "previousFrame")
    command(playback, "下一帧", "nextFrame")
    command(playback, "减速", "slower")
    command(playback, "恢复正常速度", "normal")
    command(playback, "加速", "faster")
    command(playback, "静音 / 取消静音", "mute")
    playback.addItem(.separator())
    command(playback, "播放列表", "playlist")
    command(playback, "存为片段", "saveClip", key: "b")
    command(playback, "画面与音频设置", "options")
    command(playback, "影院 / 工作室", "mode")
    fitMenu = command(playback, "窗口适配画面", "fitVideo", key: "0")
    controlsMenu = command(playback, "隐藏播放控件", "toggleControls")
    resetControlsMenu = command(playback, "还原控制栏位置", "resetControls")
    controlsMenu?.isHidden = true
    resetControlsMenu?.isHidden = true
    pictureMenu = command(playback, "进入画中画", "picture", key: "p", shift: true)
    pinMenu = command(playback, "窗口置顶", "pin", key: "t", shift: true)
    playingPinMenu = command(playback, "仅播放时置顶", "pinPlaying")
    fullscreenMenu = command(playback,
      styleMask.contains(.fullScreen) ? "退出全屏" : "进入全屏", "fullscreen")

    let captions = menu("字幕", 4)
    command(captions, "文稿", "transcript")
    let find = command(captions, "在文稿中查找…", "findTranscript")
    transcriptFind = find
    mediaShortcuts.append(find)
    command(captions, "字幕样式", "style")
    command(captions, "字幕与识别选项", "captions")
    command(captions, "切换字幕显示", "display")
    captions.addItem(.separator())
    command(captions, "导入字幕…", "import")
    command(captions, "导出字幕…", "export")
  }

  @objc private func mediaCommand(_ item: NSMenuItem) {
    guard let command = item.representedObject as? String else { return }
    if command.hasPrefix("timeline.") {
      if attachedSheet == nil { timelineMenu?.invokeMethod("command", arguments: command) }
      return
    }
    if command.hasPrefix("file."), attachedSheet != nil { return }
    let target = command.hasPrefix("file.") ? fileMenu : playerWindow
    target?.invokeMethod("command", arguments: command)
  }

  @objc private func fullscreenChanging() {
    miniBeforeTranscript = nil
    changingFullscreen = true
    setPlayerButtonsHidden(false)
    applyWindowLevel()
  }

  @objc private func fullscreenChanged() {
    changingFullscreen = false
    fullscreenMenu?.title = styleMask.contains(.fullScreen) ? "退出全屏" : "进入全屏"
    applyWindowLevel()
    playerWindow?.invokeMethod("fullscreenChanged", arguments: styleMask.contains(.fullScreen))
  }

  // 系统取消空间切换时没有正常的 didEnter/didExit 通知，也必须释放切换状态。
  func windowDidFailToEnterFullScreen(_ window: NSWindow) {
    fullscreenChanged()
    playerWindow?.invokeMethod("fullscreenFailed", arguments: "enter")
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    fullscreenChanged()
    playerWindow?.invokeMethod("fullscreenFailed", arguments: "exit")
  }
}

/// 只在播放器有媒体时接管本应用的系统命令。离开后移除每个 target，
/// 避免重复进入播放器时一次按键触发多次，也不监听全局键盘事件。
private final class SystemPlayback {
  private var targets: [(MPRemoteCommand, Any)] = []

  private func install(_ channel: FlutterMethodChannel) {
    let center = MPRemoteCommandCenter.shared()
    func bind(_ command: MPRemoteCommand, _ action: String) {
      command.isEnabled = true
      let target = command.addTarget { [weak self, weak channel] event in
        var args: [String: Any] = ["action": action]
        if let seek = event as? MPChangePlaybackPositionCommandEvent {
          args["seconds"] = seek.positionTime
        } else if let skip = event as? MPSkipIntervalCommandEvent {
          args["seconds"] = action == "back" ? -skip.interval : skip.interval
        }
        DispatchQueue.main.async {
          guard let self = self, !self.targets.isEmpty else { return }
          channel?.invokeMethod("remoteCommand", arguments: args)
        }
        return .success
      }
      targets.append((command, target))
    }
    bind(center.playCommand, "play")
    bind(center.pauseCommand, "pause")
    bind(center.togglePlayPauseCommand, "toggle")
    bind(center.previousTrackCommand, "previousItem")
    bind(center.nextTrackCommand, "nextItem")
    center.skipForwardCommand.preferredIntervals = [5]
    center.skipBackwardCommand.preferredIntervals = [5]
    bind(center.skipForwardCommand, "forward")
    bind(center.skipBackwardCommand, "back")
    bind(center.changePlaybackPositionCommand, "seek")
  }

  func update(_ info: [String: Any], channel: FlutterMethodChannel) {
    guard let title = info["title"] as? String else { return }
    if targets.isEmpty { install(channel) }
    let commands = MPRemoteCommandCenter.shared()
    let playing = info["playing"] as? Bool == true
    let duration = info["duration"] as? Double ?? 0
    commands.previousTrackCommand.isEnabled = info["previous"] as? Bool == true
    commands.nextTrackCommand.isEnabled = info["next"] as? Bool == true
    commands.changePlaybackPositionCommand.isEnabled = duration > 0
    commands.skipForwardCommand.isEnabled = duration > 0
    commands.skipBackwardCommand.isEnabled = duration > 0
    let center = MPNowPlayingInfoCenter.default()
    let type: MPNowPlayingInfoMediaType = info["audio"] as? Bool == true ? .audio : .video
    var metadata: [String: Any] = [
      MPMediaItemPropertyTitle: title,
      MPNowPlayingInfoPropertyMediaType: type.rawValue,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: info["position"] as? Double ?? 0,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? (info["rate"] as? Double ?? 1) : 0.0,
    ]
    if duration > 0 { metadata[MPMediaItemPropertyPlaybackDuration] = duration }
    center.nowPlayingInfo = metadata
    let state: MPNowPlayingPlaybackState = playing ? .playing : .paused
    if center.playbackState != state { center.playbackState = state }
  }

  func stop() {
    guard !targets.isEmpty else { return }
    for (command, target) in targets {
      command.removeTarget(target)
      command.isEnabled = false
    }
    targets.removeAll()
    let center = MPNowPlayingInfoCenter.default()
    center.playbackState = .stopped
    center.nowPlayingInfo = nil
  }
}

/// 大模型在后台分块计算摘要。预期值和损坏判定仍由 ModelManager 统一管理。
private enum ModelIntegrityChannel {
  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "vsasr/model_integrity", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "sha256", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.global(qos: .userInitiated).async {
        let digest = try? sha256(path)
        DispatchQueue.main.async { result(digest) }
      }
    }
  }

  private static func sha256(_ path: String) throws -> String {
    let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    defer { try? file.close() }
    var hash = SHA256()
    while true {
      // 不让 FileHandle 返回的临时 NSData 在队列的自动释放池内积满整个模型。
      let done = try autoreleasepool {
        guard let chunk = try file.read(upToCount: 1024 * 1024), !chunk.isEmpty else {
          return true
        }
        hash.update(data: chunk)
        return false
      }
      if done { break }
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
  }
}

/// 原生音频解码：任意 AVFoundation 能读的容器 → 16 kHz / 单声道 / float32。
///
/// 对应 Dart 侧 `lib/src/audio/audio_decoder.dart` 的 `vsasr/audio_decoder` 通道。
/// Python 端这一步是调 ffmpeg；Dart 侧没有可用的 ffmpeg 封装
/// （`ffmpeg_kit_flutter` 已弃养且不支持 Windows），故三端各写一份原生解码。
///
/// 代码放在本文件而不是单独的 `.swift`：新增源文件必须同时改 Xcode 的
/// `project.pbxproj`，手改容易把工程文件弄坏。等有 Xcode 时再拆出去。
enum AudioDecoderChannel {
  static let name = "vsasr/audio_decoder"

  /// 模型要求的采样率，与 Dart 的 `kSampleRate` 一致。
  static let targetSampleRate = 16000.0
  private static let sessionsLock = NSLock()
  private static var sessions: [String: StreamingDecoder] = [:]

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: name, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard [
        "decodeToPcm16k",
        "decodePcm16kChunk",
        "openPcm16kStream",
        "readPcm16kStream",
        "closePcm16kStream",
      ].contains(call.method) else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let arguments = call.arguments as? [String: Any] else {
        result(FlutterError(code: "BAD_ARGS", message: "缺少 path 参数", details: nil))
        return
      }
      if call.method == "closePcm16kStream" {
        guard let sessionId = arguments["sessionId"] as? String else {
          result(FlutterError(code: "BAD_ARGS", message: "缺少 sessionId 参数", details: nil))
          return
        }
        removeSession(sessionId)?.cancel()
        result(nil)
        return
      }
      // 解一段几十分钟的音轨会占满主线程，必须挪到后台队列。
      let track = AudioSelection(
        index: (arguments["audioTrackIndex"] as? NSNumber)?.intValue ?? 0,
        sourceId: (arguments["audioTrackSourceId"] as? NSNumber)?.int32Value)
      DispatchQueue.global(qos: .userInitiated).async {
        do {
          if call.method == "openPcm16kStream" {
            guard let path = arguments["path"] as? String else {
              throw DecodeError.invalidArguments
            }
            let startMs = (arguments["startMs"] as? NSNumber)?.doubleValue ?? 0
            guard startMs >= 0 else { throw DecodeError.invalidRange }
            let sessionId = UUID().uuidString
            storeSession(
              try StreamingDecoder(path: path, track: track, startSeconds: startMs / 1000.0),
              id: sessionId)
            DispatchQueue.main.async { result(sessionId) }
          } else if call.method == "readPcm16kStream" {
            guard let sessionId = arguments["sessionId"] as? String,
                  let maxSamples = arguments["maxSamples"] as? NSNumber,
                  maxSamples.intValue > 0,
                  let session = session(sessionId)
            else {
              throw DecodeError.invalidSession
            }
            let decoded = try session.read(maxSamples: maxSamples.intValue)
            if decoded.eof { _ = removeSession(sessionId) }
            DispatchQueue.main.async {
              result([
                "pcm": FlutterStandardTypedData(bytes: decoded.pcm),
                "eof": decoded.eof,
              ])
            }
          } else if call.method == "decodePcm16kChunk" {
            guard let path = arguments["path"] as? String else {
              throw DecodeError.invalidArguments
            }
            guard let startMs = arguments["startMs"] as? NSNumber,
                  let durationMs = arguments["durationMs"] as? NSNumber,
                  startMs.int64Value >= 0,
                  durationMs.int64Value > 0
            else {
              throw DecodeError.invalidRange
            }
            let decoded = try decodeChunk(
              path: path,
              track: track,
              startSeconds: startMs.doubleValue / 1000.0,
              durationSeconds: durationMs.doubleValue / 1000.0)
            DispatchQueue.main.async {
              result([
                "pcm": FlutterStandardTypedData(bytes: decoded.pcm),
                "eof": decoded.eof,
              ])
            }
          } else {
            guard let path = arguments["path"] as? String else {
              throw DecodeError.invalidArguments
            }
            let pcm = try decode(path: path, track: track, timeRange: nil, allowEmpty: false)
            DispatchQueue.main.async { result(FlutterStandardTypedData(bytes: pcm)) }
          }
        } catch {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: (error as? DecodeError) == .trackUnavailable
                  ? "AUDIO_TRACK_UNAVAILABLE" : "DECODE_FAILED",
                message: error.localizedDescription,
                details: arguments["path"] ?? arguments["sessionId"]))
          }
        }
      }
    }
  }

  private static func storeSession(_ session: StreamingDecoder, id: String) {
    sessionsLock.lock()
    sessions[id] = session
    sessionsLock.unlock()
  }

  private static func session(_ id: String) -> StreamingDecoder? {
    sessionsLock.lock()
    defer { sessionsLock.unlock() }
    return sessions[id]
  }

  private static func removeSession(_ id: String) -> StreamingDecoder? {
    sessionsLock.lock()
    defer { sessionsLock.unlock() }
    return sessions.removeValue(forKey: id)
  }

  private struct AudioSelection {
    let index: Int
    let sourceId: Int32?

    func resolve(in asset: AVAsset) throws -> AVAssetTrack {
      let tracks = asset.tracks(withMediaType: .audio)
      guard !tracks.isEmpty else { throw DecodeError.noAudioTrack }
      // AVFoundation 可能省略不支持的流。顺序不一致时交给 FFmpeg 按原始流序号读。
      guard tracks.indices.contains(index),
            sourceId == nil || tracks[index].trackID == sourceId
      else { throw DecodeError.trackUnavailable }
      return tracks[index]
    }
  }

  private final class StreamingDecoder {
    private let reader: AVAssetReader
    private let output: AVAssetReaderAudioMixOutput
    private var reachedEnd = false

    init(path: String, track: AudioSelection, startSeconds: Double = 0) throws {
      let asset = AVURLAsset(url: URL(fileURLWithPath: path))
      let audio = try track.resolve(in: asset)
      let assetSeconds = CMTimeGetSeconds(asset.duration)
      reader = try AVAssetReader(asset: asset)
      let settings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: targetSampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
      ]
      output = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: settings)
      guard reader.canAdd(output) else { throw DecodeError.unsupportedFormat }
      reader.add(output)
      if assetSeconds.isFinite && startSeconds >= assetSeconds {
        reachedEnd = true
      } else {
        if startSeconds > 0 {
          let start = CMTime(seconds: startSeconds, preferredTimescale: 1_000_000)
          reader.timeRange = CMTimeRange(start: start, duration: CMTimeSubtract(asset.duration, start))
        }
        guard reader.startReading() else {
          throw reader.error ?? DecodeError.unsupportedFormat
        }
      }
    }

    func read(maxSamples: Int) throws -> (pcm: Data, eof: Bool) {
      if reachedEnd { return (Data(), true) }
      var pcm = Data()
      let maxBytes = maxSamples * MemoryLayout<Float>.size
      while pcm.count < maxBytes {
        guard let buffer = output.copyNextSampleBuffer() else {
          reachedEnd = true
          break
        }
        defer { CMSampleBufferInvalidate(buffer) }
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
        let length = CMBlockBufferGetDataLength(block)
        if length <= 0 { continue }
        var chunk = Data(count: length)
        let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
          guard let base = raw.baseAddress else {
            return kCMBlockBufferBadPointerParameterErr
          }
          return CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: length, destination: base)
        }
        guard status == kCMBlockBufferNoErr else { throw DecodeError.copyFailed }
        pcm.append(chunk)
      }
      if reader.status == .failed {
        throw reader.error ?? DecodeError.unsupportedFormat
      }
      reachedEnd = reachedEnd || reader.status == .completed
      return (pcm, reachedEnd)
    }

    func cancel() {
      if reader.status == .reading { reader.cancelReading() }
    }
  }

  private static func decodeChunk(
    path: String,
    track: AudioSelection,
    startSeconds: Double,
    durationSeconds: Double
  ) throws -> (pcm: Data, eof: Bool) {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let assetSeconds = CMTimeGetSeconds(asset.duration)
    if assetSeconds.isFinite && startSeconds >= assetSeconds {
      return (Data(), true)
    }
    let range = CMTimeRange(
      start: CMTime(seconds: startSeconds, preferredTimescale: 1_000_000),
      duration: CMTime(seconds: durationSeconds, preferredTimescale: 1_000_000))
    let pcm = try decode(path: path, track: track, timeRange: range, allowEmpty: true)
    let eof = assetSeconds.isFinite && startSeconds + durationSeconds >= assetSeconds
    return (pcm, eof)
  }

  private static func decode(
    path: String,
    track: AudioSelection,
    timeRange: CMTimeRange?,
    allowEmpty: Bool
  ) throws -> Data {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let audio = try track.resolve(in: asset)

    let reader = try AVAssetReader(asset: asset)
    let settings: [String: Any] = [
      AVFormatIDKey: kAudioFormatLinearPCM,
      AVSampleRateKey: targetSampleRate,
      AVNumberOfChannelsKey: 1,
      AVLinearPCMBitDepthKey: 32,
      AVLinearPCMIsFloatKey: true,
      AVLinearPCMIsBigEndianKey: false,
      AVLinearPCMIsNonInterleaved: false,
    ]
    // 用 AudioMix 而不是单轨输出：多声道由 AVFoundation 按标准矩阵混成单声道，
    // 重采样也一并交给它，不自己写插值 —— 这是选原生解码而非纯 Dart 的主要理由。
    // 只混合选中音轨的声道，避免混入另一种语言。
    let output = AVAssetReaderAudioMixOutput(audioTracks: [audio], audioSettings: settings)
    guard reader.canAdd(output) else { throw DecodeError.unsupportedFormat }
    reader.add(output)
    if let timeRange { reader.timeRange = timeRange }
    guard reader.startReading() else { throw reader.error ?? DecodeError.unsupportedFormat }

    var pcm = Data()
    while let buffer = output.copyNextSampleBuffer() {
      if let block = CMSampleBufferGetDataBuffer(buffer) {
        let length = CMBlockBufferGetDataLength(block)
        if length > 0 {
          var chunk = Data(count: length)
          let status = chunk.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return kCMBlockBufferBadPointerParameterErr }
            return CMBlockBufferCopyDataBytes(
              block, atOffset: 0, dataLength: length, destination: base)
          }
          guard status == kCMBlockBufferNoErr else { throw DecodeError.copyFailed }
          pcm.append(chunk)
        }
      }
      CMSampleBufferInvalidate(buffer)
    }

    if reader.status == .failed { throw reader.error ?? DecodeError.unsupportedFormat }
    if !allowEmpty && pcm.isEmpty { throw DecodeError.emptyTrack }
    return pcm
  }

  enum DecodeError: LocalizedError {
    case noAudioTrack
    case trackUnavailable
    case unsupportedFormat
    case copyFailed
    case emptyTrack
    case invalidRange
    case invalidArguments
    case invalidSession

    var errorDescription: String? {
      switch self {
      case .noAudioTrack: return "文件里没有音轨"
      case .trackUnavailable: return "系统无法定位所选音轨"
      case .unsupportedFormat: return "系统无法解码该格式（mkv / webm 需先转码）"
      case .copyFailed: return "读取解码结果失败"
      case .emptyTrack: return "音轨为空"
      case .invalidRange: return "分块解码时间范围无效"
      case .invalidArguments: return "解码参数无效"
      case .invalidSession: return "持续解码会话不存在或已经结束"
      }
    }
  }
}
