// record sound <pid> <秒>：每 50 ms 印一次這個 App 的音量（dBFS），是它自己送出的聲音，
//   和系統音量無關。第一行是開始的時間（unix 秒）。
// record grid <pid> <秒> <x> <y> <寬> <高> <欄> <列>：每秒 60 格錄 App 的視窗，每一格畫面
//   印出那一塊切成 欄×列 後各格的平均亮度（0–255）。座標是視窗裡的點。
import AppKit
import ScreenCaptureKit
let a = CommandLine.arguments
let mode = a[1], pid = pid_t(a[2])!, seconds = Double(a[3])!
setvbuf(stdout, nil, _IOLBF, 0)
_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

final class Out: NSObject, SCStreamOutput {
  var sum = 0.0, count = 0
  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) {
    if t == .audio { sound(b) } else if mode == "grid" { grid(b) }
  }
  func sound(_ b: CMSampleBuffer) {
    try? b.withAudioBufferList { list, _ in
      guard let first = list.first, let data = first.mData else { return }
      let n = Int(first.mDataByteSize) / 4
      let p = data.bindMemory(to: Float.self, capacity: n)
      for i in 0..<n {
        sum += Double(p[i] * p[i])
        count += 1
        if count == 2400 {
          let rms = (sum / 2400).squareRoot()
          print(rms > 1e-7 ? String(format: "%.1f", 20 * log10(rms)) : "-inf")
          sum = 0
          count = 0
        }
      }
    }
  }
  func grid(_ b: CMSampleBuffer) {
    guard let p = b.imageBuffer,
      let info = CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false)
        as? [[SCStreamFrameInfo: Any]], info.first?[.status] as? Int == SCFrameStatus.complete.rawValue
    else { return }
    CVPixelBufferLockBaseAddress(p, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(p, .readOnly) }
    let row = CVPixelBufferGetBytesPerRow(p)
    let base = CVPixelBufferGetBaseAddress(p)!.assumingMemoryBound(to: UInt8.self)
    let v = a[4...9].map { Int($0)! }
    let (x, y, w, h, cols, rows) = (v[0], v[1], v[2], v[3], v[4], v[5])
    var line = String(format: "%.4f", CMTimeGetSeconds(b.presentationTimeStamp))
    for r in 0..<rows {
      for c in 0..<cols {
        var total = 0, n = 0
        for py in stride(from: y + h * r / rows, to: y + h * (r + 1) / rows, by: 2) {
          for px in stride(from: x + w * c / cols, to: x + w * (c + 1) / cols, by: 2) {
            let at = base + py * row + px * 4
            total += Int(at[0]) * 7 + Int(at[1]) * 72 + Int(at[2]) * 21
            n += 100
          }
        }
        line += String(format: " %.1f", Double(total) / Double(n))
      }
    }
    print(line)
  }
}

let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
let config = SCStreamConfiguration()
let filter: SCContentFilter
if mode == "sound" {
  guard let app = content.applications.first(where: { $0.processID == pid }) else { exit(2) }
  filter = SCContentFilter(display: content.displays[0], including: [app], exceptingWindows: [])
  config.capturesAudio = true
  config.sampleRate = 48000
  config.channelCount = 1
  config.width = 16
  config.height = 16
} else {
  let mine = content.windows.filter { $0.owningApplication?.processID == pid }
  guard let window = mine.max(by: { $0.frame.width < $1.frame.width }) else { exit(2) }
  filter = SCContentFilter(desktopIndependentWindow: window)
  config.width = Int(window.frame.width)
  config.height = Int(window.frame.height)
  config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
  config.pixelFormat = kCVPixelFormatType_32BGRA
  config.showsCursor = false
  config.queueDepth = 8
}
let out = Out()
let stream = SCStream(filter: filter, configuration: config, delegate: nil)
let queue = DispatchQueue(label: "record")
try stream.addStreamOutput(out, type: .screen, sampleHandlerQueue: queue)
if mode == "sound" { try stream.addStreamOutput(out, type: .audio, sampleHandlerQueue: queue) }
try await stream.startCapture()
print("start", Date().timeIntervalSince1970)
try await Task.sleep(for: .seconds(seconds))
try await stream.stopCapture()
