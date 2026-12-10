import Foundation

public enum LayoutMode: String, Codable, CaseIterable {
  case edge = "Edge Organizer"
  case strip = "Scrolling Strip"
}
public enum StripCentering: String, Codable, CaseIterable {
  case clipped = "Center When Clipped"
  case always = "Always Center"
  case minimal = "Minimal Reveal"
}
public struct StripPreferences: Codable, Equatable {
  public var innerGap = 8.0
  public var outerGap = 8.0
  public var sliver = 5.0
  public var centering = StripCentering.clipped
  public var sensitivity = 1.0
  public var reverse = false
  public var bareFingers = 0
  public var miniMap = true
  public var resumeSession = false
  public var presets = [0.25, 1.0 / 3, 0.5, 2.0 / 3, 0.75, 1]
  public init() {}
}

public enum StripAction: String, Codable, CaseIterable {
  case left = "Previous Column"
  case right = "Next Column"
  case up = "Previous Member"
  case down = "Next Member"
  case swapLeft = "Swap Left"
  case swapRight = "Swap Right"
  case swapUp = "Swap Up"
  case swapDown = "Swap Down"
  case first = "First Column"
  case last = "Last Column"
  case center = "Center Column"
  case cycle = "Cycle Width"
  case full = "Toggle Full Width"
  case match = "Match Column Widths"
  case stack = "Stack into Left Column"
  case extract = "Extract Window"
  case tabs = "Toggle Tabs"
  case equal = "Equalize Heights"
  case float = "Float or Reinsert Window"
  case raiseFloats = "Show Floating Windows"
  case transfer = "Send to Next Display"
  case two = "Two Across"
  case three = "Three Across"
  case leftTriple = "Left Stack"
  case rightTriple = "Right Stack"
  case four = "Four Window Grid"
  case five = "Five Window Grid"
  case six = "Six Window Grid"
  case resume = "Return to Strip"
}
struct StripColumn: Codable {
  var members: [WinID]
  var active: WinID
  var width = 0.5
  var previousWidth = 0.5
  var acceptedWidth: Double?
  var heightWeights = [WinID: Double]()
  var tabs = false
  init(_ id: WinID) {
    members = [id]
    active = id
  }
}
struct ScrollingStrip: Codable {
  var columns = [StripColumn]()
  var floated = Set<WinID>()
  var focused: WinID?
  var offset = 0.0
  var grid: StripAction?
  var gridStart: WinID?
  var ids: [WinID] { columns.flatMap(\.members) }
  var index: Int? { columns.firstIndex { $0.members.contains(focused ?? 0) } }
  mutating func reconcile(_ ordered: [WinID]) {
    let present = Set(ordered)
    for i in columns.indices {
      columns[i].members.removeAll { !present.contains($0) }
      if !columns[i].members.contains(columns[i].active), let first = columns[i].members.first {
        columns[i].active = first
      }
    }
    columns.removeAll { $0.members.isEmpty }
    let known = Set(ids).union(floated)
    let additions = ordered.filter { !known.contains($0) }.map(StripColumn.init)
    columns.insert(contentsOf: additions, at: index.map { $0 + 1 } ?? columns.count)
  }
  mutating func select(_ id: WinID) {
    focused = id
    if let i = index { columns[i].active = id }
  }
  mutating func act(_ action: StripAction, prefs: StripPreferences) {
    if action == .resume {
      grid = nil
      return
    }
    guard let id = focused else { return }
    if action == .float && floated.remove(id) != nil {
      columns.append(StripColumn(id))
      return
    }
    guard let i = index, let m = columns[i].members.firstIndex(of: id) else { return }
    let previous = max(0, i - 1)
    let next = min(columns.count - 1, i + 1)
    switch action {
    case .left: select(columns[previous].active)
    case .right: select(columns[next].active)
    case .first: select(columns[0].active)
    case .last: select(columns[columns.count - 1].active)
    case .up, .down, .swapUp, .swapDown:
      let n = min(
        columns[i].members.count - 1, max(0, m + ([.up, .swapUp].contains(action) ? -1 : 1)))
      if [.swapUp, .swapDown].contains(action) {
        columns[i].members.swapAt(m, n)
      } else {
        select(columns[i].members[n])
      }
    case .swapLeft: columns.swapAt(i, previous)
    case .swapRight: columns.swapAt(i, next)
    case .cycle:
      columns[i].width =
        prefs.presets.first { $0 > columns[i].width + 0.001 } ?? prefs.presets.first ?? 0.5
    case .full:
      if columns[i].width == 1 {
        columns[i].width = columns[i].previousWidth
      } else {
        columns[i].previousWidth = columns[i].width
        columns[i].width = 1
      }
    case .match:
      let width = columns[i].width
      for n in columns.indices { columns[n].width = width }
    case .equal: columns[i].heightWeights.removeAll()
    case .tabs: columns[i].tabs.toggle()
    case .stack, .extract, .float:
      if action == .stack && i == 0 || action == .extract && columns[i].members.count == 1 {
        return
      }
      columns[i].members.remove(at: m)
      if let first = columns[i].members.first { columns[i].active = first }
      if action == .stack {
        columns[i - 1].members.append(id)
        columns[i - 1].active = id
      }
      if action == .extract { columns.insert(StripColumn(id), at: i + 1) }
      if action == .float { floated.insert(id) }
      columns.removeAll { $0.members.isEmpty }
    case .two, .three, .four, .five, .six, .leftTriple, .rightTriple:
      grid = action
      gridStart = id
    default: break
    }
  }
  func logical(_ bounds: ScreenRect, _ prefs: StripPreferences) -> [ScreenRect] {
    let outer = min(64, max(0, prefs.outerGap))
    let gap = min(64, max(0, prefs.innerGap))
    var x = bounds.x + outer
    return columns.map { column in
      let width =
        column.acceptedWidth ?? max(1, (bounds.width - 2 * outer + gap) * column.width - gap)
      defer { x += width + gap }
      return ScreenRect(
        x: x, y: bounds.y + outer, width: width, height: max(1, bounds.height - 2 * outer))
    }
  }
  mutating func clamp(_ bounds: ScreenRect, _ prefs: StripPreferences) {
    let end = logical(bounds, prefs).last?.maxX ?? bounds.x
    offset = min(max(0, end + prefs.outerGap - bounds.maxX), max(0, offset))
  }
  mutating func reveal(_ bounds: ScreenRect, _ prefs: StripPreferences, center: Bool = false) {
    guard let i = index else { return }
    let r = logical(bounds, prefs)[i]
    let left = bounds.minX + prefs.outerGap
    let right = bounds.maxX - prefs.outerGap
    if center || prefs.centering == .always {
      offset = r.midX - bounds.midX
    } else if r.minX - offset < left || r.maxX - offset > right {
      if prefs.centering == .minimal {
        offset = r.minX - offset < left ? r.minX - left : r.maxX - right
      } else {
        offset = r.midX - bounds.midX
      }
    }
    clamp(bounds, prefs)
  }
  func landing(_ bounds: ScreenRect, _ prefs: StripPreferences, velocity: Double) -> WinID? {
    let target =
      bounds.midX + offset + min(bounds.width / 2, max(-bounds.width / 2, velocity * 0.15))
    let rects = logical(bounds, prefs)
    return rects.indices.min { abs(rects[$0].midX - target) < abs(rects[$1].midX - target) }.map {
      columns[$0].active
    }
  }
  func frames(
    _ bounds: ScreenRect, _ prefs: StripPreferences, avoiding neighbors: [ScreenRect] = []
  ) -> [WinID: ScreenRect] {
    var result = [WinID: ScreenRect]()
    for (i, var rect) in logical(bounds, prefs).enumerated() {
      rect.x = min(
        bounds.maxX - prefs.sliver, max(bounds.minX - rect.width + prefs.sliver, rect.x - offset))
      if rect.x <= bounds.minX - rect.width + prefs.sliver || rect.x >= bounds.maxX - prefs.sliver {
        // On a shared edge prefer a parking frame spilling into empty desktop space.
        let left = bounds.minX - rect.width + prefs.sliver
        let right = bounds.maxX - prefs.sliver
        let alternatives = [
          rect,
          ScreenRect(
            x: rect.x == left ? right : left, y: rect.y, width: rect.width, height: rect.height),
          ScreenRect(
            x: bounds.midX - rect.width / 2, y: bounds.maxY - prefs.sliver, width: rect.width,
            height: rect.height),
        ]
        func spill(_ r: ScreenRect) -> Double {
          neighbors.reduce(0) { $0 + (r.intersection($1)?.area ?? 0) }
        }
        rect = alternatives.dropFirst().reduce(rect) { spill($1) < spill($0) ? $1 : $0 }
      }
      let column = columns[i]
      let n = Double(column.members.count)
      let height = (rect.height - (n - 1) * prefs.innerGap) / n
      let weightSum = column.members.reduce(0.0) { $0 + (column.heightWeights[$1] ?? 1) }
      var y = rect.y
      for id in column.members {
        var frame = rect
        if !column.tabs && height >= 100 {
          frame.height = height * n * (column.heightWeights[id] ?? 1) / weightSum
          frame.y = y
          y += frame.height + prefs.innerGap
        }
        result[id] = frame
      }
    }
    if let grid, !ids.isEmpty {
      let start = ids.firstIndex(of: gridStart ?? 0) ?? 0
      let count =
        [
          StripAction.two: 2, .three: 3, .four: 4, .five: 5, .six: 6, .leftTriple: 3,
          .rightTriple: 3,
        ][grid] ?? 0
      let selected = (Array(ids[start...]) + Array(ids[..<start])).prefix(count)
      let triple = grid == .leftTriple || grid == .rightTriple
      let cols = triple || count == 4 ? 2 : min(3, selected.count)
      let rows = (selected.count + cols - 1) / cols
      let gap = prefs.innerGap
      let pad = prefs.outerGap
      let w = (bounds.width - 2 * pad - Double(cols - 1) * gap) / Double(cols)
      let h = (bounds.height - 2 * pad - Double(rows - 1) * gap) / Double(rows)
      for (j, id) in selected.enumerated() {
        let col = triple ? ((j == 0) == (grid == .leftTriple) ? 1 : 0) : j % cols
        let row = triple ? max(0, j - 1) : j / cols
        result[id] = ScreenRect(
          x: bounds.x + pad + Double(col) * (w + gap), y: bounds.y + pad + Double(row) * (h + gap),
          width: w, height: triple && j == 0 ? bounds.height - 2 * pad : h)
      }
    }
    return result
  }
}

extension StripAction {
  public var defaultBinding: KeyCombo? {
    let codes: [StripAction: UInt32] = [
      .transfer: 45, .left: 123, .right: 124, .up: 126, .down: 125, .swapLeft: 123, .swapRight: 124,
      .swapUp: 126, .swapDown: 125, .first: 33, .last: 30, .center: 8, .cycle: 15, .full: 3,
      .match: 11, .stack: 1, .extract: 1, .equal: 29, .tabs: 17, .float: 49, .raiseFloats: 39,
      .two: 19, .three: 20, .four: 21, .five: 23, .six: 22, .leftTriple: 123, .rightTriple: 124,
      .resume: 42,
    ]
    guard let code = codes[self] else { return nil }
    var mods: KeyModifiers = [.control, .option]
    if [.two, .three, .four, .five, .six, .leftTriple, .rightTriple, .resume].contains(self) {
      mods = [.control, .command]
    }
    if [.swapLeft, .swapRight, .swapUp, .swapDown, .extract].contains(self) { mods.insert(.shift) }
    return KeyCombo(keyCode: code, modifiers: mods)
  }
}

struct SavedStrip: Codable {
  var layout: ScrollingStrip
  var identities: [WinID: String]
}
