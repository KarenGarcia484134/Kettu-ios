import CoreGraphics
import Foundation

/// Where the vertical flowchart draws a workflow on iPhone/iPad: steps top to bottom, parallel steps
/// side by side in one row, branch continuations staying in their parent's column, forward join wires
/// running straight down clear corridors before meeting on the bus, and arrows back on lanes beside
/// the rows. Shared by both Task detail and Overview workflow detail.
public struct TaskFlowLayout: Equatable, Sendable {
  public struct Metrics: Equatable, Sendable {
    public var wide: CGFloat
    public var narrow: CGFloat
    public var colGap: CGFloat
    public var rowGap: CGFloat
    public var busGap: CGFloat
    public var laneStart: CGFloat
    public var laneGap: CGFloat
    public var labelRoom: CGFloat
    public var backInset: CGFloat
    public var slot: CGFloat
    public var pad: CGFloat
    public var left: CGFloat
    public var top: CGFloat
    public var stub: CGFloat

    public init(
      wide: CGFloat = 232,
      narrow: CGFloat = 180,
      colGap: CGFloat = 16,
      rowGap: CGFloat = 22,
      busGap: CGFloat = 44,
      laneStart: CGFloat = 18,
      laneGap: CGFloat = 14,
      labelRoom: CGFloat = 100,
      backInset: CGFloat = 32,
      slot: CGFloat = 14,
      pad: CGFloat = 12,
      left: CGFloat = 28,
      top: CGFloat = 10,
      stub: CGFloat = 30
    ) {
      self.wide = wide
      self.narrow = narrow
      self.colGap = colGap
      self.rowGap = rowGap
      self.busGap = busGap
      self.laneStart = laneStart
      self.laneGap = laneGap
      self.labelRoom = labelRoom
      self.backInset = backInset
      self.slot = slot
      self.pad = pad
      self.left = left
      self.top = top
      self.stub = stub
    }

    public static let standard = Metrics()
    public static let compact = Metrics(
      wide: 152,
      narrow: 104,
      colGap: 8,
      rowGap: 18,
      busGap: 32,
      laneStart: 12,
      laneGap: 10,
      labelRoom: 52,
      backInset: 14,
      slot: 10,
      pad: 8,
      left: 10,
      top: 10,
      stub: 28
    )

    /// Picks generous column widths when the container has room (such as iPad or 1–2 column
    /// workflows), shrinking down to `.compact` only on narrow phones with 3+ parallel columns so
    /// step names avoid unnecessary truncation.
    public static func adaptive(
      forAvailableWidth availableWidth: CGFloat,
      workflow: Workflow,
      edgeLabel: ((_ from: String, _ outcomes: [String], _ back: Bool) -> String)? = nil
    ) -> Metrics {
      let standard = TaskFlowLayout.of(workflow, metrics: .standard, edgeLabel: edgeLabel) { _ in 40 }
      if standard.width <= availableWidth {
        return .standard
      }
      let rows = TaskFlowLayout.rows(workflow)
      let rowCounts = Dictionary(grouping: workflow.steps) { rows[$0.id] ?? 0 }.values.map(\.count)
      let maxCols = max(1, rowCounts.max() ?? 1)
      let hasBackEdges = workflow.steps.contains { step in
        step.outcomes.contains { workflow.isBack(from: step.id, $0) }
      }
      // Estimate horizontal space reserved for side back-edge lanes & labels.
      let sideRoom: CGFloat = hasBackEdges ? (availableWidth >= 460 ? 150 : 140) : 28
      let colGap: CGFloat = availableWidth >= 460 ? 12 : 8
      let rawCol = floor((availableWidth - sideRoom - CGFloat(max(0, maxCols - 1)) * colGap) / CGFloat(maxCols))
      let narrow = min(Metrics.standard.narrow, max(Metrics.compact.narrow, rawCol))
      let wide = min(Metrics.standard.wide, max(Metrics.compact.wide, narrow + 44))
      return Metrics(
        wide: wide,
        narrow: narrow,
        colGap: colGap,
        rowGap: availableWidth >= 460 ? 20 : 18,
        busGap: availableWidth >= 460 ? 36 : 32,
        laneStart: availableWidth >= 460 ? 14 : 12,
        laneGap: availableWidth >= 460 ? 12 : 10,
        labelRoom: availableWidth >= 460 ? 64 : 56,
        backInset: availableWidth >= 460 ? 18 : 14,
        slot: availableWidth >= 460 ? 12 : 10,
        pad: availableWidth >= 460 ? 10 : 8,
        left: availableWidth >= 460 ? 14 : 10,
        top: 10,
        stub: 28
      )
    }
  }

