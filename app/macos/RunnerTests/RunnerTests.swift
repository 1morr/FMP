import Cocoa
import XCTest

@testable import FMP_Dev

/// 兩組測試共用的 App 視窗：測試跑在 FMP Dev 裡（TEST_HOST），讀與動的是 App 真的那個視窗。
private enum AppWindow {
  /// 寬級是視窗寬 1200 以上，細欄是 600–1199（docs/design/DESIGN.md〈中寬度〉）。
  static let wideSize = NSSize(width: 1280, height: 800)
  static let railSize = NSSize(width: 960, height: 720)

  static var window: NSWindow {
    NSApp.windows.first { $0 is MainFlutterWindow }!
  }

  /// 讓 run loop 跑到 [condition] 成立（Dart 重排版面、送來燈位、原生端排好），最多
  /// 5 秒；沒成立就交給後面的斷言報錯。
  static func waitUntil(_ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 5)
    while !condition() && Date() < deadline {
      RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
    }
  }

  /// 等 Dart 畫完第一幀、送來燈位（紅綠燈這時才露出來）。環境變數
  /// `TEST_RUNNER_FMP_TEST_SCREEN=<第幾個>` 時先搬到那個螢幕，在別的螢幕上跑一遍用。
  static func waitUntilLaidOut() {
    waitUntil { !window.standardWindowButton(.closeButton)!.isHidden }
    guard let index = ProcessInfo.processInfo.environment["FMP_TEST_SCREEN"].flatMap(Int.init),
      window.screen != NSScreen.screens[index]
    else { return }
    let visible = NSScreen.screens[index].visibleFrame
    window.setFrameTopLeftPoint(NSPoint(x: visible.minX + 60, y: visible.maxY - 5))
    waitUntil { window.screen == NSScreen.screens[index] }
  }

  /// 改視窗大小、左上角不動。
  static func resize(to size: NSSize) {
    let frame = window.frame
    window.setFrame(
      NSRect(x: frame.minX, y: frame.maxY - size.height, width: size.width, height: size.height),
      display: true)
  }
}

/// 測試跑在 FMP Dev 裡（TEST_HOST），讀的是 App 真的那個視窗；燈位由 Dart 排完版面後
/// 經 `fmp/window` 送來，所以動了視窗寬度要等它。
class TrafficLightsTests: XCTestCase {
  /// 燈的上緣離視窗頂 22：側欄與細欄頂 8 加上燈的上內距 14（docs/design/assets/fmp.css
  /// 的 `.side .lights`、`.rail .lights`）。
  private static let lightsTop: CGFloat = 22
  /// 側欄與細欄的內框，從視窗左緣量（docs/design/DESIGN.md：側欄 left 8、外框寬 248、
  /// 內距 8；細欄 left 8、外框寬 72、內距 6）。
  private static let sidebarBox: ClosedRange<CGFloat> = 16...248
  private static let railBox: ClosedRange<CGFloat> = 14...74
  /// 寬級照稿：第一顆離視窗左 24（側欄內框 16 加 `.side .lights` 的內縮 8）。
  private static let sidebarLightsX: CGFloat = 24

  /// App 啟動後、還沒有測試動過視窗時的按鈕位置（啟動時是 800 寬的細欄）。
  private static var framesAtLaunch: [NSRect] = []

  override class func setUp() {
    super.setUp()
    AppWindow.waitUntilLaidOut()
    framesAtLaunch = buttonFrames()
  }

  private static var window: NSWindow { AppWindow.window }

