import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Dart 給的燈位（lib/platform/traffic_lights.dart）：第一顆按鈕的左上角，從視窗左上量。
  /// 每種寬度與每一頁都是同一個位置。還沒送來之前是 nil，三顆藏著。
  private(set) var trafficLightsOrigin: NSPoint?

  override func awakeFromNib() {
    // 視窗快速來回縮放時引擎會拿錯尺寸的畫布而閃退，建 Flutter 視圖前先補上檢查（事實 M17）。
    BackBufferCacheSizeCheck.install()
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    // 標題列透明、內容延伸到它底下：紅綠燈疊在側欄頂端，側欄讓出位置
    // （lib/platform/window_chrome.dart）。標題列的點擊照樣進 Flutter，所以
    // 拖動視窗由 Flutter 經 fmp/window 頻道叫回來（lib/platform/window_drag.dart）。
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.styleMask.insert(.fullSizeContentView)
    // 可以縮到手機的大小（brief〈介面〉）；窄於 600 時整套換成手機的畫面。
    self.contentMinSize = NSSize(width: 360, height: 560)

    let channel = FlutterMethodChannel(
      name: "fmp/window",
      binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "startDrag":
        if let event = NSApp.currentEvent { self?.performDrag(with: event) }
        // 之後的放開由系統收走。
        self?.endPress()
        result(nil)
      case "zoom":
        self?.titleBarDoubleClicked()
        result(nil)
      case "setTrafficLights":
        if let args = call.arguments as? [String: Double], let x = args["x"], let y = args["y"] {
          self?.trafficLightsOrigin = NSPoint(x: x, y: y)
          self?.layoutTrafficLights()
        }
        // 順便回現在是不是全螢幕：Dart 起來以前送的它可能沒收到。
        result(self?.isFullScreen)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    self.channel = channel
    queueMenu = QueueMenu(messenger: flutterViewController.engine.binaryMessenger)
    self.delegate = self
    observeFrame()

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
    // Dart 畫完第一幀、給了燈位才露出來，別先在系統原位閃一下。
    for type in Self.lightTypes {
      standardWindowButton(type)?.isHidden = true
    }
  }

  private var channel: FlutterMethodChannel?
  private(set) var queueMenu: QueueMenu?

  // MARK: - 頂端的點擊

  /// 系統的標題列高度：離頂這麼多點以內的點擊，系統會自己處理雙擊（事實 M18）。
  private static let systemTitleBarHeight: CGFloat = 32
  /// 視窗邊緣留給系統拉大小的寬度。
  private static let resizeEdge: CGFloat = 5
  /// 正在轉給 Flutter 的那一下（按下到放開）。
  private var forwardingClick = false
  /// 最近一次按在紅綠燈那一塊。進出過全螢幕以後，系統會把縫裡的點擊轉給 Flutter，靠它認出
  /// 那不是頂端的空白處。
  private var pressedOnLights = false

  /// 標題列範圍的點擊一律直接給 Flutter，不經過系統的標題列：哪裡是按鈕、哪裡是空白只有
  /// Flutter 知道，雙擊與拖動也由它認（`lib/platform/window_drag.dart`），整個頂端才只有
  /// 一套處理。紅綠燈、視窗邊緣照舊給系統。
  override func sendEvent(_ event: NSEvent) {
    switch event.type {
    case .leftMouseDown:
      pressedOnLights = lightsBlock?.contains(event.locationInWindow) ?? false
      forwardingClick = isTitleBarClick(event)
      guard forwardingClick else { break }
      if !isKeyWindow { makeKeyAndOrderFront(nil) }
      contentViewController?.mouseDown(with: event)
      return
    case .leftMouseDragged where forwardingClick:
      contentViewController?.mouseDragged(with: event)
      return
    case .leftMouseUp where forwardingClick:
      forwardingClick = false
      contentViewController?.mouseUp(with: event)
      return
    default: break
    }
    super.sendEvent(event)
  }

  /// 收不到放開的那一下（開始拖視窗、視窗失去焦點）到此為止，也告訴 Flutter：不然它以為
  /// 還按著，會吃掉下一次點擊。放開的位置在視窗外，不算點到底下的按鈕。
  private func endPress() {
    forwardingClick = false
    guard
      let event = NSEvent.mouseEvent(
        with: .leftMouseUp, location: NSPoint(x: -10000, y: -10000), modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: windowNumber, context: nil,
        eventNumber: 0, clickCount: 1, pressure: 0)
    else { return }
    contentViewController?.mouseUp(with: event)
  }

  private func isTitleBarClick(_ event: NSEvent) -> Bool {
    guard !isFullScreenOrChanging, attachedSheet == nil else { return false }
    let point = event.locationInWindow
    let fromTop = frame.height - point.y
    guard fromTop >= Self.resizeEdge, fromTop < Self.systemTitleBarHeight,
      point.x >= Self.resizeEdge, point.x < frame.width - Self.resizeEdge
    else { return false }
    return !pressedOnLights
  }

  /// 三顆燈連同中間的縫，一整塊；藏著的時候是 nil。
  private var lightsBlock: NSRect? {
    let lights = Self.lightTypes.compactMap { standardWindowButton($0) }
      .filter { !$0.isHidden }
      .map { $0.convert($0.bounds, to: nil) }
    guard let first = lights.first else { return nil }
    return lights.reduce(first) { $0.union($1) }.insetBy(dx: -4, dy: -4)
  }

  // MARK: - 用動畫改大小

  /// 還在走的動畫有幾個；最後一個走完才算到了。
  private var resizeAnimations = 0

  /// 視窗要自己走到多大：Dart 的介面大小直接用目的地的那一級，不跟著動畫一級一級變
  /// （`lib/platform/interface_scale.dart`）。
  private func willAnimate(to size: NSSize) {
    resizeAnimations += 1
    channel?.invokeMethod(
      "resizingTo", arguments: ["width": Double(size.width), "height": Double(size.height)])
  }

  private func didAnimate() {
    resizeAnimations -= 1
    if resizeAnimations == 0 { channel?.invokeMethod("resizingTo", arguments: nil) }
  }

  /// 縮放（綠燈、選單、雙擊頂端）與放回去都走這裡，動畫走完才回來。
  override func setFrame(_ frameRect: NSRect, display flag: Bool, animate: Bool) {
    guard animate else { return super.setFrame(frameRect, display: flag, animate: animate) }
    willAnimate(to: frameRect.size)
    super.setFrame(frameRect, display: flag, animate: animate)
    didAnimate()
  }

  // MARK: - 雙擊頂端

  /// 系統設定「按兩下視窗標題列」（全域偏好）；測試換掉它，不動系統設定。
  var titleBarDoubleClickAction: () -> String? = {
    UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick")
  }
  /// 螢幕扣掉選單列與 Dock 的可用範圍；測試換掉它，當成 Dock 出現或隱藏。
  var visibleFrame: (NSScreen) -> NSRect = { $0.visibleFrame }
  /// 最大以前的位置與大小；再雙擊時放回去。紅綠燈、系統選單放大的也算，所以平常就記著。
  private(set) var restorableFrame: NSRect?
  /// 上次停下來時的大小，和那時的可用範圍（[noteFrame]）。
  private var settled: (size: NSSize, visible: NSRect)?

  /// Flutter 認出頂端空白處的雙擊。填滿與縮放都是放到最大，再雙擊放回原本的框：系統
  /// 「填滿」過的視窗，`performZoom` 放不回去（事實 M18），所以自己記。
  func titleBarDoubleClicked() {
    guard !isFullScreenOrChanging, !pressedOnLights else { return }
    switch titleBarDoubleClickAction() {
    case "None": return
    case "Minimize": performMiniaturize(nil)
    default:
      noteFrame()
      guard isMaximized else { return performZoom(nil) }
      // 放大前就這麼大（或一開 App 就最大）：沒有別的大小可以回去。
      guard let restorableFrame, let screen, !restorableFrame.size.isClose(to: frame.size)
      else { return }
      // 最大的時候可能被搬到別的螢幕，放回去時留在現在這一個。
      setFrame(reachable(restorableFrame, on: [screen]), display: true, animate: true)
    }
  }

  /// [frame] 和 [screens] 都沒有交集時，移到現在這個螢幕的中間。
  private func reachable(_ frame: NSRect, on screens: [NSScreen]) -> NSRect {
    guard !screens.contains(where: { visibleFrame($0).intersects(frame) }),
      let visible = screen.map(visibleFrame)
    else { return frame }
    return NSRect(
      x: visible.midX - frame.width / 2, y: visible.midY - frame.height / 2,
      width: frame.width, height: frame.height)
  }

  /// 系統「填滿」可以在四邊留縫，寬高各少約 20（事實 M18）；手動拉到四邊各差 20（各少
  /// 40）就不算最大。
  private static let maximizedSlack: CGFloat = 24

  /// 放到最大是多大：[screen] 的可用範圍；比視窗的最小大小還小時留著最小大小，貼齊上緣。
  private func fullFrame(on screen: NSScreen) -> NSRect {
    var full = visibleFrame(screen)
    let top = full.maxY
    full.size.width = max(full.width, contentMinSize.width)
    full.size.height = max(full.height, contentMinSize.height)
    full.origin.y = top - full.height
    return full
  }

  /// 最大只看現在的大小和現在這個螢幕放到最大差不多，不看位置，也不看以前記的。
  private var isMaximized: Bool {
    guard let full = screen.map(fullFrame) else { return false }
    return abs(frame.width - full.width) <= Self.maximizedSlack
      && abs(frame.height - full.height) <= Self.maximizedSlack
  }

  private func observeFrame() {
    for (name, object) in [
      (NSWindow.didResizeNotification, self), (NSWindow.didMoveNotification, self),
      // Dock 或解析度變了，視窗不一定會動。
      (NSApplication.didChangeScreenParametersNotification, nil),
    ] as [(NSNotification.Name, AnyObject?)] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(frameChanged), name: name, object: object)
    }
    noteFrame()
  }

  /// 視窗停下來才記，放大動畫途中的大小不算。
  @objc private func frameChanged() {
    let settle = #selector(frameSettled)
    NSObject.cancelPreviousPerformRequests(withTarget: self, selector: settle, object: nil)
    perform(settle, with: nil, afterDelay: 0.3)
  }

  /// 按著滑鼠停住（拖到一半、拉到一半）不算停下來。
  @objc private func frameSettled() {
    if NSEvent.pressedMouseButtons & 1 != 0 { frameChanged() } else { noteFrame() }
  }

  /// 視窗停下來時記 [restorableFrame]：只記有人改的大小與位置。系統因為換螢幕、Dock、
  /// 解析度而改的大小不算，看得出來是因為可用範圍和上次停下來時不一樣。左右分割與輔助使用
  /// 改大小時可用範圍沒變，照樣記；只有一個動作同時換螢幕又改大小（直接拖到另一個螢幕的
  /// 邊緣分割）和系統夾短分不開，不記，再雙擊回到分割前的框。
  @objc private func noteFrame() {
    guard !isFullScreenOrChanging, let visible = screen.map(visibleFrame) else { return }
    let last = settled
    settled = (frame.size, visible)
    if isMaximized { return }
    if let last, frame.size.isClose(to: last.size) {
      // 只有移動：使用者的框跟著走；最大過、還沒改大小的不是使用者的框。
      if restorableFrame?.size.isClose(to: frame.size) == true { restorableFrame = frame }
    } else if last == nil || last?.visible == visible {
      restorableFrame = frame
    }
  }

  // MARK: - 全螢幕

  /// 從開始進全螢幕到開始離開為真；Dart 的版面照它收起、讓出紅綠燈的位置。
  private var isFullScreen = false {
    didSet { channel?.invokeMethod("setFullScreen", arguments: isFullScreen) }
  }
  private var isFullScreenOrChanging = false
  /// 進全螢幕以前的框，離開時縮回這裡。
  private var frameBeforeFullScreen: NSRect?

  /// 進出全螢幕的途中要蓋過選單列與 Dock 的位置，別讓系統把框夾回可用範圍。
  override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
    isFullScreenOrChanging ? frameRect : super.constrainFrameRect(frameRect, to: screen)
  }

  // MARK: - 紅綠燈

  private static let lightTypes: [NSWindow.ButtonType] = [
    .closeButton, .miniaturizeButton, .zoomButton,
  ]
  private var observedTitlebarViews: [NSView] = []
  private var titlebarFrameObservers: [NSObjectProtocol] = []
  private var trafficLightsLayoutPending = false

  /// 系統排標題列（`NSThemeFrame` 的 `_tileTitlebarAndRedisplay:`）時會把標題列容器
  /// 與三顆按鈕放回原位：改標題（Flutter 在 applicationWillFinishLaunching 設一次）、
  /// 切深淺色……都會走到這裡（改大小另外在 `windowDidResize` 排）。與其像 Electron 一個個事件追，直接看著它們的
  /// frame，一被移動就排回去（事實 M13）。
  private func observeTitlebarFrames(_ views: [NSView]) {
    guard !views.elementsEqual(observedTitlebarViews, by: ===) else { return }
    titlebarFrameObservers.forEach(NotificationCenter.default.removeObserver)
    observedTitlebarViews = views
    titlebarFrameObservers = views.map { view in
      view.postsFrameChangedNotifications = true
      return NotificationCenter.default.addObserver(
        forName: NSView.frameDidChangeNotification, object: view, queue: nil
      ) { [weak self] _ in self?.scheduleTrafficLightsLayout() }
    }
  }

  /// 通知是系統移動按鈕的當下發的，這時設正在移動的那顆會被它的重入保護吃掉
  /// （`_NSThemeWidget setFrameOrigin:ignoreRentry:`），所以等這一輪 run loop 把
  /// 標題列排完、畫面更新之前再排；同一輪的多個通知合成一次。common modes 讓拖拉
  /// 縮放（event tracking mode）時也照排。
  private func scheduleTrafficLightsLayout() {
    guard !trafficLightsLayoutPending else { return }
    trafficLightsLayoutPending = true
    RunLoop.main.perform(inModes: [.common]) { [weak self] in
      self?.trafficLightsLayoutPending = false
      self?.layoutTrafficLights()
    }
  }

  /// 排紅綠燈：先把裝按鈕的標題列加高到放得下，再排三顆按鈕（Electron 的
  /// trafficLightPosition 也是這樣做）。已經在位置上的不再設（容許系統對齊像素的誤差），
  /// 自己發出的 frame 通知才不會一直排下去。
  private func layoutTrafficLights() {
    // 全螢幕時按鈕在系統的工具列視窗裡，不動；離開時系統重排標題列，frame 監看會排回來。
    guard let origin = trafficLightsOrigin, !isFullScreenOrChanging,
      let close = standardWindowButton(.closeButton),
      let mini = standardWindowButton(.miniaturizeButton),
      let zoom = standardWindowButton(.zoomButton),
      let container = close.superview?.superview
    else { return }
    let buttons = [close, mini, zoom]
    observeTitlebarFrames([container] + buttons)
    let height = close.frame.height
    let spacing = mini.frame.minX - close.frame.minX
    var frame = container.frame
    frame.size.height = height + origin.y * 2
    frame.origin.y = self.frame.height - frame.height
    if !container.frame.isClose(to: frame) { container.frame = frame }
    for (i, button) in buttons.enumerated() {
      let spot = NSPoint(
        x: origin.x + CGFloat(i) * spacing, y: (frame.height - height) / 2)
      if !button.frame.origin.isClose(to: spot) { button.setFrameOrigin(spot) }
      if button.isHidden { button.isHidden = false }
    }
  }
}