  /// A step alone in its row, and one of several side by side (standard metrics).
  public static let wide: CGFloat = 232
  public static let narrow: CGFloat = 180
  public static let endSize: CGFloat = 28
  /// An early end's stub out of a step's side, before its circle.
  public static let stub: CGFloat = 30

  public struct Node: Equatable, Sendable {
    public let id: String
    public let x: CGFloat
    public let y: CGFloat
    public let width: CGFloat
    public let height: CGFloat
    public let row: Int

    public init(id: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, row: Int) {
      self.id = id
      self.x = x
      self.y = y
      self.width = width
      self.height = height
      self.row = row
    }
  }

  /// An outcome that ends the task from a step above the last row: a dashed stub out of the step's
  /// right side to a small end circle, its outcome's name over the stub.
  public struct Out: Identifiable, Equatable, Sendable {
    public let from: String
    public let outcomes: [String]
    public let end: TaskEnd
    /// Where the stub leaves the step, and the circle's center.
    public let start: CGPoint
    public let center: CGPoint
    public var id: String { "\(from)/out/\(end.rawValue)" }

    public init(from: String, outcomes: [String], end: TaskEnd, start: CGPoint, center: CGPoint) {
      self.from = from
      self.outcomes = outcomes
      self.end = end
      self.start = start
      self.center = center
    }
  }

  /// Where the task ends, by its center.
  public struct End: Equatable, Sendable {
    public let end: TaskEnd
    public let x: CGFloat
    public let y: CGFloat

    public init(end: TaskEnd, x: CGFloat, y: CGFloat) {
      self.end = end
      self.x = x
      self.y = y
    }
  }

  public struct Edge: Identifiable, Equatable, Sendable {
    public let id: String
    public let from: String
    /// The outcomes it stands for; empty for a review the person sends back.
    public let outcomes: [String]
    /// A step's id, or `end:done` / `end:dropped`.
    public let to: String
    public let back: Bool
    public let points: [CGPoint]
    /// Where its label sits: under the step or by where it arrives; for an arrow back, the anchor
    /// point on the outermost lane it clears.
    public let label: CGPoint
    /// Bounding box reserved for this edge's label in layout coordinates, guaranteed clear of
    /// step boxes, dashed lanes, and canvas edges.
    public let labelFrame: CGRect
    /// An arrow back's lane is at the right of the rows, so its words follow it to the right.
    public let rightLane: Bool
    /// Several arrows end at this step, which a dot marks where they meet.
    public var join: Bool

    public init(
      id: String,
      from: String,
      outcomes: [String],
      to: String,
      back: Bool,
      points: [CGPoint],
      label: CGPoint,
      labelFrame: CGRect = .zero,
      rightLane: Bool,
      join: Bool
    ) {
      self.id = id
      self.from = from
      self.outcomes = outcomes
      self.to = to
      self.back = back
      self.points = points
      self.label = label
      self.labelFrame = labelFrame
      self.rightLane = rightLane
      self.join = join
    }
  }

  public var width: CGFloat
  public var height: CGFloat
  public var nodes: [Node]
  public var ends: [End]
  public var edges: [Edge]
  public var outs: [Out]

  public static func endKey(_ end: TaskEnd) -> String { "end:\(end.rawValue)" }

