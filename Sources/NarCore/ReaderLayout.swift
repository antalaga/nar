import CoreGraphics

/// Puts the lines of a page in reading order and groups them into paragraphs.
/// Columns and side panels are read one after another, each from top to bottom.
/// A label and its value on one row, as in a form or a list of messages, stay together.
struct ReaderLayout {
    /// A line with its box in units of the image height, so that gaps across and down compare.
    struct Item {
        let line: TextLine
        let box: CGRect
        /// The text size. Vision sometimes gives a line a box that is much too tall,
        /// so a line with enough letters also counts their width.
        let size: CGFloat
    }
    /// Lines on one row of the page, left to right. A row of a form or table is `grid`.
    struct Row {
        var items: [Item]
        var grid = false
    }

    let items: [Item]
    /// The typical line height.
    let unit: CGFloat
    /// The height of most of the text: longer lines count more than short labels.
    let body: CGFloat

    init(lines: [TextLine], aspect: CGFloat) {
        items = lines.map { line in
            let box = CGRect(x: line.box.minX * aspect, y: line.box.minY,
                             width: line.box.width * aspect, height: line.box.height)
            let count = line.text.count
            return Item(line: line, box: box,
                        size: count >= 8 ? min(box.height, box.width / CGFloat(count) * 2.2) : box.height)
        }
        let heights = items.map(\.size).sorted()
        unit = max(heights.isEmpty ? 0.01 : heights[heights.count / 2], 0.001)
        body = Self.bodyHeight(items) ?? unit
    }

    var blocks: [TextBlock] {
        guard !items.isEmpty else { return [] }
        return paragraphs(arrange(items)).map { group in
            var block = TextBlock(lines: group.items.map(\.line))
            block.isRow = group.grid
            let ratio = group.items.map(\.size).reduce(0, +) / CGFloat(group.items.count) / body
            block.size = ratio >= 1.8 ? .title : ratio >= 1.3 ? .heading : .body
            return block
        }
    }

    private static func bodyHeight(_ items: [Item]) -> CGFloat? {
        let weighted = items.sorted { $0.size < $1.size }
        let total = weighted.reduce(0) { $0 + max(1, $1.line.text.count) }
        var count = 0
        for item in weighted {
            count += max(1, item.line.text.count)
            if count * 2 >= total { return max(item.size, 0.001) }
        }
        return nil
    }

    // MARK: Reading order

    /// A free strip from top to bottom between lines.
    struct Gutter {
        let lower: CGFloat
        let upper: CGFloat
        var width: CGFloat { upper - lower }
    }

    func arrange(_ set: [Item]) -> [Row] {
        guard set.count > 1 else { return set.isEmpty ? [] : [Row(items: set)] }
        var result: [Row] = []
        var group: [Item] = []
        func close() {
            guard !group.isEmpty else { return }
            // Each side of a free strip holds fewer lines than the whole, so this ends.
            if let cut = columnGutter(in: group) {
                let middle = (cut.lower + cut.upper) / 2
                result += arrange(group.filter { $0.box.midX < middle })
                result += arrange(group.filter { $0.box.midX >= middle })
            } else {
                result += rows(group)
            }
            group = []
        }
        for strip in strips(set) {
            if group.isEmpty { group = strip; continue }
            // Strips join while they share a free strip, so a column is read to its end before the next one.
            let joined = group + strip
            if !gutters(joined).isEmpty, !gutters(group).isEmpty || !gutters(strip).isEmpty {
                group = joined
            } else {
                close()
                group = strip
            }
        }
        close()
        return result
    }

    /// Lines that overlap from top to bottom, top first.
    func strips(_ set: [Item]) -> [[Item]] {
        var strips: [(top: CGFloat, bottom: CGFloat, items: [Item])] = []
        for item in set.sorted(by: { $0.box.minY < $1.box.minY }) {
            // Boxes of tight lines touch, so only the middle of each box counts.
            let top = item.box.minY + item.box.height * 0.2, bottom = item.box.maxY - item.box.height * 0.2
            if let last = strips.last, top < last.bottom {
                strips[strips.count - 1].bottom = max(last.bottom, bottom)
                strips[strips.count - 1].items.append(item)
            } else {
                strips.append((top, bottom, [item]))
            }
        }
        return strips.map(\.items)
    }

