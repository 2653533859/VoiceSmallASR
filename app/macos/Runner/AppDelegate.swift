import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  // Finder 和 Dock 在 Flutter 首帧之前也能送来文件。每次打开保留为一批，
  // 等主页准备好再取，避免热启动换片与前一次打开交错。
  private var openBatches: [[String]] = []
  var hasOpenFiles: Bool { !openBatches.isEmpty }

  // Flutter 的 macOS 退出处理器在等待 Dart 回答期间已将 shouldTerminate
  // 设为真，第二次 ⌘Q 可能直接退出。先在 AppKit 合并请求，只放行批准后的那一次。
  private enum Termination { case idle, waiting, approved }
  private var termination = Termination.idle

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    switch termination {
    case .approved: return .terminateNow
    case .waiting: return .terminateCancel
    case .idle: break
    }
    guard let window = mainFlutterWindow,
          let view = window.contentViewController as? FlutterViewController else {
      return .terminateNow
    }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    termination = .waiting
    let channel = FlutterMethodChannel(
      name: "vsasr/termination", binaryMessenger: view.engine.binaryMessenger)
    channel.invokeMethod("requestExit", arguments: nil) { [weak self] reply in
      guard let self else { return }
      // 尚未进入 Dart 入口时没有工程，正常运行期间必须等所有观察者明确同意。
      let allowed = reply as? Bool == true || (reply as AnyObject?) === FlutterMethodNotImplemented
      self.termination = allowed ? .approved : .idle
      if allowed { sender.terminate(self) }
    }
    return .terminateCancel
  }

  func takeOpenFiles() -> [String] {
    openBatches.isEmpty ? [] : openBatches.removeFirst()
  }

  override func application(_ application: NSApplication, open urls: [URL]) {
    let other = urls.filter { !$0.isFileURL }
    if !other.isEmpty { super.application(application, open: other) }
    let paths = urls.filter(\.isFileURL).map(\.path)
    guard !paths.isEmpty else { return }
    openBatches.append(paths)
    guard let window = mainFlutterWindow as? MainFlutterWindow else { return }
    if window.isMiniaturized { window.deminiaturize(nil) }
    window.makeKeyAndOrderFront(nil)
    window.filesAvailable()
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