  /// Conservative width estimate for edge labels so text (including send-back counts like `1/3`)
  /// stays clear of dashed lanes, step boxes, and canvas edges across both Latin and CJK scripts.
  public static func estimatedLabelWidth(_ text: String, fontSize: CGFloat = 10.5, isPill: Bool = false) -> CGFloat {
    let textW = text.unicodeScalars.reduce(CGFloat(0)) { sum, scalar in
      if (0x2E80...0xFFEF).contains(scalar.value) {
        return sum + fontSize * 1.05
      }
      let ch = Character(scalar)
      if ch.isUppercase {
        return sum + fontSize * 0.72
      }
      if " .,ilItfrj/".contains(ch) {
        return sum + fontSize * 0.42
      }
      return sum + fontSize * 0.64
    }
    return ceil(textW + (isPill ? 16 : 6))
  }

  /// The row of each step: one below the lowest step an arrow forward comes from.
  private static func rows(_ workflow: Workflow) -> [String: Int] {
    var rows: [String: Int] = [:]
    for (index, step) in workflow.steps.enumerated() {
      let from = workflow.steps.prefix(index).filter { other in
        other.outcomes.contains { !workflow.isBack(from: other.id, $0) && $0.to.contains(step.id) }
      }
      let previous = index == 0 ? -1 : rows[workflow.steps[index - 1].id] ?? 0
      rows[step.id] = from.isEmpty ? previous + 1 : (from.compactMap { rows[$0.id] }.max() ?? 0) + 1
    }
    return rows
  }