  /// 三顆按鈕的框，y 從視窗頂往下量。
  private static func buttonFrames() -> [NSRect] {
    return [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map { type in
      let button = window.standardWindowButton(type)!
      let rect = button.convert(button.bounds, to: nil)
      return NSRect(
        x: rect.minX, y: window.frame.height - rect.maxY, width: rect.width, height: rect.height)
    }
  }

  private static func isInside(_ box: ClosedRange<CGFloat>) -> Bool {
    buttonFrames().allSatisfy {
      box.contains($0.minX) && box.contains($0.maxX) && $0.minY == lightsTop
    }
  }

  /// 讓 run loop 跑完這一輪：系統的標題列重排與 App 排回燈位都做完。
  private static func settle() {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2))
  }

  private func assertInside(
    _ box: ClosedRange<CGFloat>, _ frames: [NSRect] = buttonFrames(),
    file: StaticString = #filePath, line: UInt = #line
  ) {
    for frame in frames {
      XCTAssertEqual(frame.minY, Self.lightsTop, "top of the row", file: file, line: line)
      XCTAssertTrue(
        box.contains(frame.minX) && box.contains(frame.maxX),
        "\(frame) inside \(box)", file: file, line: line)
    }
  }

  /// 每個測試從細欄的燈位開始。
  override func setUp() {
    super.setUp()
    AppWindow.resize(to: AppWindow.railSize)
    AppWindow.waitUntil { Self.isInside(Self.railBox) }
  }

  func testLightsSitInTheRailAfterLaunch() {
    assertInside(Self.railBox, Self.framesAtLaunch)
  }

  func testLightsFollowTheDesignInTheWideLayout() {
    AppWindow.resize(to: AppWindow.wideSize)
    AppWindow.waitUntil { Self.buttonFrames()[0].minX == Self.sidebarLightsX }
    assertInside(Self.sidebarBox)
    XCTAssertEqual(
      Self.buttonFrames()[0].origin, NSPoint(x: Self.sidebarLightsX, y: Self.lightsTop))
  }

  func testLightsFitInTheRailAfterTheWideLayout() {
    AppWindow.resize(to: AppWindow.wideSize)
    AppWindow.waitUntil { Self.buttonFrames()[0].minX == Self.sidebarLightsX }
    AppWindow.resize(to: AppWindow.railSize)
    AppWindow.waitUntil { Self.isInside(Self.railBox) }
    assertInside(Self.railBox)
  }

  func testLightsStayAfterTitleChange() {
    let window = Self.window
    let title = window.title
    defer { window.title = title }
    window.title = "Another title"
    Self.settle()
    assertInside(Self.railBox)
  }

  func testLightsStayAfterAppearanceChange() {
    let window = Self.window
    defer { window.appearance = nil }
    for name in [NSAppearance.Name.darkAqua, .aqua] {
      window.appearance = NSAppearance(named: name)
      Self.settle()
      assertInside(Self.railBox)
    }
  }

  /// 沒有側欄或細欄的畫面，Dart 送「沒有燈位」：三顆看得到，回到系統原位（macOS 27 是
  /// (9,9)，事實 M13）。
  func testLightsShowInTheSystemSpotWithoutASidebarOrRail() {
    let window = Self.window as! MainFlutterWindow
    let spot = window.trafficLightsSpot
    defer { window.setTrafficLights(spot) }
    window.setTrafficLights(nil)
    Self.settle()
    for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
      XCTAssertFalse(window.standardWindowButton(type)!.isHidden, "\(type) visible")
    }
    XCTAssertEqual(Self.buttonFrames()[0].origin, NSPoint(x: 9, y: 9))
  }
}

/// 雙擊頂端（票 071）：整個頂端只有一套處理，照系統設定做，每次只動一次。點擊是合成的
/// `NSEvent`，走 App 真的事件佇列；真的滑鼠另外試（事實 M18）。
class TitleBarDoubleClickTests: XCTestCase {
  private static let size = NSSize(width: 900, height: 600)
  private var window: MainFlutterWindow { AppWindow.window as! MainFlutterWindow }
  private var systemAction: (() -> String?)!

  override class func setUp() {
    super.setUp()
    AppWindow.waitUntilLaidOut()
  }

  override func setUp() {
    super.setUp()
    systemAction = window.titleBarDoubleClickAction
    window.titleBarDoubleClickAction = { "Fill" }
    let visible = window.screen!.visibleFrame
    // 筆電的可用高度可能不到 600；560 是視窗的最小高度。
    let height = max(560, min(Self.size.height, visible.height - 20))
    window.setFrame(
      NSRect(
        x: visible.minX + 60, y: visible.maxY - height - 5, width: Self.size.width,
        height: height), display: true)
    pause(0.6)
  }

