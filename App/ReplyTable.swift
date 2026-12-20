import Foundation

struct ReplySection {
    var text: String = ""
    var rows: [[String]] = []

    static func stacked(columns: Int, width: CGFloat, minimum: CGFloat) -> Bool {
        columns > 1 && CGFloat(columns) * minimum > width
    }

    private static func cells(_ line: String) -> [String] {
        guard line.contains("|"), !line.hasPrefix("    "), !line.hasPrefix("\t") else { return [] }
        let raw = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.hasPrefix(">") else { return [] }
        var fields: [String] = []
        var field = ""
        var escaped = false
        for c in raw {
            if c == "|", !escaped {
                fields.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else {
                field.append(c)
            }
            escaped = !escaped && c == "\\"
        }
        guard !fields.isEmpty else { return [] }
        if raw.hasPrefix("|") {
            fields.removeFirst()
            if !field.isEmpty { fields.append(field.trimmingCharacters(in: .whitespaces)) }
        } else {
            fields.append(field.trimmingCharacters(in: .whitespaces))
        }
        return fields
    }

    static func split(_ source: String) -> [ReplySection] {
        guard source.contains("|"), source.contains("-") else { return [ReplySection(text: source)] }
        let lines = source.components(separatedBy: "\n")
        var result: [ReplySection] = []
        var plain: [String] = []
        func flush() {
            let text = plain.joined(separator: "\n")
            if text.contains(where: { !$0.isWhitespace }) { result.append(ReplySection(text: text)) }
            plain.removeAll()
        }
        var i = 0
        var fence = 0
        while i < lines.count {
            let line = lines[i]
            i += 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let count = trimmed.prefix { $0 == "~" }.count
            if fence > 0 || count >= 3 {
                if fence == 0 { fence = count }
                else if count >= fence && trimmed.dropFirst(count).allSatisfy(\.isWhitespace) { fence = 0 }
                plain.append(line)
                continue
            }
            let header = cells(line)
            guard !header.isEmpty, i < lines.count else { plain.append(line); continue }
            let separator = cells(lines[i])
            guard header.count == separator.count,
                  separator.allSatisfy({ $0.range(of: #"^:?-+:?$"#, options: .regularExpression) != nil })
            else { plain.append(line); continue }
            flush()
            i += 1
            var rows = [header]
            while i < lines.count {
                let values = cells(lines[i])
                if values.isEmpty { break }
                rows.append(values)
                i += 1
            }
            result.append(ReplySection(rows: rows))
        }
        flush()
        return result
    }
}

#if canImport(SwiftUI)
import SwiftUI

struct ReplyTable: View {
    let rows: [[String]]
    let width: CGFloat
    var onSelect: ((String) -> Void)? = nil
    @ScaledMetric(relativeTo: .subheadline) private var minimum: CGFloat = 94

    private func cell(_ value: String, heading: Bool) -> some View {
        let inline = try? AttributedString(markdown: value, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return Text(inline ?? AttributedString(value))
            .font(.subheadline.weight(heading ? .semibold : .regular))
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(7)
            .contentShape(Rectangle())
            .textSelection(.enabled)
            .simultaneousGesture(TapGesture(count: 2).onEnded { _ in onSelect?(value) },
                                 including: onSelect == nil ? .none : .all)
    }

    var body: some View {
        let columns = rows.map(\.count).max() ?? 0
        let header = rows.first ?? []
        let stacked = rows.count > 1 && ReplySection.stacked(columns: columns, width: width, minimum: minimum)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                if stacked {
                    if index > 0 {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(0..<columns, id: \.self) { col in
                                if col < header.count && !header[col].isEmpty {
                                    cell(header[col], heading: true).foregroundStyle(.secondary)
                                }
                                cell(col < row.count ? row[col] : "—", heading: col == 0)
                            }
                        }
                        .background(index.isMultiple(of: 2) ? Palette.raised : Color.clear)
                        Divider()
                    }
                } else if ReplySection.stacked(columns: columns, width: width, minimum: minimum) {
                    ForEach(row.indices, id: \.self) { col in cell(row[col], heading: true) }
                } else {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(0..<columns, id: \.self) { col in
                            cell(col < row.count ? row[col] : "", heading: index == 0)
                                .frame(width: width / CGFloat(columns), alignment: .leading)
                                .clipped()
                        }
                    }
                    .background(index == 0 ? Palette.raised : Color.clear)
                    .overlay {
                        GeometryReader { proxy in
                            Path { path in
                                for col in 1..<max(1, columns) {
                                    let x = width * CGFloat(col) / CGFloat(columns)
                                    path.move(to: CGPoint(x: x, y: 0))
                                    path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                                }
                            }.stroke(Palette.border, lineWidth: 0.5)
                        }.allowsHitTesting(false)
                    }
                    Divider()
                }
            }
        }
        .frame(width: width, alignment: .leading)
        .overlay { Rectangle().strokeBorder(Palette.border, lineWidth: 0.5).allowsHitTesting(false) }
    }
}
#endif