    /// Free strips from top to bottom that are wide enough to divide columns.
    func gutters(_ set: [Item]) -> [Gutter] {
        var result: [Gutter] = []
        var reach: CGFloat?
        for item in set.sorted(by: { $0.box.minX < $1.box.minX }) {
            if let edge = reach, item.box.minX - edge >= unit * 1.2 {
                result.append(Gutter(lower: edge, upper: item.box.minX))
            }
            reach = max(reach ?? item.box.maxX, item.box.maxX)
        }
        return result
    }

    /// The widest free strip that divides columns, not the cells of a form.
    func columnGutter(in set: [Item]) -> Gutter? {
        gutters(set).filter { !isTable(set, at: $0) }.max { $0.width < $1.width }
    }

    /// Cells of a form or table: almost every line on the shorter side has a partner on its row,
    /// and the space between them is wide compared with the lines.
    func isTable(_ set: [Item], at gutter: Gutter) -> Bool {
        let middle = (gutter.lower + gutter.upper) / 2
        let left = set.filter { $0.box.midX < middle }, right = set.filter { $0.box.midX >= middle }
        let (fewer, other) = left.count <= right.count ? (left, right) : (right, left)
        // One short value beside its label, such as the time of a message.
        if right.count == 1, Self.isValue(right[0].line.text) {
            return left.contains { sameRow($0, right[0]) }
        }
        guard fewer.count >= 2 else { return false }
        let paired = fewer.filter { item in other.contains { sameRow($0, item) } }.count
        let widths = fewer.map(\.box.width).sorted()
        return Double(paired) >= Double(fewer.count) * 0.75 && gutter.width >= widths[widths.count / 2] * 0.5
    }

    func sameRow(_ a: Item, _ b: Item) -> Bool {
        abs(a.box.midY - b.box.midY) < min(a.box.height, b.box.height) * 0.6
    }

    /// Rows top to bottom. A row with lines on both sides of a table's free strip is a table row.
    func rows(_ set: [Item]) -> [Row] {
        let tables = gutters(set).filter { isTable(set, at: $0) }
        var rows: [[Item]] = []
        for item in set.sorted(by: { $0.box.midY < $1.box.midY }) {
            if let first = rows.last?.first, sameRow(first, item) { rows[rows.count - 1].append(item) }
            else { rows.append([item]) }
        }
        return rows.map { row in
            let sorted = row.sorted { $0.box.minX < $1.box.minX }
            let table = tables.contains { gutter in
                sorted.contains { $0.box.maxX <= gutter.lower + 0.0001 } && sorted.contains { $0.box.minX >= gutter.upper - 0.0001 }
            }
            return Row(items: sorted, grid: table || hasValueOnTheRight(sorted))
        }
    }

    /// A short value far to the right of its label: a time, a price, a setting.
    func hasValueOnTheRight(_ row: [Item]) -> Bool {
        let parts = pieces(row)
        guard parts.count >= 2, let value = parts.last,
              Self.isValue(value.map(\.line.text).joined(separator: " ")) else { return false }
        return zip(parts, parts.dropFirst()).allSatisfy { left, right in
            right[0].box.minX - (left.last?.box.maxX ?? 0) >= min(left[0].size, right[0].size) * 2
        }
    }

    // MARK: Paragraphs

    private struct Paragraph {
        var items: [Item]
        var grid: Bool
        /// The last line or the pieces of it.
        var last: CGRect
        var size: CGFloat
        var gap: CGFloat?
        var width: CGFloat
        var lines = 1
    }