  // Vertical flowchart layout keeping branch continuations aligned in their parent column.
  // swift-format-ignore: FunctionBodyLength
  public static func of(
    _ workflow: Workflow,
    metrics: Metrics = .standard,
    edgeLabel: ((_ from: String, _ outcomes: [String], _ back: Bool) -> String)? = nil,
    height: (String) -> CGFloat
  ) -> TaskFlowLayout {
    let wide = metrics.wide
    let narrow = metrics.narrow
    let colGap = metrics.colGap
    let rowGap = metrics.rowGap
    let busGap = metrics.busGap
    let laneStart = metrics.laneStart
    let laneGap = metrics.laneGap
    let labelRoom = metrics.labelRoom
    let backInset = metrics.backInset
    let slot = metrics.slot
    let pad = metrics.pad
    let leftPad = metrics.left
    let top = metrics.top
    let stub = metrics.stub

    guard !workflow.steps.isEmpty else {
      return TaskFlowLayout(width: pad * 2, height: pad * 2, nodes: [], ends: [], edges: [], outs: [])
    }

    let rows = rows(workflow)
    let rowCount = (rows.values.max() ?? 0) + 1
    var byRow = Array(repeating: [String](), count: rowCount)
    for step in workflow.steps { byRow[rows[step.id] ?? 0].append(step.id) }

    // Precompute forward parents for each step (only strictly earlier rows).
    var forwardParents: [String: [String]] = [:]
    for step in workflow.steps {
      let fromRow = rows[step.id] ?? 0
      for outcome in step.outcomes where !workflow.isBack(from: step.id, outcome) {
        for to in outcome.to where (rows[to] ?? 0) > fromRow {
          if !(forwardParents[to]?.contains(step.id) ?? false) {
            forwardParents[to, default: []].append(step.id)
          }
        }
      }
    }

    // An end reached from above the last row is a stub at its step's side; the circles at the
    // bottom are for the rest.
    func early(_ stepId: String, _ outcome: WorkflowOutcome) -> Bool {
      outcome.end != nil && (rows[stepId] ?? 0) < rowCount - 1
    }
    let ends: [TaskEnd] = [.done, .dropped].filter { end in
      workflow.steps.contains { step in step.outcomes.contains { $0.end == end && !early(step.id, $0) } }
    }
    func ways(_ step: WorkflowStep) -> Int {
      Set(
        step.outcomes.filter { !workflow.isBack(from: step.id, $0) && !early(step.id, $0) }.map {
          $0.end.map { [endKey($0)] } ?? $0.to
        }
      ).count
    }
    func nodeWidth(_ count: Int) -> CGFloat { count > 1 ? narrow : wide }
    func rowWidth(_ count: Int, _ width: CGFloat) -> CGFloat {
      CGFloat(count) * width + CGFloat(max(0, count - 1)) * colGap
    }
    let maxRowCols = byRow.map(\.count).max() ?? 1
    let rowsWidth = max(
      byRow.map { rowWidth($0.count, nodeWidth($0.count)) }.max() ?? wide, rowWidth(ends.count, wide))
    let rowHeights = byRow.map { ids in ids.map(height).max() ?? 64 }

    // Place nodes relative to originX = 0 first so branch continuations keep their parent column,
    // and back-lane side placement knows each step's real horizontal column.
    struct RelSlot {
      let x: CGFloat
      let width: CGFloat
    }
    func relCentred(_ count: Int, _ index: Int, _ width: CGFloat) -> CGFloat {
      (rowsWidth - rowWidth(count, width)) / 2 + CGFloat(index) * (width + colGap)
    }

    var relSlots: [String: RelSlot] = [:]
    var branchPlaced: Set<String> = []
    for (row, ids) in byRow.enumerated() {
      var candidateSlots: [(id: String, slot: RelSlot)] = []
      var allBranchContinuations = !ids.isEmpty && ids.count < maxRowCols
      if allBranchContinuations {
        for id in ids {
          let parents = forwardParents[id] ?? []
          guard parents.count == 1, let parentId = parents.first,
            let parentRow = rows[parentId], parentRow < row,
            let parentSlot = relSlots[parentId],
            byRow[parentRow].count > 1 || branchPlaced.contains(parentId)
          else {
            allBranchContinuations = false
            break
          }
          candidateSlots.append((id, parentSlot))
        }
      }
      // Verify candidate branch columns do not overlap horizontally.
      if allBranchContinuations {
        let sorted = candidateSlots.sorted { $0.slot.x < $1.slot.x }
        for i in 1..<sorted.count {
          if sorted[i].slot.x < sorted[i - 1].slot.x + sorted[i - 1].slot.width + 2 {
            allBranchContinuations = false
            break
          }
        }
      }

      if allBranchContinuations {
        for (id, slot) in candidateSlots {
          relSlots[id] = slot
          branchPlaced.insert(id)
        }
      } else {
        let width = nodeWidth(ids.count)
        for (index, id) in ids.enumerated() {
          relSlots[id] = RelSlot(x: relCentred(ids.count, index, width), width: width)
        }
      }
    }

    /// Under a row: a short gap where one arrow goes straight down, room for a bus where they
    /// branch or meet.
    func gap(_ row: Int) -> CGFloat {
      let here = byRow[row]
      let next = row + 1 < rowCount ? byRow[row + 1] : []
      let nextCount = row + 1 < rowCount ? next.count : max(1, ends.count)
      let hereBranch = here.contains { branchPlaced.contains($0) }
      let nextBranch = next.contains { branchPlaced.contains($0) }
      let straight =
        here.count == 1 && nextCount == 1 && !hereBranch && !nextBranch
        && workflow.steps.first { $0.id == here[0] }.map { ways($0) <= 1 } ?? true
      return straight ? rowGap : busGap
    }

    // Arrows back, the shortest nearest the rows, each on its own lane at its side.
    struct Back {
      let from: String
      let outcome: String
      let to: String
    }
    let backs = workflow.steps.flatMap { step in
      step.outcomes.filter { workflow.isBack(from: step.id, $0) }.flatMap { outcome in
        outcome.to.map { Back(from: step.id, outcome: outcome.name, to: $0) }
      }
    }
    func row(of id: String) -> [String] { byRow[rows[id] ?? 0] }
    func isLeftSide(_ id: String) -> Bool {
      guard let s = relSlots[id] else { return false }
      return s.x <= 1 && (row(of: id).count > 1 || branchPlaced.contains(id))
    }
    func isRightSide(_ id: String) -> Bool {
      guard let s = relSlots[id] else { return false }
      return s.x + s.width >= rowsWidth - 1 && (row(of: id).count > 1 || branchPlaced.contains(id))
    }
    func span(_ back: Back) -> Int { (rows[back.from] ?? 0) - (rows[back.to] ?? 0) }
    var left: [Back] = []
    var right: [Back] = []
    for back in backs.sorted(by: { span($0) < span($1) }) {
      if isLeftSide(back.to) { left.append(back) } else { right.append(back) }
    }
    let labelGap: CGFloat = 6
    let backLabelFont: CGFloat = 10.5
    let pillLabelFont: CGFloat = 10.5
    func resolvedLabel(_ from: String, _ outcomes: [String], _ back: Bool) -> String {
      if let edgeLabel { return edgeLabel(from, outcomes, back) }
      let base = outcomes.joined(separator: " / ")
      if back, !base.isEmpty {
        let step = workflow.steps.first { $0.id == from }
        let limit = step?.outcomes.first { outcomes.contains($0.name) }?.limit ?? workflow.sendBackLimit
        return limit > 0 ? "\(base) \(limit)/\(limit)" : base
      }
      return base
    }
    func backLabelW(_ back: Back) -> CGFloat {
      let text = resolvedLabel(back.from, back.outcome.isEmpty ? [] : [back.outcome], true)
      return max(labelRoom, estimatedLabelWidth(text, fontSize: backLabelFont, isPill: false))
    }

    var rowTops: [CGFloat] = [top]
    for row in 0..<rowCount { rowTops.append(rowTops[row] + rowHeights[row] + gap(row)) }
    func rowY(_ row: Int) -> CGFloat { rowTops[row] }

    // Precompute vertical lane spans for back-edges so any inner lane's label clears outer lanes
    // that pass vertically across its y coordinate, and reserve exact side room for every label.
    func backSideRoom(_ list: [Back]) -> CGFloat {
      guard !list.isEmpty else { return 0 }
      var exits: [String: Int] = [:]
      var entries: [String: Int] = [:]
      var spans: [(idx: Int, low: CGFloat, high: CGFloat, midY: CGFloat, labelW: CGFloat)] = []
      for (idx, back) in list.enumerated() {
        let fr = rows[back.from] ?? 0
        let tr = rows[back.to] ?? 0
        let exit = CGFloat(exits[back.from, default: 0])
        let entry = CGFloat(entries[back.to, default: 0])
        exits[back.from, default: 0] += 1
        entries[back.to, default: 0] += 1
        let low = rowY(fr) + rowHeights[fr] - backInset - exit * slot
        let high = rowY(tr) + backInset + entry * slot
        spans.append((idx, max(low, high), min(low, high), (low + high) / 2, backLabelW(back)))
      }
      var maxRoom: CGFloat = 0
      for item in spans {
        var outerIdx = item.idx
        for other in spans where item.midY >= other.high - 10 && item.midY <= other.low + 10 {
          outerIdx = max(outerIdx, other.idx)
        }
        let dist = laneStart + CGFloat(outerIdx) * laneGap + labelGap + item.labelW
        maxRoom = max(maxRoom, dist)
      }
      return maxRoom
    }

    // Check if any forward skip-row edge actually needs the left side-lane (blocked corridor),
    // and reserve exact room so its centered pill clears both the left canvas edge and step boxes.
    var blockedSkipLabelWidths: [CGFloat] = []
    for step in workflow.steps {
      guard let fromSlot = relSlots[step.id] else { continue }
      let fromRow = rows[step.id] ?? 0
      struct PreWay {
        let key: String
        var names: [String]
        let targets: [String]
      }
      var preWays: [PreWay] = []
      for outcome in step.outcomes where !workflow.isBack(from: step.id, outcome) && outcome.end == nil {
        let key = outcome.to.joined(separator: "|")
        if let idx = preWays.firstIndex(where: { $0.key == key }) {
          preWays[idx].names.append(outcome.name)
        } else {
          preWays.append(PreWay(key: key, names: [outcome.name], targets: outcome.to))
        }
      }
      for (j, way) in preWays.enumerated() {
        let exitX = fromSlot.x + fromSlot.width * CGFloat(j + 1) / CGFloat(preWays.count + 1)
        for to in way.targets {
          guard let targetRow = rows[to], targetRow > fromRow + 1 else { continue }
          var blocked = false
          for r in (fromRow + 1)..<targetRow {
            for midId in byRow[r] {
              if let mid = relSlots[midId], exitX >= mid.x - 6 && exitX <= mid.x + mid.width + 6 {
                blocked = true
              }
            }
          }
          if blocked {
            let text = resolvedLabel(step.id, way.names, false)
            blockedSkipLabelWidths.append(estimatedLabelWidth(text, fontSize: pillLabelFont, isPill: true))
          }
        }
      }
    }

    let skipLaneClearance: CGFloat = 8
    var skipRoom: CGFloat = 0
    for (idx, w) in blockedSkipLabelWidths.enumerated() {
      let laneOffset = max(laneStart, w / 2 + skipLaneClearance) + CGFloat(idx) * max(laneGap, 12)
      skipRoom = max(skipRoom, laneOffset + w / 2)
    }

    let leftRoom = max(backSideRoom(left), skipRoom)
    let rightRoom = backSideRoom(right)
    let originX = max(leftPad, pad + leftRoom)

    let nodes = byRow.enumerated().flatMap { row, ids in
      ids.map { id -> Node in
        let s = relSlots[id] ?? RelSlot(x: 0, width: nodeWidth(ids.count))
        return Node(id: id, x: originX + s.x, y: rowY(row), width: s.width, height: rowHeights[row], row: row)
      }
    }
    let endTop = rowY(rowCount)
    let endBoxes = ends.enumerated().map { index, end in
      End(end: end, x: originX + relCentred(ends.count, index, wide) + wide / 2, y: endTop + endSize / 2)
    }
    let box = Dictionary(nodes.map { ($0.id, $0) }) { first, _ in first }
    let rightEdge = originX + rowsWidth
    func laneX(_ onRight: Bool, _ index: Int) -> CGFloat {
      onRight ? rightEdge + laneStart + CGFloat(index) * laneGap : originX - laneStart - CGFloat(index) * laneGap
    }

    var edges: [Edge] = []
    var outs: [Out] = []
    var incoming: [String: Int] = [:]
    var blockedSkipCount = 0

    // Forward arrows: outcomes leading to the same targets share one arrow. Multi-row forward
    // arrows drop straight down their own column whenever no intermediate node blocks that corridor;
    // only truly blocked skip-row arrows detour along the left skip lane.
    for step in workflow.steps {
      guard let from = box[step.id] else { continue }
      struct Way {
        let key: String
        var names: [String]
        let targets: [String]
        let end: TaskEnd?
      }
      var ways: [Way] = []
      var stubs: [TaskEnd: [String]] = [:]
      for outcome in step.outcomes where !workflow.isBack(from: step.id, outcome) {
        if let end = outcome.end, (rows[step.id] ?? 0) < rowCount - 1 {
          stubs[end, default: []].append(outcome.name)
          continue
        }
        let targets = outcome.end.map { [endKey($0)] } ?? outcome.to
        let key = targets.joined(separator: "|")
        if let index = ways.firstIndex(where: { $0.key == key }) {
          ways[index].names.append(outcome.name)
        } else {
          ways.append(Way(key: key, names: [outcome.name], targets: targets, end: outcome.end))
        }
      }
      for (index, end) in [TaskEnd.done, .dropped].filter({ stubs[$0] != nil }).enumerated() {
        let y = from.y + from.height / 2 + CGFloat(index) * (endSize + 24)
        let start = CGPoint(x: from.x + from.width, y: y)
        outs.append(
          Out(
            from: step.id, outcomes: stubs[end] ?? [], end: end, start: start,
            center: CGPoint(x: start.x + stub + endSize / 2, y: y)))
      }
      let bottom = from.y + from.height
      let below = gap(from.row)
      for (j, way) in ways.enumerated() {
        let exitX = from.x + from.width * CGFloat(j + 1) / CGFloat(ways.count + 1)
        let bus = bottom + below / 2 + (CGFloat(j) - CGFloat(ways.count - 1) / 2) * 6
        for to in way.targets {
          let endBox = way.end.flatMap { end in endBoxes.first { $0.end == end } }
          let target = box[to]
          guard endBox != nil || target != nil else { continue }
          let tx = endBox?.x ?? (target.map { $0.x + $0.width / 2 } ?? 0)
          let ty = endBox.map { $0.y - endSize / 2 } ?? target?.y ?? 0
          let targetRow = endBox != nil ? rowCount : target?.row ?? 0
          let points: [CGPoint]
          var labelPoint = ways.count > 1 ? CGPoint(x: tx, y: ty - 12) : CGPoint(x: exitX, y: bottom + 12)
          let fwdLabelText = resolvedLabel(step.id, way.names, false)
          let fwdLabelW = estimatedLabelWidth(fwdLabelText, fontSize: pillLabelFont, isPill: true)
          if targetRow > from.row + 1 {
            let before = ty - gap(targetRow - 1) / 2
            let blocked = ((from.row + 1)..<targetRow).contains { r in
              byRow[r].contains { midId in
                guard let mid = box[midId] else { return false }
                return exitX >= mid.x - 6 && exitX <= mid.x + mid.width + 6
              }
            }
            if !blocked {
              // Corridor along exitX is completely unobstructed (e.g. parallel branches joining).
              if abs(exitX - tx) < 0.5 {
                points = [CGPoint(x: exitX, y: bottom), CGPoint(x: tx, y: ty)]
              } else {
                points = [
                  CGPoint(x: exitX, y: bottom),
                  CGPoint(x: exitX, y: before),
                  CGPoint(x: tx, y: before),
                  CGPoint(x: tx, y: ty),
                ]
              }
            } else {
              // Intermediate step sits directly below exitX: detour around the left skip lane with
              // enough room for the pill label to clear both the canvas left edge and all boxes.
              let laneOffset =
                max(laneStart, fwdLabelW / 2 + skipLaneClearance)
                + CGFloat(blockedSkipCount) * max(laneGap, 12)
              let lane = originX - laneOffset
              blockedSkipCount += 1
              points = [
                CGPoint(x: exitX, y: bottom), CGPoint(x: exitX, y: bus), CGPoint(x: lane, y: bus),
                CGPoint(x: lane, y: before), CGPoint(x: tx, y: before), CGPoint(x: tx, y: ty),
              ]
              labelPoint = CGPoint(x: lane, y: (bus + before) / 2)
            }
          } else if abs(exitX - tx) < 0.5 {
            points = [CGPoint(x: exitX, y: bottom), CGPoint(x: tx, y: ty)]
          } else {
            points = [
              CGPoint(x: exitX, y: bottom), CGPoint(x: exitX, y: bus), CGPoint(x: tx, y: bus), CGPoint(x: tx, y: ty),
            ]
          }
          let fwdFrame = CGRect(x: labelPoint.x - fwdLabelW / 2, y: labelPoint.y - 8.5, width: fwdLabelW, height: 17)
          incoming[to, default: 0] += 1
          edges.append(
            Edge(
              id: "\(step.id)/\(way.key)/\(to)", from: step.id, outcomes: way.names, to: to, back: false,
              points: points,
              label: labelPoint,
              labelFrame: fwdFrame,
              rightLane: false, join: false))
        }
      }
    }
    for index in edges.indices { edges[index].join = (incoming[edges[index].to] ?? 0) > 1 }

    // Arrows back: out of the step's side, along its lane, into the target's side, each leaving and
    // entering at a height of its own; the words stand cleanly outside the outermost blocking lane.
    for (onRight, lane) in [(false, left), (true, right)] {
      var exits: [String: Int] = [:]
      var entries: [String: Int] = [:]
      struct PlacedBack {
        let back: Back
        let x: CGFloat
        let points: [CGPoint]
        let highY: CGFloat
        let lowY: CGFloat
        let midY: CGFloat
        let labelW: CGFloat
      }
      var placed: [PlacedBack] = []
      for (index, back) in lane.enumerated() {
        guard let from = box[back.from], let to = box[back.to] else { continue }
        let x = laneX(onRight, index)
        let dir: CGFloat = onRight ? 1 : -1
        func open(_ id: String) -> Bool {
          if onRight {
            return isRightSide(id) || (row(of: id).count == 1 && !branchPlaced.contains(id))
          }
          return isLeftSide(id) || (row(of: id).count == 1 && !branchPlaced.contains(id))
        }
        func sideX(_ node: Node) -> CGFloat { onRight ? node.x + node.width : node.x }
        let exit = CGFloat(exits[back.from, default: 0])
        let entry = CGFloat(entries[back.to, default: 0])
        exits[back.from, default: 0] += 1
        entries[back.to, default: 0] += 1
        let outY = from.y + from.height - backInset - exit * slot
        let inY = to.y + backInset + entry * slot
        let out: [CGPoint] =
          open(back.from)
          ? [CGPoint(x: sideX(from), y: outY), CGPoint(x: x, y: outY)]
          : [
            CGPoint(x: sideX(from) - dir * (24 + exit * 12), y: from.y + from.height),
            CGPoint(x: sideX(from) - dir * (24 + exit * 12), y: from.y + from.height + 12 + exit * 6),
            CGPoint(x: x, y: from.y + from.height + 12 + exit * 6),
          ]
        let into: [CGPoint] =
          open(back.to)
          ? [CGPoint(x: x, y: inY), CGPoint(x: sideX(to), y: inY)]
          : [
            CGPoint(x: x, y: to.y - 12 - entry * 6),
            CGPoint(x: sideX(to) - dir * (24 + entry * 12), y: to.y - 12 - entry * 6),
            CGPoint(x: sideX(to) - dir * (24 + entry * 12), y: to.y),
          ]
        let low = out.last?.y ?? outY
        let high = into.first?.y ?? inY
        placed.append(
          PlacedBack(
            back: back, x: x, points: out + into, highY: min(low, high), lowY: max(low, high),
            midY: (low + high) / 2, labelW: backLabelW(back)))
      }
      for item in placed {
        var anchorX = item.x
        for other in placed where item.midY >= other.highY - 10 && item.midY <= other.lowY + 10 {
          anchorX = onRight ? max(anchorX, other.x) : min(anchorX, other.x)
        }
        let frameX = onRight ? anchorX + labelGap : anchorX - labelGap - item.labelW
        let labelFrame = CGRect(x: frameX, y: item.midY - 8, width: item.labelW, height: 16)
        edges.append(
          Edge(
            id: "\(item.back.from)/\(item.back.outcome)/\(item.back.to)/back", from: item.back.from,
            outcomes: item.back.outcome.isEmpty ? [] : [item.back.outcome], to: item.back.to, back: true,
            points: item.points,
            label: CGPoint(x: anchorX, y: item.midY),
            labelFrame: labelFrame,
            rightLane: onRight, join: false))
      }
    }

    let height = ends.isEmpty ? rowY(rowCount) - gap(rowCount - 1) : endTop + endSize + 20
    let outRoom = outs.isEmpty ? 0 : stub + endSize + 90
    return TaskFlowLayout(
      width: rightEdge + max(rightRoom, outRoom) + pad, height: height + pad, nodes: nodes, ends: endBoxes,
      edges: edges, outs: outs)
  }
}
