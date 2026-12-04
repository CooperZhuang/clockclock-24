// ClockClock · macOS 状态栏版
//
// 和网页版同一套字形：一个数字 = 2 列 × 3 行 = 6 个表盘 = 12 根指针，
// 0 = 12 点方向、顺时针。状态栏只有 22pt 高，所以每格表盘 6.65pt、
// 只画指针不画盘面（模板图，自动跟随浅色 / 深色菜单栏）。
//
// 节奏与网页版一致：时:分换字 15 秒慢慢转到位（顺时针兜一圈），
// 秒位每秒转 0.8 秒、停 0.2 秒（可按需关掉，或仅在电池供电时关掉）。

import AppKit
import IOKit.ps

let kBarHeight = NSStatusBar.system.thickness          // 22pt
let kMargin: CGFloat = 0.5
let kGapRatio: CGFloat = 0.08
let kStrokeRatio: CGFloat = 0.22
let kHandRatio: CGFloat = 0.52
let kPadLeft: CGFloat = 4
let kPadRight: CGFloat = 8

let kSepPlain: CGFloat = 0.42          // 组间额外间距（不画冒号）
let kSepColon: CGFloat = 0.90          // 组间额外间距（画冒号）
let kPipRatio: CGFloat = 0.24          // 冒号圆点直径 / 面宽
let kPipOffset: CGFloat = 0.44         // 冒号两点中心到中线的偏移 / 面宽

let kSweepChoices: [Double] = [3, 5, 10, 15, 30]   // 时:分换字时长可选档位（秒）
let kDefaultSweep: Double = 10                     // 默认 10 秒
let kTickDuration: Double = 0.8        // 秒位每格时长（秒）
let kFrameRate: Double = 10            // 动画帧率（这个尺寸下 10fps 已经看不出台阶）

// MARK: - 字形表

let glyphs: [[[CGFloat]]] = [
  [[90, 180], [180, 270], [0, 180], [0, 180], [0, 90], [0, 270]],     // 0
  [[225, 225], [180, 180], [225, 225], [0, 180], [225, 225], [0, 0]], // 1
  [[90, 90], [180, 270], [90, 180], [0, 270], [0, 90], [270, 270]],   // 2
  [[90, 90], [180, 270], [90, 90], [0, 270], [90, 90], [0, 270]],     // 3
  [[180, 180], [180, 180], [0, 90], [180, 270], [225, 225], [0, 0]],  // 4
  [[90, 180], [270, 270], [0, 90], [180, 270], [90, 90], [0, 270]],   // 5
  [[90, 180], [270, 270], [0, 180], [180, 270], [0, 90], [0, 270]],   // 6
  [[90, 90], [180, 270], [225, 225], [0, 180], [225, 225], [0, 0]],   // 7
  [[90, 180], [180, 270], [0, 90], [0, 270], [0, 90], [0, 270]],      // 8
  [[90, 180], [180, 270], [0, 90], [0, 180], [90, 90], [0, 270]]      // 9
]

// MARK: - 旋转动画

enum SpinStyle: Int, CaseIterable {
  case mechanical = 0, linear, inertia, bounce, snappy

  var title: String {
    switch self {
    case .mechanical: return "机械（默认）"
    case .linear: return "匀速"
    case .inertia: return "惯性"
    case .bounce: return "回弹"
    case .snappy: return "急停"
    }
  }

  /// 回弹单独实现：比例过冲在 720° 大转圈时会离谱，改成「绝对角度 + 短尾巴」
  var isBounce: Bool { self == .bounce }

  /// CSS cubic-bezier(x1, y1, x2, y2)
  var curve: (Double, Double, Double, Double) {
    switch self {
    case .mechanical: return (0.62, 0.02, 0.28, 1)
    case .linear: return (0, 0, 1, 1)
    case .inertia: return (0.16, 1, 0.3, 1)
    case .bounce: return (0.34, 1.56, 0.64, 1)
    case .snappy: return (0.9, 0.02, 0.1, 1)
    }
  }
}

// MARK: - 运动模式与编排

enum MotionMode: Int, CaseIterable {
  case active = 0, medium, quiet

  var title: String {
    switch self {
    case .active: return "活跃"
    case .medium: return "中等"
    case .quiet: return "安静"
    }
  }
}

/// 一根针的一次换字：晚多久动、动多久、额外兜几圈
struct Move {
  var delay: Double = 0
  var dur: Double = 0.001
  var spins: Int = 0
}

/// 编排：给定这一格在时:分里的位置和一枚随机数，决定这根针怎么动。
/// 时长按 15 秒基准标定，实际运行时按「换字时长」等比缩放。
struct Choreo {
  let name: String
  let span: Double
  let build: (_ col: Int, _ row: Int, _ hand: Int, _ rnd: Double) -> Move
}

let kChoreoBase: Double = 15

let activeChoreos: [Choreo] = [
  Choreo(name: "齐扫", span: 0) { _, _, _, _ in Move(delay: 0, dur: 14, spins: 1) },
  Choreo(name: "列波", span: 11) { col, _, _, _ in
    Move(delay: Double(col) / 7 * 11, dur: 8, spins: 1)
  },
  Choreo(name: "回流", span: 11) { col, row, _, _ in
    Move(delay: Double(7 - col) / 7 * 10 + Double(row) / 2 * 1.2, dur: 9, spins: 1)
  },
  Choreo(name: "行波", span: 6) { _, row, _, _ in
    Move(delay: Double(row) / 2 * 6, dur: 10, spins: 1)
  },
  Choreo(name: "斜掠", span: 13) { col, row, _, _ in
    Move(delay: Double(col + row * 2) / 13 * 13, dur: 7, spins: 1)
  },
  Choreo(name: "随机雨", span: 20) { _, _, _, rnd in
    Move(delay: rnd * 20, dur: 5 + rnd * 4, spins: rnd > 0.55 ? 2 : 1)
  },
  Choreo(name: "双速", span: 5) { col, _, _, rnd in
    col % 2 == 0
      ? Move(delay: rnd * 3, dur: 3.6, spins: 2)
      : Move(delay: 2 + rnd * 3, dur: 16, spins: 1)
  },
  Choreo(name: "尾潮", span: 18) { _, _, _, rnd in
    Move(delay: pow(rnd, 3) * 18, dur: 6, spins: 1)
  },
  Choreo(name: "先涌后定", span: 7) { _, _, _, rnd in
    Move(delay: pow(rnd, 0.35) * 7, dur: 5 + rnd * 8, spins: 1)
  },
  Choreo(name: "长醒", span: 30) { _, _, _, rnd in
    Move(delay: rnd * 30, dur: 4.5, spins: 1)
  }
]