/// 進出全螢幕：視窗自己長大、縮回去，每一格都是 Flutter 照當時大小畫的。系統預設的做法是
/// 把舊畫面放大、和新大小的版面交叉淡化，看起來是兩份畫面疊在一起。
extension MainFlutterWindow: NSWindowDelegate {
  func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? { [self] }
  func customWindowsToExitFullScreen(for window: NSWindow) -> [NSWindow]? { [self] }

  /// 「縮放」放到多大。
  func windowWillUseStandardFrame(_ window: NSWindow, defaultFrame newFrame: NSRect) -> NSRect {
    screen.map(fullFrame) ?? newFrame
  }

  /// 選單與綠燈的縮放：剛改完大小就按，也先記下放大前的框。
  func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool {
    noteFrame()
    return true
  }

  /// 改大小的每一步，系統都先把燈放回原位再改內容的大小。這裡在那之後、畫面送出之前，
  /// 直接排回去；等下一輪 run loop 的話，拖動途中看到的都是原位。
  func windowDidResize(_ notification: Notification) { layoutTrafficLights() }

  /// 拉邊緣改的大小一定是使用者的，就算可用範圍剛好也變了。
  func windowDidEndLiveResize(_ notification: Notification) {
    if let visible = screen.map(visibleFrame) { settled?.visible = visible }
    frameChanged()
  }

