import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

/// 選單列的「佇列」：列出佇列能用的鍵，也能用滑鼠點。內容由 Dart 給
/// （lib/platform/queue_menu.dart），點了把 id 送回去。
///
/// 只列出按鍵、不攔：選單打開時才掛上，關著的時候 ↩ 與 Delete 照舊進 Flutter，焦點不在
/// 佇列時（例如在搜尋欄打字）意思才不會變。
final class QueueMenu: NSObject, NSMenuDelegate {
  let item = NSMenuItem()
  private let menu = NSMenu()
  private var keys: [String] = []
  private var isOpen = false
  private let channel: FlutterMethodChannel

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "fmp/queue_menu", binaryMessenger: messenger)
    super.init()
    menu.delegate = self
    menu.autoenablesItems = false
    item.submenu = menu
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "set", let args = call.arguments as? [String: Any] else {
        return result(FlutterMethodNotImplemented)
      }
      self?.show(args)
      result(nil)
    }
  }

  func show(_ args: [String: Any]) {
    item.title = args["title"] as? String ?? ""
    menu.title = item.title
    menu.removeAllItems()
    keys = []
    for entry in args["items"] as? [[String: Any]] ?? [] {
      let row = NSMenuItem(
        title: entry["title"] as? String ?? "", action: #selector(pick), keyEquivalent: "")
      keys.append(entry["key"] as? String ?? "")
      row.keyEquivalentModifierMask = entry["option"] as? Bool == true ? .option : []
      row.isEnabled = entry["enabled"] as? Bool ?? false
      row.representedObject = entry["id"]
      row.target = self
      menu.addItem(row)
    }
    if isOpen { menuWillOpen(menu) }
    guard item.menu == nil, let main = NSApp.mainMenu else { return }
    let window = main.items.firstIndex { $0.submenu === NSApp.windowsMenu }
    main.insertItem(item, at: window ?? main.numberOfItems)
  }

  @objc private func pick(_ sender: NSMenuItem) {
    channel.invokeMethod("pick", arguments: sender.representedObject)
  }

  func menuWillOpen(_ menu: NSMenu) {
    isOpen = true
    for (row, key) in zip(menu.items, keys) { row.keyEquivalent = key }
  }

  func menuDidClose(_ menu: NSMenu) {
    isOpen = false
    for row in menu.items { row.keyEquivalent = "" }
  }
}
