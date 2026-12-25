// swift window.swift <pid>：印出那個行程主視窗的 id，給 screencapture -l 用
import CoreGraphics
let pid = Int32(CommandLine.arguments[1])!
for w in CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as! [[String: Any]] {
  let bounds = w["kCGWindowBounds"] as! [String: Any]
  if w["kCGWindowOwnerPID"] as? Int32 == pid, (bounds["Height"] as! Double) > 300 {
    print(w["kCGWindowNumber"]!)
    break
  }
}