  func windowDidResignKey(_ notification: Notification) { if forwardingClick { endPress() } }

  func windowWillEnterFullScreen(_ notification: Notification) {
    frameBeforeFullScreen = frame
    isFullScreenOrChanging = true
    isFullScreen = true
    // 途中系統一直把燈放回原位、會壓到移過來的按鈕；進去以後它們在螢幕頂端的那條裡。
    setLightsHidden(true)
  }

  func windowDidEnterFullScreen(_ notification: Notification) { setLightsHidden(false) }

  func window(
    _ window: NSWindow, startCustomAnimationToEnterFullScreenOn screen: NSScreen,
    withDuration duration: TimeInterval
  ) {
    animate(to: screen.frame, duration: duration)
  }

  func windowDidFailToEnterFullScreen(_ window: NSWindow) { leftFullScreen() }

  func windowWillExitFullScreen(_ notification: Notification) {
    isFullScreen = false
    setLightsHidden(true)
  }

  func window(
    _ window: NSWindow, startCustomAnimationToExitFullScreenWithDuration duration: TimeInterval
  ) {
    // 先拿掉全螢幕的樣子，縮回去的途中就有圓角與陰影，不會最後一格才冒出來。
    let from = frame
    styleMask.remove(.fullScreen)
    setFrame(from, display: true)
    animate(to: returnFrame ?? from, duration: duration)
  }

