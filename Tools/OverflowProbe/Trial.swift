import CoreGraphics
import Foundation

struct Trial {
    let name: String
    let boundary: Int
    let widths: [CGFloat]
    let expectedHidden: Set<String>
    var extraWidth: CGFloat = 0
    var burst = false

    static func plan(groups: [[String]], screenWidth: CGFloat, cycles: Int) -> [Trial] {
        let last = groups.count - 1
        let all = Set(groups.joined())
        let open = Trial(name: "open", boundary: last, widths: [], expectedHidden: [])
        let half = floor(screenWidth / 2)
        let unit = half - 20
        let pair = [unit, unit]
        var trials = [open]
        for width in [floor(screenWidth / 3), unit, half + 20] {
            trials.append(Trial(name: "single", boundary: last, widths: [width], expectedHidden: all))
            trials.append(open)
        }
        // Ask for each group alone. Losing its left-hand neighbours is a failure, not a successful collapse.
        for (index, group) in groups.enumerated() where groups.count > 1 {
            trials.append(Trial(name: "only-\(index + 1)", boundary: index, widths: pair, expectedHidden: Set(group)))
            trials.append(open)
        }
        for cycle in 1 ... cycles {
            trials.append(Trial(name: "pair-\(cycle)", boundary: last, widths: pair, expectedHidden: all))
            trials.append(open)
        }
        trials.append(Trial(name: "wider-guard", boundary: last, widths: pair, expectedHidden: all, extraWidth: 96))
        trials.append(open)
        trials.append(Trial(name: "rapid", boundary: last, widths: pair, expectedHidden: all, burst: true))
        trials.append(open)
        return trials
    }
}

struct Observation: Equatable {
    enum Placement: String { case drawn, occluded, unknown }

    struct Slot: Equatable {
        let name: String
        let placement: Placement
        let frame: CGRect
    }

    /// AppKit window state is only a proxy for MenuBarAgent's layout. Never treat a missing window as success.
    let slots: [Slot]

    func verdict(for trial: Trial, baseline: Observation) -> String {
        let originalOrder = baseline.slots.map(\.name)
        guard baseline.drawnOrder == originalOrder, !slots.contains(where: { $0.placement == .unknown }) else {
            return "inconclusive"
        }
        let wanted = originalOrder.filter { !trial.expectedHidden.contains($0) }
        guard drawnOrder == wanted else { return "mismatch" }
        if trial.extraWidth == 0, slots.last?.frame != baseline.slots.last?.frame { return "guard-drift" }
        if trial.widths.isEmpty, slots != baseline.slots { return "drift" }
        return "proxy-match"
    }

    private var drawnOrder: [String] {
        let drawn = slots.filter { $0.placement == .drawn }.sorted { $0.frame.minX < $1.frame.minX }
        guard !zip(drawn, drawn.dropFirst()).contains(where: { $0.frame.intersects($1.frame) }) else { return [] }
        return drawn.map(\.name)
    }

    var description: String {
        slots.map { slot in
            let frame = slot.frame
            let coords = [frame.minX, frame.minY, frame.width, frame.height].map { String(Int($0)) }
            return "\(slot.name):\(slot.placement.rawValue)@\(coords.joined(separator: ","))"
        }.joined(separator: " ")
    }
}