  override func tearDown() {
    window.titleBarDoubleClickAction = systemAction
    window.visibleFrame = { $0.visibleFrame }
    super.tearDown()
  }

  /// 等一段時間，期間照 App 的主迴圈派事件；只跑 run loop 不會派佇列裡的點擊。
  private func pause(_ seconds: TimeInterval) {
    let end = Date(timeIntervalSinceNow: seconds)
    while let event = NSApp.nextEvent(matching: .any, until: end, inMode: .default, dequeue: true) {
      NSApp.sendEvent(event)
    }
  }

  private var isMaximized: Bool {
    window.frame.contains(window.screen!.visibleFrame.insetBy(dx: 12, dy: 12))
  }

  private func post(_ type: NSEvent.EventType, _ point: NSPoint, count: Int = 1) {
    NSApp.postEvent(
      NSEvent.mouseEvent(
        with: type, location: point, modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
        context: nil, eventNumber: 0, clickCount: count, pressure: 1)!, atStart: false)
  }

  private func blank(top: CGFloat) -> NSPoint {
    NSPoint(x: window.frame.width * 0.6, y: window.frame.height - top)
  }

  private func click(_ count: Int, at point: NSPoint) {
    post(.leftMouseDown, point, count: count)
    post(.leftMouseUp, point, count: count)
  }

  /// 雙擊一次，回傳途中視窗寬度換過幾次方向（變大與變小各算一次）。
  @discardableResult
  private func doubleClick(top: CGFloat) -> Int { doubleClick(at: blank(top: top)) }