    /// Joins each line to the paragraph directly above it, in the order that `arrange` gives.
    func paragraphs(_ rows: [Row]) -> [Row] {
        var result: [Paragraph] = []
        for row in rows {
            if row.grid {
                let box = union(row.items)
                result.append(Paragraph(items: row.items, grid: true, last: box, size: size(row.items), width: box.width))
                continue
            }
            for piece in pieces(row.items) {
                let box = union(piece)
                let size = size(piece)
                if let index = result.lastIndex(where: { continues($0, with: box, size: size, text: piece[0].line.text) }) {
                    let gap = box.minY - result[index].last.maxY
                    result[index].items += piece
                    result[index].gap = result[index].gap ?? gap
                    result[index].last = box
                    result[index].size = size
                    result[index].width = max(result[index].width, box.width)
                    result[index].lines += 1
                } else {
                    result.append(Paragraph(items: piece, grid: false, last: box, size: size, width: box.width))
                }
            }
        }
        return result.map { Row(items: $0.items, grid: $0.grid) }
    }

    /// Parts of one line that Vision read apart stay together; far apart parts are separate.
    private func pieces(_ row: [Item]) -> [[Item]] {
        var result: [[Item]] = []
        for item in row {
            if let last = result.last?.last, item.box.minX - last.box.maxX < min(last.size, item.size) * 1.5,
               max(last.size, item.size) <= min(last.size, item.size) * 1.4 {
                result[result.count - 1].append(item)
            } else {
                result.append([item])
            }
        }
        return result
    }

    private func continues(_ paragraph: Paragraph, with box: CGRect, size: CGFloat, text: String) -> Bool {
        guard !paragraph.grid else { return false }
        let above = paragraph.last
        let small = min(paragraph.size, size), large = max(paragraph.size, size)
        // A change of text size starts a new part: a heading and its text.
        guard large <= small * 1.4, box.midY - above.midY > min(above.height, box.height) * 0.5 else { return false }
        let gap = box.minY - above.maxY
        // Lines of a paragraph keep an even spacing; a wider space starts the next one.
        let limit = paragraph.gap.map { min(small * 0.9, max($0, 0) + max(small * 0.35, abs($0) * 0.6)) } ?? small * 0.9
        guard gap > -small * 0.5, gap <= limit else { return false }
        let shared = min(above.maxX, box.maxX) - max(above.minX, box.minX)
        let leftAligned = abs(above.minX - box.minX) < small
        guard shared > min(above.width, box.width) * 0.5 || leftAligned || abs(above.midX - box.midX) < small
        else { return false }
        // Items of a menu or list are short and keep some space between them; a headline in two lines does not.
        let words = { (value: String) in value.split(separator: " ").count }
        if gap > small * 0.5, small <= body * 1.3, words(text) <= 2,
           let previous = paragraph.items.last?.line.text, words(previous) <= 2 { return false }
        // A list item starts a new part.
        if Self.startsListItem(text) { return false }
        // A short line in left-aligned text ends its paragraph. A first line much shorter
        // than the next is a heading or a subject line.
        if leftAligned, above.width < max(paragraph.width, box.width) * 0.55,
           paragraph.lines >= 2 || above.width < box.width * 0.45
            || [":", ".", "!", "?"].contains(where: { paragraph.items.last?.line.text.hasSuffix($0) == true }) {
            return false
        }
        return true
    }

    /// A time, a number or a short word, not a sentence.
    static func isValue(_ text: String) -> Bool {
        guard text.count <= 16, let last = text.last, !".!?".contains(last) else { return false }
        return text.contains(where: \.isNumber) || text.count <= 12
    }

    static func startsListItem(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        if "•·▪◦‣●■□✓✔-–—*".contains(first) { return true }
        let head = text.prefix(4)
        guard let mark = head.firstIndex(where: { $0 == "." || $0 == ")" }), mark > head.startIndex else { return false }
        let label = head[..<mark]
        let next = text.index(after: mark)
        let spaced = next == text.endIndex || text[next] == " "
        guard spaced, let letter = label.first else { return false }
        return label.allSatisfy(\.isNumber) || label.count == 1 && (letter.isLowercase || text[mark] == ")")
    }

    private func size(_ items: [Item]) -> CGFloat {
        items.map(\.size).reduce(0, +) / CGFloat(items.count)
    }

    private func union(_ items: [Item]) -> CGRect {
        items.dropFirst().reduce(items[0].box) { $0.union($1.box) }
    }
}