let mediumChoreos: [Choreo] = [
  Choreo(name: "慢扫", span: 0) { _, _, _, _ in Move(delay: 0, dur: 20, spins: 1) },
  Choreo(name: "轻列波", span: 4) { col, _, _, _ in
    Move(delay: Double(col) / 7 * 4, dur: 12, spins: 1)
  },
  Choreo(name: "直落", span: 0) { _, _, _, _ in Move(delay: 0, dur: 18, spins: 0) },
  Choreo(name: "交错", span: 3.6) { col, _, _, rnd in
    Move(delay: (col % 2 == 1 ? 3 : 0) + rnd * 0.6, dur: 10, spins: 0)
  },
  Choreo(name: "微过冲", span: 2) { _, _, _, rnd in
    Move(delay: rnd * 2, dur: 10, spins: 0)
  }
]

struct Hand {
  var from: Double = 0
  var to: Double = 0
  var start: Double = 0
  var dur: Double = 0.001
  var c1x: Double = 0.62
  var c1y: Double = 0.02
  var c2x: Double = 0.28
  var c2y: Double = 1

  // 回弹专用：先冲到 to + over，再用 tailDur 秒收回 to
  var bounce = false
  var over: Double = 0
  var tailDur: Double = 0

  func angle(at now: Double) -> Double {
    if dur <= 0.001 { return to }
    let t = now - start
    if bounce, tailDur > 0, dur > tailDur {
      let mainDur = dur - tailDur
      if t <= mainDur {
        let u = min(1, max(0, t / mainDur))
        let e = 1 - pow(1 - u, 3)                  // 快到位置（冲到 to+over）
        return from + (over - from) * e
      }
      let u = min(1, max(0, (t - mainDur) / tailDur))
      let e = 1 - pow(1 - u, 3)                    // 短尾巴收回 to
      return over + (to - over) * e
    }
    let p = min(1, max(0, t / dur))
    let e = Easing.cubicBezier(p, c1x, c1y, c2x, c2y)
    return from + (to - from) * e
  }
}

enum Easing {
  static func cubic(_ t: Double, _ p1: Double, _ p2: Double) -> Double {
    let m = 1 - t
    return 3 * m * m * t * p1 + 3 * m * t * t * p2 + t * t * t
  }

  /// 先由 x 反解 t，再取 y（y 允许 >1，用来做回弹）
  static func cubicBezier(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
    if x <= 0 { return 0 }
    if x >= 1 { return 1 }
    var lo = 0.0, hi = 1.0, t = x
    for _ in 0..<26 {
      let xt = cubic(t, x1, x2)
      if abs(xt - x) < 1e-6 { break }
      if xt < x { lo = t } else { hi = t }
      t = (lo + hi) / 2
    }
    return cubic(t, y1, y2)
  }
}

// MARK: - 时钟模型 + 绘制

final class ClockClock {
  let handsCount = 36 * 2
  var hands: [Hand]

  // 显示与节奏开关
  var showSeconds = true
  var showColons = true
  var blinkColons = true
  var smooth = true
  var smoothSeconds = false
  var batteryThrottle = true
  var onBattery = false
  var spinStyle: SpinStyle = .mechanical
  var sweepDuration: Double = kDefaultSweep
  var motionMode: MotionMode = .medium { didSet { choreoBag = [] } }
  var hours12 = false

  private(set) var minute = ""
  private(set) var second = ""
  private(set) var blinkOn = true
  private(set) var lastChoreo = ""
  private var choreoBag: [Int] = []

  let face: CGFloat
  let pitch: CGFloat

  init() {
    hands = Array(repeating: Hand(), count: handsCount)
    face = (kBarHeight - 2 * kMargin) / 3.16
    pitch = face * (1 + kGapRatio)
  }

  var secondsSmooth: Bool {
    smooth && smoothSeconds && !(onBattery && batteryThrottle)
  }

  /// 电池供电时不再跳舞，只留秒位（省电优先）
  var effectiveMode: MotionMode {
    (onBattery && batteryThrottle) ? .quiet : motionMode
  }

  struct Layout {
    var xs: [CGFloat] = []        // 每列左边缘
    var colons: [CGFloat] = []    // 每个分隔的中心
    var width: CGFloat = 0
  }

  func layout() -> Layout {
    let faceGap = face * kGapRatio
    let sep = face * (showColons ? kSepColon : kSepPlain)
    let columns = showSeconds ? 12 : 8
    var out = Layout()
    var x: CGFloat = 0
    for i in 0..<columns {
      out.xs.append(x)
      let separator = (i == 3) || (i == 7 && showSeconds)
      if separator {
        out.colons.append(x + face + (faceGap + sep) / 2)
        x += face + faceGap + sep
      } else {
        x += face + faceGap
      }
    }
    out.width = out.xs.last! + face + kPadLeft + kPadRight
    return out
  }

  var imageSize: NSSize {
    NSSize(width: layout().width, height: kBarHeight)
  }