  @discardableResult
  private func doubleClick(at point: NSPoint) -> Int {
    var turns = 0
    var growing: Bool?
    var width = window.frame.width
    let observer = NotificationCenter.default.addObserver(
      forName: NSWindow.didResizeNotification, object: window, queue: nil
    ) { [unowned self] _ in
      let now = self.window.frame.width
      guard now != width else { return }
      if growing != (now > width) { turns += 1 }
      growing = now > width
      width = now
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    click(1, at: point)
    pause(0.1)
    click(2, at: point)
    pause(1)
    return turns
  }

  func testMaximizesOnceThenGoesBackAtEveryHeight() {
    let original = window.frame
    for top in [10, 30, 34, 45] as [CGFloat] {
      XCTAssertEqual(doubleClick(top: top), 1, "moves once at \(top)")
      XCTAssertTrue(isMaximized, "maximized at \(top): \(window.frame)")
      XCTAssertEqual(doubleClick(top: top), 1, "moves back once at \(top)")
      XCTAssertEqual(window.frame, original, "back at \(top)")
    }
  }

  func testGoesBackAfterTheZoomButton() {
    let original = window.frame
    window.performZoom(nil)
    pause(0.6)
    XCTAssertTrue(isMaximized)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 系統的「填滿」、紅綠燈選單都是直接改框，不經過 App。
  func testGoesBackAfterTheSystemFilledTheWindow() {
    let original = window.frame
    window.setFrame(window.screen!.visibleFrame, display: true, animate: true)
    pause(0.6)
    doubleClick(top: 34)
    XCTAssertEqual(window.frame, original)
  }

  /// 最大的視窗被拖到別處，大小沒變就還是最大；放大前的框不會被滿版的框蓋掉。
  func testGoesBackAfterTheMaximizedWindowWasMoved() {
    let original = window.frame
    doubleClick(top: 10)
    XCTAssertTrue(isMaximized)
    window.setFrameOrigin(NSPoint(x: window.frame.minX + 100, y: window.frame.minY - 40))
    pause(0.6)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, original.size)
  }

  /// 螢幕可用範圍換成 [visible]（Dock、解析度、換螢幕），視窗大小沒變；動一下讓 App 重看。
  private func changeVisibleFrame(to visible: NSRect) {
    window.visibleFrame = { _ in visible }
    window.setFrameOrigin(NSPoint(x: window.frame.minX + 3, y: window.frame.minY))
    pause(0.6)
  }

  /// 左邊有 Dock 時的可用範圍；放左邊，矮的螢幕才不會碰到視窗的最小高度。
  private var visibleBesideDock: NSRect {
    var visible = window.screen!.visibleFrame
    visible.origin.x += 90
    visible.size.width -= 90
    return visible
  }

  /// Dock 隱藏：先填滿新的範圍，再雙擊才回到放大前的框。
  func testFillsTheRoomTheDockLeftAndThenGoesBack() {
    let original = window.frame
    let whole = window.screen!.visibleFrame
    let besideDock = visibleBesideDock
    window.visibleFrame = { _ in besideDock }
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, besideDock.size)
    changeVisibleFrame(to: whole)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, whole.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// Dock 出現：最大的視窗比可用範圍大，先縮進範圍，再雙擊才回到放大前的框。
  func testFitsBesideTheDockThatShowedAndThenGoesBack() {
    let original = window.frame
    doubleClick(top: 10)
    let besideDock = visibleBesideDock
    changeVisibleFrame(to: besideDock)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, besideDock.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 小螢幕上最大的視窗搬到大螢幕：先填滿，再雙擊回到放大前的大小。
  func testFillsABiggerScreenAndThenGoesBack() {
    let original = window.frame
    let big = window.screen!.visibleFrame
    var small = big
    small.size.width -= 100
    window.visibleFrame = { _ in small }
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, small.size)
    changeVisibleFrame(to: big)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, big.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 最大的視窗搬到一樣大的螢幕：還是最大，雙擊直接回到放大前的大小。
  func testGoesBackOnAnotherScreenOfTheSameSize() {
    let original = window.frame
    doubleClick(top: 10)
    changeVisibleFrame(to: window.screen!.visibleFrame.offsetBy(dx: 3, dy: 0))
    XCTAssertTrue(isMaximized)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 大螢幕上最大的視窗到了小螢幕，系統把它夾短：那不是使用者的框。
  func testGoesBackAfterTheSystemShortenedTheMaximizedWindow() {
    let original = window.frame
    doubleClick(top: 10)
    var small = window.screen!.visibleFrame
    small.size.width -= 160
    small.origin.y += small.height - 560
    small.size.height = 560
    window.visibleFrame = { _ in small }
    window.setFrame(
      NSRect(x: small.minX, y: small.minY, width: window.frame.width, height: small.height),
      display: true)
    pause(0.6)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, small.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 同一件事，真的從高的螢幕搬到矮的。
  func testGoesBackAfterMovingFromATallScreenToAShortOne() throws {
    let screens = NSScreen.screens.sorted { $0.visibleFrame.height > $1.visibleFrame.height }
    guard let tall = screens.first, let short = screens.last,
      tall.visibleFrame.height - short.visibleFrame.height > 24
    else { throw XCTSkip("needs two screens of different heights") }
    let start = window.frame
    defer { window.setFrame(start, display: true) }
    window.setFrame(
      NSRect(
        x: tall.visibleFrame.minX + 60, y: tall.visibleFrame.minY + 40, width: 900, height: 560),
      display: true)
    pause(0.6)
    let original = window.frame
    doubleClick(top: 10)
    window.setFrameOrigin(short.visibleFrame.origin)
    pause(0.6)
    XCTAssertEqual(window.screen, short)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, short.visibleFrame.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, original.size)
    XCTAssertEqual(window.screen, short)
  }

  /// 拉邊緣：新的框才是要放回去的，就算可用範圍剛好也變了。
  func testRemembersTheFrameTheUserDraggedTo() {
    doubleClick(top: 10)
    let besideDock = visibleBesideDock
    window.visibleFrame = { _ in besideDock }
    var dragged = window.frame
    dragged.size.width -= 200
    window.setFrame(dragged, display: true)
    NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
    pause(0.6)
    XCTAssertEqual(window.restorableFrame, dragged)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, besideDock.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, dragged)
  }

  /// 手動拉到最大：再雙擊回到拉之前的框。
  func testGoesBackAfterTheUserDraggedTheWindowToFull() {
    let original = window.frame
    window.setFrame(window.screen!.visibleFrame, display: true)
    NotificationCenter.default.post(name: NSWindow.didEndLiveResizeNotification, object: window)
    pause(0.6)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 左右分割與輔助使用直接改框，沒有拉邊緣：照樣是要放回去的框。Dock 早就變過、視窗
  /// 當時沒動，也不會被當成系統改的。
  func testRemembersATiledWindow() {
    let whole = window.screen!.visibleFrame
    for dockChanged in [false, true] {
      doubleClick(top: 10)
      if dockChanged {
        let besideDock = visibleBesideDock
        window.visibleFrame = { _ in besideDock }
        NotificationCenter.default.post(
          name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
        pause(0.6)
      }
      window.setFrame(
        NSRect(x: whole.minX, y: whole.minY, width: whole.width / 2, height: whole.height),
        display: true, animate: true)
      pause(0.6)
      let tiled = window.frame
      XCTAssertEqual(window.restorableFrame, tiled)
      doubleClick(top: 10)
      XCTAssertGreaterThan(window.frame.width, tiled.width)
      doubleClick(top: 10)
      XCTAssertEqual(window.frame, tiled)
    }
  }

  /// 一開 App 就最大：沒有別的大小可以回去，什麼都不做。
  func testDoesNothingWhenTheAppOpenedMaximized() {
    let fresh = MainFlutterWindow(
      contentRect: window.screen!.visibleFrame,
      styleMask: [.titled, .resizable, .fullSizeContentView],
      backing: .buffered, defer: false)
    fresh.isReleasedWhenClosed = false
    fresh.alphaValue = 0
    fresh.titleBarDoubleClickAction = { "Fill" }
    fresh.setFrame(window.screen!.visibleFrame, display: false)
    fresh.orderFront(nil)
    defer { fresh.close() }
    let original = fresh.frame
    fresh.titleBarDoubleClicked()
    pause(0.6)
    XCTAssertEqual(fresh.frame, original)
    XCTAssertNil(fresh.restorableFrame)
  }

  /// 可用高度比視窗的最小高度還小：填到最小高度就算最大，拖開以後再雙擊照樣放得回去。
  func testGoesBackWhenTheScreenIsShorterThanTheWindowCanBe() {
    let original = window.frame
    var short = window.screen!.visibleFrame
    short.origin.y += short.height - 500
    short.size.height = 500
    window.visibleFrame = { _ in short }
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, NSSize(width: short.width, height: 560))
    window.setFrameOrigin(NSPoint(x: window.frame.minX + 50, y: window.frame.minY))
    pause(0.6)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 沒有最大的視窗，拖到和它一樣大的小螢幕再拖回來：雙擊照樣填滿大螢幕。
  func testFillsTheBigScreenAfterAVisitToOneTheSizeOfTheWindow() {
    let size = window.frame.size
    let big = window.screen!.visibleFrame
    changeVisibleFrame(to: window.frame)
    changeVisibleFrame(to: big)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, big.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, size)
  }

  /// 最大時解析度變小、系統把視窗縮進去，再變大：先填滿，再雙擊回到放大前的框。
  func testFillsTheScreenAfterTheResolutionShrankAndGrew() {
    let original = window.frame
    let big = window.screen!.visibleFrame
    doubleClick(top: 10)
    var small = big
    small.size.width -= 100
    window.visibleFrame = { _ in small }
    window.setFrame(small, display: true)
    pause(0.6)
    changeVisibleFrame(to: big)
    XCTAssertEqual(window.restorableFrame, original)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame.size, big.size)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 放大前就和螢幕一樣大：沒有別的大小可以回去，什麼都不做。
  func testDoesNothingWhenTheWindowWasAlreadyTheSizeOfTheScreen() {
    changeVisibleFrame(to: window.frame)
    let original = window.frame
    XCTAssertEqual(doubleClick(top: 10), 0)
    XCTAssertEqual(window.frame, original)
  }

  /// 手動拉到離可用範圍各差 20 的不算最大。
  func testFillsAWindowThatIsNotQuiteFull() {
    let visible = window.screen!.visibleFrame
    // 高度不能小於視窗的最小高度，筆電的螢幕上只有寬度差得出來。
    window.setFrame(
      visible.insetBy(dx: 20, dy: min(20, (visible.height - 560) / 2)), display: true)
    pause(0.6)
    // 系統會把框取整，拿實際的框當基準。
    let original = window.frame
    XCTAssertEqual(doubleClick(top: 10), 1)
    XCTAssertTrue(isMaximized)
    doubleClick(top: 10)
    XCTAssertEqual(window.frame, original)
  }

  /// 三顆燈連同中間的縫是一整塊，給系統，不當成 App 的空白處。系統自己把縫當標題列，雙擊
  /// 照系統設定做，所以這裡只看 App 的處理有沒有被叫到。
  func testTheGapsBetweenTheLightsBelongToTheSystem() {
    checkGaps()
  }

  func testTheGapsStillBelongToTheSystemAfterFullScreen() {
    // 進出過全螢幕以後，系統把縫裡的點擊轉給 Flutter，也不能當成空白處。
    for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
      let done = expectation(forNotification: name, object: window)
      window.toggleFullScreen(nil)
      wait(for: [done], timeout: 10)
      pause(0.6)
    }
    checkGaps()
  }

  private func checkGaps() {
    let original = window.frame
    var handled = 0
    window.titleBarDoubleClickAction = {
      handled += 1
      return "None"
    }
    for i in 0..<2 {
      window.setFrame(original, display: true)
      pause(0.6)
      let lights = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
        let button = window.standardWindowButton($0)!
        return button.convert(button.bounds, to: nil)
      }
      doubleClick(at: NSPoint(x: (lights[i].maxX + lights[i + 1].minX) / 2, y: lights[i].midY))
      XCTAssertEqual(handled, 0, "gap \(i)")
    }
    doubleClick(top: 20)
    XCTAssertEqual(handled, 1, "blank space still belongs to the app")
  }

  /// 按著的時候視窗失去焦點，或開始拖視窗（系統收走放開）：下一次雙擊照樣算數。
  func testAnInterruptedPressDoesNotSwallowTheNextDoubleClick() {
    post(.leftMouseDown, blank(top: 20))
    pause(0.2)
    NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
    pause(0.6)
    XCTAssertEqual(doubleClick(top: 20), 1, "after losing focus")
    XCTAssertTrue(isMaximized)
    doubleClick(top: 20)

    let from = blank(top: 20)
    post(.leftMouseDown, from)
    for step in 1...4 {
      post(.leftMouseDragged, NSPoint(x: from.x + CGFloat(step) * 4, y: from.y))
    }
    pause(0.6)
    XCTAssertEqual(doubleClick(top: 20), 1, "after dragging the window")
  }

  func testDoesNothingWhenTheSystemSettingIsNone() {
    window.titleBarDoubleClickAction = { "None" }
    let original = window.frame
    for top in [10, 45] as [CGFloat] {
      doubleClick(top: top)
      XCTAssertEqual(window.frame, original, "at \(top)")
    }
  }

  func testZoomsWhenTheSystemSettingIsZoom() {
    window.titleBarDoubleClickAction = { "Maximize" }
    let original = window.frame
    doubleClick(top: 10)
    XCTAssertTrue(isMaximized)
    doubleClick(top: 45)
    XCTAssertEqual(window.frame, original)
  }

  func testMinimizesWhenTheSystemSettingIsMinimize() {
    window.titleBarDoubleClickAction = { "Minimize" }
    for top in [10, 45] as [CGFloat] {
      doubleClick(top: top)
      AppWindow.waitUntil { self.window.isMiniaturized }
      XCTAssertTrue(window.isMiniaturized, "at \(top)")
      window.deminiaturize(nil)
      AppWindow.waitUntil { !self.window.isMiniaturized }
      pause(0.6)
    }
  }
}

/// 進出全螢幕（票 071）：離開後視窗與紅綠燈都回到原本的位置。
class FullScreenTests: XCTestCase {
  func testWindowAndLightsComeBackExactly() {
    AppWindow.waitUntilLaidOut()
    AppWindow.resize(to: AppWindow.railSize)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
    let window = AppWindow.window
    func lights() -> [NSRect] {
      [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].map {
        let button = window.standardWindowButton($0)!
        return button.convert(button.bounds, to: nil)
      }
    }
    let (frame, before) = (window.frame, lights())
    let entered = expectation(
      forNotification: NSWindow.didEnterFullScreenNotification, object: window)
    window.toggleFullScreen(nil)
    wait(for: [entered], timeout: 10)
    XCTAssertEqual(window.frame, window.screen!.frame)
    XCTAssertFalse(window.standardWindowButton(.closeButton)!.isHidden, "can be revealed")
    let exited = expectation(
      forNotification: NSWindow.didExitFullScreenNotification, object: window)
    window.toggleFullScreen(nil)
    wait(for: [exited], timeout: 10)
    AppWindow.waitUntil { lights() == before }
    XCTAssertEqual(window.frame, frame)
    XCTAssertEqual(lights(), before)
    XCTAssertFalse(window.standardWindowButton(.closeButton)!.isHidden)
  }
}

extension FullScreenTests {
  /// 一離開就再進，連續幾次也不漂移。
  func testGoingStraightBackInDoesNotDrift() {
    AppWindow.waitUntilLaidOut()
    AppWindow.resize(to: AppWindow.railSize)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.6))
    let window = AppWindow.window
    let frame = window.frame
    var left = 6
    let done = expectation(description: "left full screen for the last time")
    let observers = [
      NotificationCenter.default.addObserver(
        forName: NSWindow.didEnterFullScreenNotification, object: window, queue: nil
      ) { _ in DispatchQueue.main.async { window.toggleFullScreen(nil) } },
      NotificationCenter.default.addObserver(
        forName: NSWindow.didExitFullScreenNotification, object: window, queue: nil
      ) { _ in
        XCTAssertEqual(window.frame, frame)
        left -= 1
        if left == 0 { done.fulfill() } else { window.toggleFullScreen(nil) }
      },
    ]
    defer { observers.forEach(NotificationCenter.default.removeObserver) }
    window.toggleFullScreen(nil)
    wait(for: [done], timeout: 40)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 1))
    XCTAssertEqual(window.frame, frame)
  }
}

