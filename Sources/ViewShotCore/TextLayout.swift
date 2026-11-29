import CoreGraphics

/// One recognized line of text with its box in a top-left origin, normalized (0...1) space.
public struct TextBox: Equatable {
    public var text: String
    public var box: CGRect
    public init(text: String, box: CGRect) { self.text = text; self.box = box }
}

/// Turns loose OCR boxes into reading-order text. Boxes whose vertical centres
/// line up form one row; inside a row, a wide horizontal gap becomes a tab so a
/// table pastes into a spreadsheet as cells.
public enum TextLayout {
    public static func rows(_ boxes: [TextBox]) -> [[TextBox]] {
        let sorted = boxes.sorted { $0.box.midY < $1.box.midY }
        var rows: [[TextBox]] = []
        for b in sorted {
            if var last = rows.last, let ref = last.first,
               abs(ref.box.midY - b.box.midY) < min(ref.box.height, b.box.height) * 0.5 {
                last.append(b)
                rows[rows.count - 1] = last
            } else {
                rows.append([b])
            }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX } }
    }

    /// Plain text; cells separated by a tab when `tabs` is true, else by a space.
    public static func plainText(_ boxes: [TextBox], tabs: Bool = true) -> String {
        rows(boxes).map { row in
            var line = ""
            for (i, b) in row.enumerated() {
                if i > 0 {
                    let gap = b.box.minX - row[i - 1].box.maxX
                    line += (tabs && gap > row[i - 1].box.height * 1.5) ? "\t" : " "
                }
                line += b.text
            }
            return line
        }.joined(separator: "\n")
    }

    /// Markdown table when every row has the same number of tab separated cells (and more than one), else nil.
    public static func markdownTable(_ boxes: [TextBox]) -> String? {
        let lines = plainText(boxes).split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
        guard lines.count >= 2, let cols = lines.first?.count, cols >= 2, lines.allSatisfy({ $0.count == cols }) else { return nil }
        func row(_ cells: [String]) -> String { "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |" }
        var out = [row(lines[0]), "|" + Array(repeating: " --- |", count: cols).joined()]
        out += lines.dropFirst().map(row)
        return out.joined(separator: "\n")
    }
}