  func faceIndex(digit d: Int, clock k: Int) -> Int {
    let row = k / 2, col = k % 2
    if d < 4 { return row * 8 + d * 2 + col }
    return 24 + row * 4 + (d - 4) * 2 + col
  }

  func currentTime() -> String {
    let c = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
    return formattedTime(hour: c.hour ?? 0, minute: c.minute ?? 0,
                         second: c.second ?? 0, hours12: hours12)
  }

  func apply(_ time: String, at now: Double) {
    guard time.count >= 4 else { return }
    let hhmm = String(time.prefix(4))
    let hasSeconds = time.count >= 6
    if hhmm != minute {
      minute = hhmm
      setMinute(time, at: now)
    }
    guard hasSeconds else { return }
    let ss = String(time.suffix(2))
    if ss != second {
      second = ss
      setDigits(time, from: 4, to: 5, dur: secondsSmooth ? kTickDuration : 0.001, spin: false, now: now)
    }
    blinkOn = (Int(ss) ?? 0) % 2 == 0
  }

  /// 切模式 / 切小时制后，让下一枪 apply 把当前数字重新落位一次
  func resetDigits() {
    minute = ""
    second = ""
  }

  /// 时:分 换字：安静档直接落位，其余按编排给每根针各自的延迟 / 时长 / 圈数
  private func setMinute(_ time: String, at now: Double) {
    let chars = Array(time)
    let instant = !smooth || effectiveMode == .quiet
    let choreo = instant ? nil : nextChoreo()
    lastChoreo = instant ? "静止" : (choreo?.name ?? "")
    let scale = sweepDuration / kChoreoBase

    var plan: [(slot: Int, target: Double, move: Move)] = []
    plan.reserveCapacity(96)
    for d in 0...3 {
      guard let digit = Int(String(chars[d])) else { continue }
      for k in 0..<6 {
        let idx = faceIndex(digit: d, clock: k)
        let col = idx % 8, row = idx / 8
        for h in 0..<2 {
          var move = Move(delay: 0, dur: 0.001, spins: 0)
          if let c = choreo {
            move = c.build(col, row, h, Double.random(in: 0...1))
            move.delay *= scale
            move.dur *= scale
          }
          plan.append((idx * 2 + h, Double(glyphs[digit][k][h]), move))
        }
      }
    }

    // 整轮编排要落在 55 秒内，免得下一分钟的换字撞上这一轮还没收尾
    let end = plan.map { $0.move.delay + $0.move.dur }.max() ?? 0
    let squeeze = end > 55 ? 55 / end : 1
    for p in plan {
      var move = p.move
      move.delay *= squeeze
      move.dur *= squeeze
      setHand(p.slot, target: p.target, move: move, now: now)
    }
  }

  private func nextChoreo() -> Choreo? {
    let list = effectiveMode == .active ? activeChoreos : mediumChoreos
    guard !list.isEmpty else { return nil }
    if choreoBag.isEmpty { choreoBag = Array(list.indices).shuffled() }
    return list[choreoBag.removeLast()]
  }

  private func setHand(_ slot: Int, target: Double, move: Move, now: Double) {
    let current = hands[slot].angle(at: now)
    let base = current.truncatingRemainder(dividingBy: 360)
    let from360 = base < 0 ? base + 360 : base
    var delta = target - from360
    delta = delta.truncatingRemainder(dividingBy: 360)
    if delta < 0 { delta += 360 }
    if move.spins > 0 { delta += 360 * Double(move.spins) }
    if delta <= 0.0005 { return }
    let curve = spinStyle.curve
    let over = spinStyle.isBounce ? min(14, delta * 0.05) : 0
    let tail = spinStyle.isBounce ? min(0.5, max(0.2, move.dur * 0.05)) : 0
    hands[slot] = Hand(from: current, to: current + delta,
                       start: now + move.delay, dur: max(move.dur, 0.001),
                       c1x: curve.0, c1y: curve.1, c2x: curve.2, c2y: curve.3,
                       bounce: spinStyle.isBounce, over: current + delta + over, tailDur: tail)
  }

  func setDigits(_ time: String, from: Int, to: Int, dur: Double, spin: Bool, now: Double) {
    let chars = Array(time)
    let curve = spinStyle.curve
    for d in from...to {
      guard let digit = Int(String(chars[d])) else { continue }
      for k in 0..<6 {
        let idx = faceIndex(digit: d, clock: k)
        for h in 0..<2 {
          let slot = idx * 2 + h
          let current = hands[slot].angle(at: now)
          let base = current.truncatingRemainder(dividingBy: 360)
          let from360 = base < 0 ? base + 360 : base
          var delta = Double(glyphs[digit][k][h]) - Double(from360)
          delta = delta.truncatingRemainder(dividingBy: 360)
          if delta < 0 { delta += 360 }
          if spin { delta += 360 }
          if delta <= 0.0005 { continue }
          let over = spinStyle.isBounce ? min(14, delta * 0.05) : 0
          let tail = spinStyle.isBounce ? min(0.5, max(0.2, dur * 0.05)) : 0
          hands[slot] = Hand(from: current, to: current + delta, start: now, dur: dur,
                             c1x: curve.0, c1y: curve.1, c2x: curve.2, c2y: curve.3,
                             bounce: spinStyle.isBounce, over: current + delta + over, tailDur: tail)
        }
      }
    }
  }

  /// 当前所有指针角度（量化）+ 冒号相位，用于判断这一帧要不要重绘。
  /// 用整数哈希而不是拼字符串：10Hz 下每秒省掉近百次字符串分配。
  func signature(at now: Double) -> Int {
    var h = 17
    for hand in hands {
      h = h &* 31 &+ Int((hand.angle(at: now) / 1.5).rounded())
    }
    h = h &* 31 &+ (blinkOn ? 1 : 0)
    h = h &* 31 &+ (showColons ? 1 : 0)
    h = h &* 31 &+ (showSeconds ? 1 : 0)
    return h
  }

