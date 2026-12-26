// fs <pid> <w> <h> <outdir>：進、出全螢幕各一次，只錄這個 App 的視窗，整個螢幕的框
import AppKit
import ScreenCaptureKit
let a = CommandLine.arguments, pid = pid_t(a[1])!, dir = a[4]
try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
_ = NSApplication.shared; NSApp.setActivationPolicy(.prohibited)
let t0 = CACurrentMediaTime()
let ctx = CIContext()
final class Out: NSObject, SCStreamOutput {
  var n = 0; var frames: [(Double, CGImage)] = []
  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) {
    guard let p = b.imageBuffer, let i = ctx.createCGImage(CIImage(cvImageBuffer: p), from: CIImage(cvImageBuffer: p).extent) else { return }
    guard ctx.workingColorSpace != nil else { return }; frames.append((CMTimeGetSeconds(b.presentationTimeStamp) - t0, i))
  }
}
let app = AXUIElementCreateApplication(pid)
func win() -> AXUIElement { var v: CFTypeRef?; AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v); return (v as! [AXUIElement])[0] }
func kids(_ e: AXUIElement) -> [AXUIElement] { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXChildrenAttribute as CFString, &v); return v as? [AXUIElement] ?? [] }
func title(_ e: AXUIElement) -> String { var v: CFTypeRef?; AXUIElementCopyAttributeValue(e, kAXTitleAttribute as CFString, &v); return v as? String ?? "" }
var fsItem: AXUIElement? = nil
func press() -> AXError {
  if fsItem == nil { var v: CFTypeRef?; AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &v)
    for m in kids(v as! AXUIElement) where title(m) == "View" { fsItem = kids(kids(m)[0]).first { title($0).contains("Full Screen") } } }
  return AXUIElementPerformAction(fsItem!, kAXPressAction as CFString) }
var z = CGSize(width: Double(a[2])!, height: Double(a[3])!), o = CGPoint(x: a.count > 5 ? Double(a[5])! : 60, y: a.count > 6 ? Double(a[6])! : 40)
AXUIElementSetAttributeValue(win(), kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!)
AXUIElementSetAttributeValue(win(), kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &z)!)
NSRunningApplication(processIdentifier: pid)?.activate()
try await Task.sleep(for: .milliseconds(900))
let c = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
guard let ra = c.applications.first(where: { $0.processID == pid }) else { print("no app"); exit(2) }
print(c.displays.map { "\($0.displayID) \($0.frame)" }, "main", CGMainDisplayID())
let disp = c.displays.first { $0.frame.contains(CGPoint(x: o.x + 100, y: o.y + 100)) }!
var rs: CFTypeRef?; AXUIElementCopyAttributeValue(win(), kAXSizeAttribute as CFString, &rs); var real = CGSize.zero; AXValueGetValue(rs as! AXValue, .cgSize, &real); print("asked \(z) got \(real)")
let f = SCContentFilter(display: disp, including: [ra], exceptingWindows: [])
let cfg = SCStreamConfiguration(); cfg.width = Int(disp.frame.width) * 3 / 2; cfg.height = Int(disp.frame.height) * 3 / 2; cfg.minimumFrameInterval = CMTime(value: 1, timescale: 60); cfg.showsCursor = false; cfg.pixelFormat = kCVPixelFormatType_32BGRA; cfg.queueDepth = 8
let out = Out(); let s = SCStream(filter: f, configuration: cfg, delegate: nil)
try s.addStreamOutput(out, type: .screen, sampleHandlerQueue: DispatchQueue(label: "f")); try await s.startCapture()
try await Task.sleep(for: .milliseconds(300))
let on = CACurrentMediaTime() - t0
let r1 = press()
try await Task.sleep(for: .milliseconds(2200))
let off = CACurrentMediaTime() - t0
let r2 = press()
try await Task.sleep(for: .milliseconds(2200)); try await s.stopCapture()
print("enter@\(on) \(r1.rawValue) exit@\(off) \(r2.rawValue) frames \(out.frames.count)")
let fr = out.frames
DispatchQueue.concurrentPerform(iterations: fr.count) { i in
  let (t, im) = fr[i]
  let p = t < off ? String(format: "in-%05.0f", (t - on) * 1000) : String(format: "out-%05.0f", (t - off) * 1000)
  try! NSBitmapImageRep(cgImage: im).representation(using: .jpeg, properties: [.compressionFactor: 0.8])!.write(to: URL(fileURLWithPath: "\(dir)/\(String(format: "%03d", i))-\(p).jpg"))
}