  func windowDidFailToExitFullScreen(_ window: NSWindow) {
    isFullScreen = true
    setLightsHidden(false)
  }

  func windowDidExitFullScreen(_ notification: Notification) { leftFullScreen() }

  private func leftFullScreen() {
    if isFullScreen { isFullScreen = false }
    // 系統說離開了的時候，縮回去的動畫可能還差最後幾格；停掉它、直接到位，馬上再進全螢幕
    // 才不會把差一點的框記成原本的。
    if let returnFrame {
      animate(to: returnFrame, duration: 0)
      setFrame(returnFrame, display: true)
    }
    frameBeforeFullScreen = nil
    isFullScreenOrChanging = false
    setLightsHidden(false)
    scheduleTrafficLightsLayout()
  }

  /// 離開全螢幕要回到的框；原本那個螢幕拔掉了就留在現在這一個。
  private var returnFrame: NSRect? {
    frameBeforeFullScreen.map { reachable($0, on: NSScreen.screens) }
  }

  private func setLightsHidden(_ hidden: Bool) {
    for type in Self.lightTypes { standardWindowButton(type)?.isHidden = hidden }
  }

  private func animate(to frame: NSRect, duration: TimeInterval) {
    willAnimate(to: frame.size)
    NSAnimationContext.runAnimationGroup { context in
      context.duration =
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : duration
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      animator().setFrame(frame, display: true)
    } completionHandler: { [weak self] in
      self?.didAnimate()
    }
  }
}

extension NSPoint {
  fileprivate func isClose(to other: NSPoint) -> Bool {
    abs(x - other.x) < 0.5 && abs(y - other.y) < 0.5
  }
}

extension NSSize {
  fileprivate func isClose(to other: NSSize) -> Bool {
    abs(width - other.width) < 0.5 && abs(height - other.height) < 0.5
  }
}

extension NSRect {
  fileprivate func isClose(to other: NSRect) -> Bool {
    origin.isClose(to: other.origin) && size.isClose(to: other.size)
  }
}
