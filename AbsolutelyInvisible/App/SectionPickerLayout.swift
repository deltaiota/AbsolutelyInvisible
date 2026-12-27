import CoreGraphics

struct SectionPickerLayout {
    static let cell: CGFloat = 48
    static let height: CGFloat = 36
    static let inset: CGFloat = 4
    static let rowHeight = height + 2 * inset
    static let pitch = rowHeight + 4

    let frame: CGRect
    let columns: Int
    let rows: Int
    let extra: [CGFloat]
    private let center: CGFloat

    init(anchor: CGRect, screen: CGRect, labelWidths: [CGFloat]) {
        let available = screen.width - 12
        self.extra = labelWidths.map { min(88, max(32, $0.rounded(.up) + 8)) }
        let reserve = extra.max() ?? 0
        self.columns = max(1, Int((available - reserve - 2 * Self.inset) / Self.cell))
        self.rows = (extra.count + columns - 1) / columns
        let width = CGFloat(min(columns, extra.count)) * Self.cell + 2 * Self.inset + reserve
        let height = CGFloat(rows) * Self.pitch - 4
        let left = min(max(anchor.midX - width / 2, screen.minX + 6), screen.maxX - width - 6)
        let top = min(anchor.minY, screen.maxY) - 5
        self.frame = CGRect(x: left.rounded(), y: top - height, width: width, height: height)
        self.center = anchor.midX - frame.minX
    }

    func indices(in row: Int) -> Range<Int> {
        (row * columns) ..< min((row + 1) * columns, extra.count)
    }

    struct Hit: Equatable {
        let index: Int
        let stripX: CGFloat
    }

    func restingX(in row: Int) -> CGFloat {
        let width = CGFloat(indices(in: row).count) * Self.cell + 2 * Self.inset
        return min(max(0, center - width / 2), frame.width - width)
    }

    func target(at point: CGPoint, active: Hit?) -> Hit? {
        guard frame.contains(point) else { return nil }
        let panelY = frame.maxY - point.y
        let row = Int(panelY / Self.pitch)
        let localY = panelY - CGFloat(row) * Self.pitch
        let range = indices(in: row)
        let current = active.flatMap { range.contains($0.index) ? $0 : nil }
        // Keep an existing selection through the glass padding, never across the gap.
        let margin = current == nil ? Self.inset : 0
        guard (margin ..< Self.rowHeight - margin).contains(localY) else { return nil }
        let localX = point.x - frame.minX - Self.inset
        var left = current?.stripX ?? restingX(in: row)
        for index in range {
            let width = Self.cell + (current?.index == index ? extra[index] : 0)
            if localX >= left, localX < left + width {
                if current?.index == index { return current }
                return expandedHit(index, row: row, previousLeft: left)
            }
            left += width
        }
        return nil
    }

    private func expandedHit(_ index: Int, row: Int, previousLeft: CGFloat) -> Hit {
        let range = indices(in: row)
        let width = CGFloat(range.count) * Self.cell + 2 * Self.inset + extra[index]
        let preferred = min(max(0, center - width / 2), frame.width - width)
        // Cover the old cell even when crossing from a long name to a short one at a screen edge.
        let rightLimit = previousLeft - CGFloat(index - range.lowerBound) * Self.cell
        let origin = min(max(preferred, rightLimit - extra[index]), rightLimit)
        return Hit(index: index, stripX: origin)
    }
}
