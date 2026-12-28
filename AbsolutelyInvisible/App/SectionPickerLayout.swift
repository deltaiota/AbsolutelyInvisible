import CoreGraphics

struct SectionPickerLayout {
    static let cell: CGFloat = 48
    static let height: CGFloat = 36
    static let inset: CGFloat = 4
    static let rowHeight = height + 2 * inset
    static let pitch = rowHeight + 4

    static let pagerHeight: CGFloat = 32
    static let pagerWidth: CGFloat = 136
    static let arrowWidth: CGFloat = 40

    let visibleRows: Int
    let pageCount: Int
    let frame: CGRect
    let columns: Int
    let rows: Int
    let extra: [CGFloat]
    private let center: CGFloat

    init(anchor: CGRect, screen: CGRect, labelWidths: [CGFloat]) {
        let available = max(0, screen.width - 12)
        let top = min(anchor.minY, screen.maxY) - 5
        let space = max(0, top - screen.minY - 6)
        let limit = min(88, max(0, available - Self.cell - 2 * Self.inset))
        self.extra = labelWidths.map { min(limit, max(32, $0.rounded(.up) + 8)) }
        let reserve = extra.max() ?? 0
        let capacity = min(8, max(1, Int((available - reserve - 2 * Self.inset) / Self.cell)))
        let count = extra.count
        self.rows = (count + capacity - 1) / capacity
        self.columns = max(1, (count + rows - 1) / max(1, rows))
        let fits = min(5, Int((space + 4) / Self.pitch))
        let paged = rows > fits
        let footer = paged ? Self.pagerHeight + 4 : 0
        self.visibleRows = min(rows, fits, max(0, Int((space + 4 - footer) / Self.pitch)))
        self.pageCount = visibleRows == 0 ? 0 : (rows + visibleRows - 1) / visibleRows
        let width = max(paged ? Self.pagerWidth : 0, CGFloat(columns) * Self.cell + 2 * Self.inset + reserve)
        guard visibleRows > 0, width <= available else {
            self.frame = .zero
            self.center = 0
            return
        }
        let height = CGFloat(visibleRows) * Self.pitch - 4 + footer
        let left = min(max(anchor.midX - width / 2, screen.minX + 6), screen.maxX - width - 6)
        self.frame = CGRect(x: left.rounded(), y: top - height, width: width, height: height)
        self.center = anchor.midX - frame.minX
    }

    struct Paging {
        private(set) var page = 0
        private var direction = 0
        private var deadline = Duration.zero

        mutating func advance(_ step: Int, at time: Duration) -> Bool {
            if direction != step {
                direction = step
                deadline = time + .milliseconds(350)
            }
            guard step != 0, time >= deadline else { return false }
            page += step
            deadline = time + .milliseconds(500)
            return true
        }
    }

    func indices(in row: Int) -> Range<Int> {
        let shortRows = rows * columns - extra.count
        let start = row * columns - max(0, row - (rows - shortRows))
        return start ..< start + columns - (row >= rows - shortRows ? 1 : 0)
    }

    struct Hit: Equatable {
        let index: Int
        let stripX: CGFloat
    }

    func restingX(in row: Int) -> CGFloat {
        let width = CGFloat(indices(in: row).count) * Self.cell + 2 * Self.inset
        return min(max(0, center - width / 2), frame.width - width)
    }

    func visibleRange(page: Int) -> Range<Int> {
        let first = page * visibleRows
        return first ..< min(first + visibleRows, rows)
    }

    func pageStep(at point: CGPoint, page: Int) -> Int {
        guard pageCount > 1, frame.contains(point), point.y < frame.minY + Self.pagerHeight else { return 0 }
        let x = point.x - frame.midX
        guard (Self.pagerWidth / 2 - Self.arrowWidth ..< Self.pagerWidth / 2).contains(abs(x)) else { return 0 }
        let step = x < 0 ? -1 : 1
        return (0 ..< pageCount).contains(page + step) ? step : 0
    }

    func target(at point: CGPoint, active: Hit?, page: Int = 0) -> Hit? {
        guard frame.contains(point) else { return nil }
        let panelY = frame.maxY - point.y
        let slot = Int(panelY / Self.pitch)
        let row = page * visibleRows + slot
        guard slot < visibleRows, row < rows else { return nil }
        let localY = panelY - CGFloat(slot) * Self.pitch
        let range = indices(in: row)
        let current = active.flatMap { range.contains($0.index) ? $0 : nil }
        // Keep an existing selection through the glass padding, never across the gap.
        let margin = current == nil ? Self.inset : 0
        guard (margin ..< Self.rowHeight - margin).contains(localY) else { return nil }
        let localX = point.x - frame.minX - Self.inset
        var left = current?.stripX ?? restingX(in: row)
        let radius = Self.rowHeight / 2
        let dy = localY - radius
        let cut = max(0, radius - sqrt(max(0, radius * radius - dy * dy)) - Self.inset)
        let span = CGFloat(range.count) * Self.cell + (current.map { extra[$0.index] } ?? 0)
        guard localX >= left + cut, localX < left + span - cut else { return nil }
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