  func isAnimating(at now: Double) -> Bool {
    hands.contains { $0.start + $0.dur > now }
  }

  func draw(in rect: NSRect, scale: CGFloat) {
    let geo = layout()
    let hpx = rect.height * scale
    let count = showSeconds ? 12 : 8
    let ink = NSColor.black
    ink.setFill()
    ink.setStroke()

    let path = NSBezierPath()                       // 所有指针一次 stroke
    path.lineWidth = max(1.1, kStrokeRatio * face) * scale
    path.lineCapStyle = .butt
    let now = CACurrentMediaTime()
    for col in 0..<count {
      for row in 0..<3 {
        let idx = col < 8 ? row * 8 + col : 24 + row * 4 + (col - 8)
        let cx = (geo.xs[col] + face / 2 + kPadLeft) * scale
        let cyTop = (kMargin + CGFloat(row) * pitch + face / 2) * scale
        for h in 0..<2 {
          let rad = hands[idx * 2 + h].angle(at: now) * .pi / 180
          let ex = cx + sin(rad) * kHandRatio * face * scale
          let eyTop = cyTop - cos(rad) * kHandRatio * face * scale
          path.move(to: NSPoint(x: cx, y: hpx - cyTop))
          path.line(to: NSPoint(x: ex, y: hpx - eyTop))
        }
      }
    }
    path.stroke()

    // 冒号：最后一个跟着秒跳动，前面的常亮
    let midY = (kMargin + pitch + face / 2) * scale
    let pipD = kPipRatio * face * scale
    let offset = kPipOffset * face * scale
    for (i, colonX) in geo.colons.enumerated() {
      let isLast = i == geo.colons.count - 1
      if isLast && blinkColons && !blinkOn { continue }
      let cx = (colonX + kPadLeft) * scale
      for dy in [-offset, offset] {
        let rect = NSRect(x: cx - pipD / 2, y: hpx - (midY + dy) - pipD / 2, width: pipD, height: pipD)
        let pip = NSBezierPath(ovalIn: rect)
        pip.fill()
      }
    }
  }
}

// MARK: - 版本

func formattedTime(hour: Int, minute: Int, second: Int, hours12: Bool) -> String {
  var h = hour
  if hours12 {
    h = hour % 12
    if h == 0 { h = 12 }
  }
  return String(format: "%02d%02d%02d", h, minute, second)
}

func versionParts(_ v: String) -> [Int] {
  v.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
    .split(separator: ".")
    .map { Int($0) ?? 0 }
}

func isVersionNewer(_ remote: String, than local: String) -> Bool {
  let r = versionParts(remote), l = versionParts(local)
  for i in 0..<max(r.count, l.count) {
    let a = i < r.count ? r[i] : 0
    let b = i < l.count ? l[i] : 0
    if a != b { return a > b }
  }
  return false
}

// MARK: - 电源

func currentPowerIsBattery() -> Bool {
  if ProcessInfo.processInfo.environment["CLOCKCLOCK_BATTERY"] == "1" { return true }
  guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
        let type = IOPSGetProvidingPowerSourceType(snapshot)?.takeUnretainedValue() else { return false }
  return (type as String) == (kIOPSBatteryPowerValue as String)
}

// MARK: - 应用

final class AppDelegate: NSObject, NSApplicationDelegate {
  private var statusItem: NSStatusItem!
  private var clock = ClockClock()
  private var tickTimer: Timer?
  private var renderTimer: Timer?
  private var signalSources: [DispatchSourceSignal] = []
  private var renderCount = 0

  private var latestTag: String?
  private var latestURL: URL?
  private var hasUpdate = false
  private var updateItem: NSMenuItem?
  private var checkItem: NSMenuItem?
  private var autoCheckTimer: Timer?

  private var localVersion: String {
    Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
  }

  private let repo = "CooperZhuang/clockclock-24"

  private let defaults = UserDefaults.standard
  private let loginLabel = "com.cooper.clockclock-menubar"
  private var appPath: String { Bundle.main.bundlePath }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let d = defaults
    clock.showSeconds = d.object(forKey: "showSeconds") as? Bool ?? true
    clock.showColons = d.object(forKey: "showColons") as? Bool ?? true
    clock.blinkColons = d.object(forKey: "blinkColons") as? Bool ?? true
    clock.smooth = d.object(forKey: "smooth") as? Bool ?? true
    clock.smoothSeconds = d.object(forKey: "smoothSeconds") as? Bool ?? false
    clock.batteryThrottle = d.object(forKey: "batteryThrottle") as? Bool ?? true
    clock.spinStyle = SpinStyle(rawValue: d.integer(forKey: "spinStyle")) ?? .mechanical
    let sweep = d.integer(forKey: "sweepSeconds")
    clock.sweepDuration = sweep > 0 ? Double(sweep) : kDefaultSweep
    if let raw = d.object(forKey: "motionMode") as? Int, let mode = MotionMode(rawValue: raw) {
      clock.motionMode = mode
    }
    clock.hours12 = d.object(forKey: "hours12") as? Bool ?? false
    if let env = ProcessInfo.processInfo.environment["CLOCKCLOCK_MODE"]?.lowercased() {
      if env == "active" { clock.motionMode = .active }
      if env == "medium" { clock.motionMode = .medium }
      if env == "quiet" { clock.motionMode = .quiet }
    }
    if ProcessInfo.processInfo.environment["CLOCKCLOCK_H12"] == "1" { clock.hours12 = true }
    clock.onBattery = currentPowerIsBattery()

    statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    statusItem.button?.imagePosition = .imageOnly
    statusItem.button?.toolTip = "ClockClock"