/// 視窗尺寸在很短的時間內 A→B→A 來回時，Flutter 的 `FlutterBackBufferCache` 會把 B 的畫布
/// 交給要 A 的請求，Impeller 接著在 `Canvas::SetupRenderPass` 讀到空指標、App 閃退（事實
/// M17）。App 啟動時裝的 `BackBufferCacheSizeCheck` 擋住它；Flutter 收錄上游修正後連同這組
/// 測試一起刪掉。
class WindowResizeTests: XCTestCase {
  /// Flutter 畫出第一幀之前縮放不會等它畫新尺寸，碰不到這條路。
  override class func setUp() {
    super.setUp()
    AppWindow.waitUntilLaidOut()
  }

  /// 裝不上代表 Flutter 改了內部的類別、方法或屬性名，檢查已經失效，App 又會在縮放時閃退。
  func testBackBufferCacheSizeCheckIsInstalled() {
    XCTAssertTrue(
      BackBufferCacheSizeCheck.installed,
      "FlutterBackBufferCache.removeSurfaceForSize: or FlutterSurface.size not found; see fact M17")
  }

  /// 沒有檢查時 6 次裡有 3 次閃退（XCTest 報 `Crash: FMP Dev`，案例記成 0.000 秒）。
  func testRapidBackAndForthResizesDoNotCrash() {
    for i in 0..<1000 {
      AppWindow.resize(to: i % 2 == 0 ? AppWindow.wideSize : AppWindow.railSize)
    }
  }
}