    buildMenu()
    refreshMenuStates()
    applyStateNow()
    scheduleTick()

    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(wakeUp),
      name: NSWorkspace.didWakeNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(powerChanged),
      name: Notification.Name("ClockClockPowerChanged"), object: nil)

    // 电源变化（插拔电源、切换到电池）
    let powerCallback: IOPowerSourceCallbackType = { _ in
      NotificationCenter.default.post(name: Notification.Name("ClockClockPowerChanged"), object: nil)
    }
    if let source = IOPSNotificationCreateRunLoopSource(powerCallback, nil)?.takeRetainedValue() {
      CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    // 调试钩子：kill -USR1 导出当前帧；kill -USR2 切换开机自启
    let src1 = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    src1.setEventHandler { [weak self] in self?.dumpFrame() }
    src1.resume()
    signal(SIGUSR1, SIG_IGN)
    signalSources.append(src1)

    let src2 = DispatchSource.makeSignalSource(signal: SIGUSR2, queue: .main)
    src2.setEventHandler { [weak self] in
      guard let self else { return }
      self.setLogin(!self.isLoginInstalled)
      self.refreshMenuStates()
      self.appendLog("login=\(self.isLoginInstalled)")
    }
    src2.resume()
    signal(SIGUSR2, SIG_IGN)
    signalSources.append(src2)

    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in self?.reportFrame() }

    // 调试：CLOCKCLOCK_TRACE=1 时以 10Hz 记录第一根针的动画曲线
    if ProcessInfo.processInfo.environment["CLOCKCLOCK_TRACE"] == "1" {
      let trace = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
        guard let self else { return }
        let n = CACurrentMediaTime()
        let h = self.clock.hands[0]
        self.appendLog(String(format: "trace start=%.3f now=%.3f from=%.2f to=%.2f over=%.2f tail=%.2f angle=%.2f",
                              h.start, n, h.from, h.to, h.over, h.tailDur, h.angle(at: n)))
      }
      RunLoop.main.add(trace, forMode: .common)
    }

    // 自动检查更新（默认开，启动 8 秒后一次，之后每 6 小时）
    if defaults.object(forKey: "autoUpdateCheck") as? Bool ?? true {
      DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.checkForUpdates(manual: false) }
      autoCheckTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
        self?.checkForUpdates(manual: false)
      }
      if let t = autoCheckTimer { RunLoop.main.add(t, forMode: .common) }
    }
  }

  // MARK: 菜单

  private func buildMenu() {
    let menu = NSMenu()
    menu.addItem(item("显示秒", #selector(toggleSeconds), nil, state: clock.showSeconds))
    menu.addItem(item("显示冒号", #selector(toggleColons), nil, state: clock.showColons))
    menu.addItem(item("冒号跳动", #selector(toggleBlink), nil, state: clock.blinkColons))
    menu.addItem(.separator())

    let motion = NSMenuItem(title: "运动模式", action: nil, keyEquivalent: "")
    let motionMenu = NSMenu()
    for mode in MotionMode.allCases {
      let i = NSMenuItem(title: mode.title, action: #selector(pickMotionMode(_:)), keyEquivalent: "")
      i.target = self
      i.tag = mode.rawValue
      i.state = mode == clock.motionMode ? .on : .off
      motionMenu.addItem(i)
    }
    motion.submenu = motionMenu
    menu.addItem(motion)
    menu.addItem(item("12 小时制", #selector(toggleHours12), nil, state: clock.hours12))

    menu.addItem(.separator())
    menu.addItem(item("平滑扫动", #selector(toggleSmooth), nil, state: clock.smooth))
    menu.addItem(item("秒位平滑", #selector(toggleSmoothSeconds), nil, state: clock.smoothSeconds))
    menu.addItem(item("电池时秒位直接跳", #selector(toggleBatteryThrottle), nil, state: clock.batteryThrottle))

    let spin = NSMenuItem(title: "旋转动画", action: nil, keyEquivalent: "")
    let sub = NSMenu()
    for style in SpinStyle.allCases {
      let i = NSMenuItem(title: style.title, action: #selector(pickSpinStyle(_:)), keyEquivalent: "")
      i.target = self
      i.tag = style.rawValue
      i.state = style == clock.spinStyle ? .on : .off
      sub.addItem(i)
    }
    spin.submenu = sub
    menu.addItem(spin)

    let sweepItem = NSMenuItem(title: "换字时长", action: nil, keyEquivalent: "")
    let sweepMenu = NSMenu()
    for secs in kSweepChoices {
      let i = NSMenuItem(title: "\(Int(secs)) 秒", action: #selector(pickSweepDuration(_:)), keyEquivalent: "")
      i.target = self
      i.tag = Int(secs)
      sweepMenu.addItem(i)
    }
    sweepItem.submenu = sweepMenu
    menu.addItem(sweepItem)

    menu.addItem(.separator())
    menu.addItem(item("开机自启", #selector(toggleLogin), nil, state: isLoginInstalled))
    menu.addItem(item("自动检查更新", #selector(toggleAutoCheck), nil,
                      state: defaults.object(forKey: "autoUpdateCheck") as? Bool ?? true))
    let update = item("有新版本", #selector(openReleasePage), nil)
    update.isHidden = true
    updateItem = update
    menu.addItem(update)
    let check = item("检查更新", #selector(checkUpdatesNow), nil)
    checkItem = check
    menu.addItem(check)
    if let web = Bundle.main.object(forInfoDictionaryKey: "ClockClockWebPage") as? String {
      let open = item("打开网页版", #selector(openWebPage), nil)
      open.representedObject = web
      menu.addItem(open)
    }
    menu.addItem(.separator())
    menu.addItem(item("退出", #selector(quit), "q"))
    statusItem.menu = menu
  }

  private func item(_ title: String, _ action: Selector, _ key: String?, state: Bool = false) -> NSMenuItem {
    let i = NSMenuItem(title: title, action: action, keyEquivalent: key ?? "")
    i.target = self
    i.state = state ? .on : .off
    return i
  }

  private func refreshMenuStates() {
    guard let menu = statusItem.menu else { return }
    for i in menu.items {
      switch i.action {
      case #selector(toggleSeconds): i.state = clock.showSeconds ? .on : .off
      case #selector(toggleColons):
        i.state = clock.showColons ? .on : .off
      case #selector(toggleBlink):
        i.state = clock.blinkColons ? .on : .off
        i.isEnabled = clock.showColons
      case #selector(toggleSmooth): i.state = clock.smooth ? .on : .off
      case #selector(toggleSmoothSeconds):
        i.state = clock.smoothSeconds ? .on : .off
        i.isEnabled = clock.smooth
      case #selector(toggleBatteryThrottle):
        i.state = clock.batteryThrottle ? .on : .off
        i.isEnabled = clock.smoothSeconds
      case #selector(toggleHours12): i.state = clock.hours12 ? .on : .off
      default: break
      }
    }
    for i in menu.items {
      if i.title == "运动模式", let sub = i.submenu {
        for m in sub.items { m.state = m.tag == clock.motionMode.rawValue ? .on : .off }
      }
      if i.title == "旋转动画", let sub = i.submenu {
        for m in sub.items { m.state = m.tag == clock.spinStyle.rawValue ? .on : .off }
      }
      if i.title == "换字时长", let sub = i.submenu {
        i.isEnabled = clock.smooth
        for m in sub.items { m.state = Double(m.tag) == clock.sweepDuration ? .on : .off }
      }
    }
    updateItem?.isHidden = !hasUpdate
    if hasUpdate, let tag = latestTag { updateItem?.title = "有新版本 \(tag)（点开查看）" }
  }

  // MARK: 状态推进

  private func applyStateNow() {
    clock.onBattery = currentPowerIsBattery()
    let now = CACurrentMediaTime()
    clock.apply(clock.currentTime(), at: now)
    redraw()
    ensureRendering(at: now)
    appendLog("painted=\(clock.currentTime()) image=\(clock.imageSize.width)x\(clock.imageSize.height) onBattery=\(clock.onBattery) mode=\(clock.effectiveMode.title) choreo=\(clock.lastChoreo)")
  }

  private func scheduleTick() {
    tickTimer?.invalidate()
    let now = Date()
    let frac = now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)
    let fire = Date().addingTimeInterval(1.0 - frac + 0.01)
    tickTimer = Timer(fire: fire, interval: 0, repeats: false) { [weak self] _ in
      guard let self else { return }
      let t = CACurrentMediaTime()
      self.clock.apply(self.clock.currentTime(), at: t)
      self.redraw()
      self.ensureRendering(at: t)
      self.scheduleTick()
    }
    RunLoop.main.add(tickTimer!, forMode: .common)
  }

  private func ensureRendering(at now: Double) {
    let busy = clock.smooth && clock.isAnimating(at: now)
    if busy {
      guard renderTimer == nil else { return }
      lastSignature = .min
      let t = Timer(timeInterval: 1.0 / kFrameRate, repeats: true) { [weak self] _ in
        guard let self else { return }
        let n = CACurrentMediaTime()
        let sig = self.clock.signature(at: n)
        if sig != self.lastSignature {
          self.lastSignature = sig
          self.redraw()
        }
        if !self.clock.isAnimating(at: n) { self.stopRendering() }
      }
      RunLoop.main.add(t, forMode: .common)
      renderTimer = t
    } else {
      stopRendering()
    }
  }

  private func stopRendering() {
    renderTimer?.invalidate()
    renderTimer = nil
  }

  private var lastSignature = 0

  // MARK: 绘制

  private func redraw() {
    guard let button = statusItem.button else { return }
    button.image = renderImage()
  }

  private func renderImage() -> NSImage {
    renderCount += 1
    let size = clock.imageSize
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let pxW = Int((size.width * scale).rounded(.up))
    let pxH = Int((size.height * scale).rounded(.up))
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                              isPlanar: false, colorSpaceName: .deviceRGB,
                              bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: size.width, height: size.height).fill(using: .copy)
    clock.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height), scale: scale)
    NSGraphicsContext.restoreGraphicsState()
    rep.size = size

    let image = NSImage(size: size)
    image.addRepresentation(rep)
    image.isTemplate = true
    return image
  }

  /// kill -USR1：把当前这一帧原样导出，便于核对
  private func dumpFrame() {
    guard let image = statusItem.button?.image else { return }
    let size = image.size
    let scale = NSScreen.main?.backingScaleFactor ?? 2
    let pxW = Int((size.width * scale).rounded(.up))
    let pxH = Int((size.height * scale).rounded(.up))
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
                                     bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                     isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else { return }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: CGFloat(pxW), height: CGFloat(pxH)).fill(using: .copy)
    image.draw(in: NSRect(x: 0, y: 0, width: CGFloat(pxW), height: CGFloat(pxH)))
    NSGraphicsContext.restoreGraphicsState()
    try? rep.representation(using: .png, properties: [:])?
      .write(to: URL(fileURLWithPath: "/tmp/clockclock-menubar-frame.png"))
    let t = CACurrentMediaTime()
    let probe = (0..<4).map { String(format: "%.2f", clock.hands[$0].angle(at: t)) }.joined(separator: ",")
    appendLog("dump renders=\(renderCount) sec=\(clock.second) blink=\(clock.blinkOn) mode=\(clock.effectiveMode.title) choreo=\(clock.lastChoreo) probe=\(probe)")
  }

  private func reportFrame() {
    guard let window = statusItem.button?.window else { return }
    let f = window.frame
    let screenH = NSScreen.main?.frame.height ?? 0
    let topY = screenH - (f.origin.y + f.height)
    appendLog("frame top-left=(x: \(f.origin.x), y: \(topY), w: \(f.width), h: \(f.height)) image=\(statusItem.button?.image?.size ?? .zero) menuItems=\(statusItem.menu?.items.count ?? 0) onBattery=\(clock.onBattery)")
  }

  private var logEnabled: Bool { ProcessInfo.processInfo.environment["CLOCKCLOCK_LOG"] == "1" }

  private func appendLog(_ line: String) {
    guard logEnabled else { return }
    let stamp = ISO8601DateFormatter().string(from: Date())
    let url = URL(fileURLWithPath: "/tmp/clockclock-menubar.log")
    let text = "\(stamp) \(line)\n"
    if let handle = try? FileHandle(forWritingTo: url) {
      handle.seekToEndOfFile()
      handle.write(text.data(using: .utf8) ?? Data())
      try? handle.close()
    } else {
      try? text.write(to: url, atomically: true, encoding: .utf8)
    }
  }

  // MARK: 动作

  private func afterToggle() {
    redraw()
    ensureRendering(at: CACurrentMediaTime())
    refreshMenuStates()
  }

  @objc private func toggleSeconds() {
    clock.showSeconds.toggle()
    defaults.set(clock.showSeconds, forKey: "showSeconds")
    afterToggle()
  }

  @objc private func toggleColons() {
    clock.showColons.toggle()
    defaults.set(clock.showColons, forKey: "showColons")
    afterToggle()
  }

  @objc private func toggleBlink() {
    clock.blinkColons.toggle()
    defaults.set(clock.blinkColons, forKey: "blinkColons")
    afterToggle()
  }

  @objc private func toggleSmooth() {
    clock.smooth.toggle()
    defaults.set(clock.smooth, forKey: "smooth")
    applyStateNow()
  }

  @objc private func toggleSmoothSeconds() {
    clock.smoothSeconds.toggle()
    defaults.set(clock.smoothSeconds, forKey: "smoothSeconds")
    applyStateNow()
  }

  @objc private func toggleBatteryThrottle() {
    clock.batteryThrottle.toggle()
    defaults.set(clock.batteryThrottle, forKey: "batteryThrottle")
    applyStateNow()
  }

  @objc private func pickMotionMode(_ sender: NSMenuItem) {
    clock.motionMode = MotionMode(rawValue: sender.tag) ?? .medium
    defaults.set(clock.motionMode.rawValue, forKey: "motionMode")
    clock.resetDigits()
    applyStateNow()
    refreshMenuStates()
    appendLog("motionMode=\(clock.motionMode.title) effective=\(clock.effectiveMode.title)")
  }

  @objc private func toggleHours12() {
    clock.hours12.toggle()
    defaults.set(clock.hours12, forKey: "hours12")
    clock.resetDigits()
    applyStateNow()
    appendLog("hours12=\(clock.hours12)")
  }

  @objc private func pickSpinStyle(_ sender: NSMenuItem) {
    clock.spinStyle = SpinStyle(rawValue: sender.tag) ?? .mechanical
    defaults.set(sender.tag, forKey: "spinStyle")
    refreshMenuStates()
  }

  @objc private func pickSweepDuration(_ sender: NSMenuItem) {
    clock.sweepDuration = Double(sender.tag)
    defaults.set(sender.tag, forKey: "sweepSeconds")
    refreshMenuStates()
    appendLog("sweepDuration=\(Int(clock.sweepDuration))")
  }

  @objc private func toggleAutoCheck() {
    let on = !(defaults.object(forKey: "autoUpdateCheck") as? Bool ?? true)
    defaults.set(on, forKey: "autoUpdateCheck")
    if on {
      checkForUpdates(manual: false)
      autoCheckTimer?.invalidate()
      autoCheckTimer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
        self?.checkForUpdates(manual: false)
      }
      if let t = autoCheckTimer { RunLoop.main.add(t, forMode: .common) }
    } else {
      autoCheckTimer?.invalidate()
      autoCheckTimer = nil
    }
    refreshMenuStates()
  }

  @objc private func checkUpdatesNow() {
    checkForUpdates(manual: true)
  }

  @objc private func openReleasePage() {
    guard let url = latestURL else { return }
    NSWorkspace.shared.open(url)
  }

  private func flashCheckItem(_ text: String) {
    checkItem?.title = text
    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
      self?.checkItem?.title = "检查更新"
    }
  }

  private func checkForUpdates(manual: Bool) {
    if let fake = ProcessInfo.processInfo.environment["CLOCKCLOCK_FAKE_LATEST"] {
      latestTag = fake
      latestURL = URL(string: "https://github.com/\(repo)/releases")
      hasUpdate = isVersionNewer(fake, than: localVersion)
      updateItem?.title = "有新版本 \(fake)（点开查看）"
      updateItem?.isHidden = !hasUpdate
      refreshMenuStates()
      appendLog("update fake=\(fake) newer=\(hasUpdate)")
      if manual { flashCheckItem(hasUpdate ? "发现新版本 \(fake)" : "已是最新（\(localVersion)）") }
      return
    }
    // 走 releases.atom：没有 API 60 次/小时的限制（这台机的出口 IP 经常被限）
    guard let url = URL(string: "https://github.com/\(repo)/releases.atom") else { return }
    var request = URLRequest(url: url, timeoutInterval: 12)
    request.setValue("ClockClock/\(localVersion)", forHTTPHeaderField: "User-Agent")
    URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
      guard let self else { return }
      var remote: String?
      if let data, let text = String(data: data, encoding: .utf8),
         let marker = text.range(of: "/releases/tag/") {
        var tag = ""
        for ch in text[marker.upperBound...] {
          if ch.isLetter || ch.isNumber || ch == "." || ch == "-" || ch == "_" { tag.append(ch) } else { break }
        }
        if !tag.isEmpty { remote = tag }
      }
      DispatchQueue.main.async {
        guard let tag = remote else {
          self.appendLog("update check failed: \(error?.localizedDescription ?? "no tag in feed")")
          if manual { self.flashCheckItem("检查更新失败") }
          return
        }
        self.latestTag = tag
        self.latestURL = URL(string: "https://github.com/\(self.repo)/releases/tag/\(tag)")
        self.hasUpdate = isVersionNewer(tag, than: self.localVersion)
        self.updateItem?.title = "有新版本 \(tag)（点开查看）"
        self.updateItem?.isHidden = !self.hasUpdate
        self.refreshMenuStates()
        self.appendLog("update check: remote=\(tag) local=\(self.localVersion) newer=\(self.hasUpdate)")
        if manual {
          self.flashCheckItem(self.hasUpdate ? "发现新版本 \(tag)" : "已是最新（\(self.localVersion)）")
        }
      }
    }.resume()
  }

  @objc private func toggleLogin() {
    setLogin(!isLoginInstalled)
    refreshMenuStates()
  }

  @objc private func openWebPage(_ sender: NSMenuItem) {
    if let path = sender.representedObject as? String, FileManager.default.fileExists(atPath: path) {
      NSWorkspace.shared.open(URL(fileURLWithPath: path))
      return
    }
    if let url = URL(string: "https://cooperzhuang.github.io/clockclock-24/") {
      NSWorkspace.shared.open(url)
    }
  }

  @objc private func quit() {
    NSApp.terminate(nil)
  }

  @objc private func wakeUp() {
    applyStateNow()
    scheduleTick()
  }

  @objc private func powerChanged() {
    let before = clock.onBattery
    clock.onBattery = currentPowerIsBattery()
    appendLog("power onBattery=\(clock.onBattery) (was \(before))")
    if before != clock.onBattery { applyStateNow() }
    refreshMenuStates()
    redraw()
  }

  // MARK: 开机自启（LaunchAgent，默认不装）

  private var loginPlistPath: String {
    NSHomeDirectory() + "/Library/LaunchAgents/\(loginLabel).plist"
  }

  private var isLoginInstalled: Bool {
    FileManager.default.fileExists(atPath: loginPlistPath)
  }

  private func setLogin(_ on: Bool) {
    let fm = FileManager.default
    let uid = getuid()
    if on {
      let binary = appPath + "/Contents/MacOS/ClockClock"
      let plist = """
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
      <dict>
        <key>Label</key><string>\(loginLabel)</string>
        <key>ProgramArguments</key><array><string>\(binary)</string></array>
        <key>RunAtLoad</key><true/>
        <key>ProcessType</key><string>Interactive</string>
      </dict>
      </plist>
      """
      do {
        try fm.createDirectory(atPath: NSHomeDirectory() + "/Library/LaunchAgents",
                               withIntermediateDirectories: true)
        try plist.write(toFile: loginPlistPath, atomically: true, encoding: .utf8)
        run("/bin/launchctl", ["bootstrap", "gui/\(uid)", loginPlistPath])
      } catch {
        NSLog("写入登录项失败: \(error)")
      }
    } else {
      run("/bin/launchctl", ["bootout", "gui/\(uid)/\(loginLabel)"])
      try? fm.removeItem(atPath: loginPlistPath)
    }
  }

  @discardableResult
  private func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    do { try p.run() } catch { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
  }
}

// MARK: - 入口

let args = CommandLine.arguments

func dumpOne(_ out: String, _ time: String, colons: Bool, seconds: Bool) {
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let clock = ClockClock()
  clock.showColons = colons
  clock.showSeconds = seconds
  let now = CACurrentMediaTime()
  clock.apply(seconds ? time : String(time.prefix(4)), at: now)
  clock.hands = clock.hands.map { Hand(from: $0.to, to: $0.to, start: 0, dur: 0.001) }
  let size = clock.imageSize
  let scale: CGFloat = 2
  let pxW = Int((size.width * scale).rounded(.up))
  let pxH = Int((size.height * scale).rounded(.up))
  let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pxW, pixelsHigh: pxH,
                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                             isPlanar: false, colorSpaceName: .deviceRGB,
                             bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
  NSColor.clear.setFill()
  NSRect(x: 0, y: 0, width: size.width, height: size.height).fill(using: .copy)
  clock.draw(in: NSRect(x: 0, y: 0, width: size.width, height: size.height), scale: scale)
  NSGraphicsContext.restoreGraphicsState()
  rep.size = size
  try? rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
  print("dumped \(time) colons=\(colons) seconds=\(seconds) -> \(out) (\(size.width)x\(size.height)pt, \(pxW)x\(pxH)px)")
}

if let i = args.firstIndex(of: "--fmt"), i + 1 < args.count {
  var hours12 = false
  for a in args[(i + 1)...] { if a.hasPrefix("--h12=") { hours12 = a.hasSuffix("1") } }
  let parts = args[i + 1].split(separator: ":").compactMap { Int($0) }
  let h = parts.count > 0 ? parts[0] : 0
  let m = parts.count > 1 ? parts[1] : 0
  let s = parts.count > 2 ? parts[2] : 0
  print(formattedTime(hour: h, minute: m, second: s, hours12: hours12))
  exit(0)
}

if let i = args.firstIndex(of: "--dump"), i + 1 < args.count {
  var time = String(format: "%02d%02d%02d",
                    Calendar.current.component(.hour, from: Date()),
                    Calendar.current.component(.minute, from: Date()),
                    Calendar.current.component(.second, from: Date()))
  var colons = true
  var seconds = true
  for a in args[(i + 1)...] {
    if a.hasPrefix("--colons=") { colons = a.hasSuffix("1") }
    else if a.hasPrefix("--seconds=") { seconds = a.hasSuffix("1") }
    else if a.count >= 4, Int(a) != nil { time = a }
  }
  dumpOne(args[i + 1], time, colons: colons, seconds: seconds)
  exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
