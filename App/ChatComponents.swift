import Foundation
import MarkdownExtendedView
import SwiftUI
import UIKit

enum Palette {
    static let blue = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.45, green: 0.55, blue: 1, alpha: 1)
        : UIColor(red: 0.29, green: 0.40, blue: 0.96, alpha: 1)
    })
    static let page = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.07, alpha: 1) : UIColor(white: 0.997, alpha: 1)
    })
    static let raised = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.12, alpha: 1) : UIColor(white: 0.987, alpha: 1)
    })
    static let ink = Color(uiColor: .label)
    static let muted = Color(uiColor: .secondaryLabel)
    static let placeholder = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(white: 0.64, alpha: 1) : UIColor(white: 0.62, alpha: 1)
    })
    static let border = Color(uiColor: .separator)
}

struct Glass: View {
    let radius: CGFloat
    var composer = false

    var body: some View {
        RoundedRectangle(cornerRadius: radius)
            .fill(Palette.raised)
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(
                        LinearGradient(colors: [Palette.border.opacity(0.50), Palette.border, Palette.border.opacity(0.65)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.55
                    )
            }
            .shadow(color: .black.opacity(composer ? 0.105 : 0.026),
                    radius: composer ? 13 : 7, y: composer ? 7 : 4)
    }
}

struct HeaderGlass<Outline: Shape>: ViewModifier {
    let shape: Outline

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: shape)
        } else {
            content.background(Glass(radius: 22))
        }
    }
}

struct TogglePill: View {
    let label: String
    let symbol: String
    @Binding var isOn: Bool

    var body: some View {
        Button {
            isOn.toggle()
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium))
                Text(label).font(.system(size: 13, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .foregroundStyle(isOn ? Palette.blue : Palette.muted)
            .background(isOn ? Palette.blue.opacity(0.085) : Palette.raised, in: Capsule())
            .overlay { Capsule().strokeBorder(isOn ? Palette.blue.opacity(0.17) : Palette.border.opacity(0.55), lineWidth: 1) }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

struct MenuMark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: 2))
        path.addLine(to: CGPoint(x: rect.width - 1, y: 2))
        path.move(to: CGPoint(x: 1, y: rect.height - 2))
        path.addLine(to: CGPoint(x: rect.width * 0.53, y: rect.height - 2))
        return path
    }
}

struct NewChatMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.width * x, y: rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.11, 0.73))
        path.addCurve(to: point(0.50, 0.08), control1: point(-0.03, 0.44), control2: point(0.14, 0.08))
        path.addCurve(to: point(0.91, 0.72), control1: point(0.86, 0.08), control2: point(1.05, 0.41))
        path.addQuadCurve(to: point(0.29, 0.87), control: point(0.72, 1.05))
        path.addLine(to: point(0.12, 0.92))
        path.move(to: point(0.50, 0.31))
        path.addLine(to: point(0.50, 0.67))
        path.move(to: point(0.32, 0.49))
        path.addLine(to: point(0.68, 0.49))
        return path
    }
}

struct MessageView: View {
    private static func costLabel(low: Double, high: Double) -> String {
        let a = String(format: "¥%.6f", low)
        let b = String(format: "¥%.6f", high)
        return a == b ? a : "\(a) – \(b)"
    }

    let message: Message
    let contentWidth: CGFloat
    var pending = false
    var searching = false
    var teamStatus: String?
    var isReading = false
    var onRead: (() -> Void)?
    var onRetry: (() -> Void)?
    var onEdit: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var reasoningOpen = true

    var body: some View {
        if message.isUser {
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(message.attachments) { item in
                    Label(item.name, systemImage: item.isPhoto ? "photo" : "doc")
                        .font(.system(size: 13)).lineLimit(1)
                        .padding(10).background(Palette.raised, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                }
                if !message.text.isEmpty {
                    Text(verbatim: message.text).font(.system(size: 16))
                        .padding(.horizontal, 15).padding(.vertical, 11)
                        .background(Palette.blue.opacity(0.09), in: RoundedRectangle(cornerRadius: 17))
                        .contextMenu {
                            Button("复制", systemImage: "document.on.document") {
                                UIPasteboard.general.string = message.text
                            }
                            if let onEdit {
                                Button("编辑", systemImage: "pencil", action: onEdit)
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 37)
        } else {
            let reasoning = message.reasoning.trimmingCharacters(in: .whitespacesAndNewlines)
            VStack(alignment: .leading, spacing: 12) {
                if !reasoning.isEmpty {
                    DisclosureGroup(isExpanded: $reasoningOpen) {
                        Text(verbatim: reasoning)
                            .font(.system(size: 14)).foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                            .padding(.vertical, 9)
                            .padding(.leading, 10)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Palette.border.opacity(0.65)).frame(width: 2)
                                    .padding(.vertical, 7)
                            }
                    } label: {
                        Label(pending && !message.hasText ? "深度思考中" : "深度思考", systemImage: "atom")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                    }
                }
                if pending && (searching || (!message.hasText && reasoning.isEmpty)) {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small)
                        Text(searching ? "正在搜索…" : (teamStatus ?? "正在生成…"))
                    }
                    .font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if message.hasText {
                    MarkdownReply(text: message.text, contentWidth: contentWidth)
                        .equatable()
                }
                if !message.sources.isEmpty {
                    DisclosureGroup("来源 · \(message.sources.count)") {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(message.sources, id: \.self) { source in
                                Link(destination: source.url) {
                                    Label(source.title, systemImage: "link").lineLimit(2)
                                }
                            }
                        }
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .font(.system(size: 13))
                }
                if !pending, message.superseded == true { Text("历史回答").font(.caption).foregroundStyle(.secondary) }
                if let issue = message.issue {
                    Text(issue).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if !pending, let notice = message.teamNotice {
                    Text(notice).font(.system(size: 13)).foregroundStyle(Palette.muted)
                }
                if let usage = message.turnUsage, !usage.isEmpty {
                    let rows = Array(usage.values)
                    let input = rows.reduce(0) { $0 + $1.input }
                    let output = rows.reduce(0) { $0 + $1.output }
                    let reported = rows.reduce(0) { $0 + $1.reportedCalls }
                    let missing = rows.reduce(0) { $0 + $1.unreported }
                    let priced = rows.reduce(0) { $0 + ($1.pricedCalls ?? 0) }
                    let low = rows.reduce(0.0) { $0 + ($1.estimatedMinCNY ?? 0) }
                    let high = rows.reduce(0.0) { $0 + ($1.estimatedMaxCNY ?? 0) }
                    let amount = Self.costLabel(low: low, high: high)
                    DisclosureGroup("Token 与 API 费用 · \(reported > 0 ? (input + output).formatted() : "未知")") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("输入 \(input.formatted()) · 输出 \(output.formatted()) Token")
                            if priced > 0 {
                                Text("已统计模型费用：\(amount)").fontWeight(.semibold)
                            } else { Text("费用未知（未返回用量或旧记录）") }
                            if missing > 0 { Text("\(missing) 个请求未返回用量，实际费用可能更高。") }
                            if priced < reported { Text("部分历史记录缺少计费明细。") }
                            ForEach(UsageStage.allCases, id: \.self) { stage in
                                if let row = usage[stage] {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(stage.rawValue).fontWeight(.semibold)
                                        Text("输入 \(row.input.formatted()) · 输出 \(row.output.formatted())")
                                        if let hit = row.cacheHit, let miss = row.cacheMiss {
                                            Text("缓存命中 \(hit.formatted()) · 未命中 \(miss.formatted())")
                                        }
                                        if let reasoning = row.reasoning { Text("推理 \(reasoning.formatted())（已计入输出）") }
                                        if let min = row.estimatedMinCNY, let max = row.estimatedMaxCNY {
                                            Text(Self.costLabel(low: min, high: max))
                                        }
                                        Text("请求 \(row.calls) 次 · 重试 \(row.retries) 次")
                                    }
                                }
                            }
                            Text("人民币估算；按本轮覆盖时段和当时设置的费率，节假日和缺失缓存数据用区间表示。不含独立附件解析、语音等费用，以 API 账单为准。")
                                .foregroundStyle(Palette.muted)
                            Link("官方价格表", destination: URL(string: "https://api-docs.deepseek.com/zh-cn/quick_start/pricing/")!)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                    }
                    .font(.footnote)
                }
                if !pending && (message.hasText || onRetry != nil) {
                    HStack(spacing: 17) {
                        if message.hasText {
                            CopyButton(text: message.text)
                            if let onRead {
                                Button(action: onRead) {
                                    Image(systemName: isReading ? "speaker.wave.3" : "speaker.wave.2")
                                        .symbolEffect(.variableColor.iterative, options: .repeating,
                                                      isActive: isReading && !reduceMotion)
                                        .foregroundStyle(isReading ? Palette.blue : Palette.muted)
                                        .frame(width: 23)
                                }
                                .accessibilityLabel(isReading ? "停止朗读" : "朗读回复")
                            }
                            ShareLink(item: message.text) { Image(systemName: "square.and.arrow.up") }
                                .accessibilityLabel("分享回复")
                        }
                        if let onRetry {
                            Button(action: onRetry) { Image(systemName: "arrow.clockwise") }
                                .accessibilityLabel("重新生成")
                        }
                    }
                    .font(.system(size: 15))
                    .buttonStyle(.plain)
                    .foregroundStyle(Palette.muted)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct CopyButton: View {
    let text: String
    var showsLabel = false
    @State private var copyToken: UUID?

    var body: some View {
        let copied = copyToken != nil
        let symbol = copied ? "checkmark" : "document.on.document"
        Button {
            UIPasteboard.general.string = text
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            copyToken = UUID()
        } label: {
            if showsLabel {
                Label(copied ? "已复制" : "复制", systemImage: symbol)
            } else {
                Image(systemName: symbol).frame(width: 19)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(showsLabel ? "复制代码" : "复制回复")
        .accessibilityValue(copied ? "已复制" : "")
        .task(id: copyToken) {
            guard let token = copyToken else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled, copyToken == token { copyToken = nil }
        }
    }
}

private struct MarkdownReply: View, Equatable {
    let text: String
    let contentWidth: CGFloat

    private struct Block {
        var language: String?
        var text: String
    }

    private struct Fence {
        let character: Character
        let count: Int
        let info: String
    }

    private static func parseFence(_ line: String) -> Fence? {
        let leadingSpaces = line.prefix { $0 == " " }.count
        guard leadingSpaces <= 3 else { return nil }
        let rest = line.dropFirst(leadingSpaces)
        guard let ch = rest.first, ch == "`" || ch == "~" else { return nil }
        let count = rest.prefix { $0 == ch }.count
        guard count >= 3 else { return nil }
        let info = rest.dropFirst(count).trimmingCharacters(in: .whitespaces)
        return Fence(character: ch, count: count, info: info)
    }

    private var blocks: [Block] {
        var result: [Block] = []
        var activeFence: Fence?
        var lines: [String] = []
        for line in text.components(separatedBy: "\n") {
            let cleanLine = line.hasSuffix("\r") ? String(line.dropLast()) : line
            if let open = activeFence {
                if let close = Self.parseFence(cleanLine),
                   close.character == open.character,
                   close.count >= open.count,
                   close.info.isEmpty {
                    result.append(Block(language: open.info, text: lines.joined(separator: "\n")))
                    lines.removeAll(keepingCapacity: true)
                    activeFence = nil
                } else {
                    lines.append(cleanLine)
                }
            } else if let open = Self.parseFence(cleanLine),
                      !(open.character == "`" && open.info.contains("`")) {
                if !lines.isEmpty {
                    result.append(Block(language: nil, text: lines.joined(separator: "\n")))
                    lines.removeAll(keepingCapacity: true)
                }
                activeFence = open
            } else {
                lines.append(cleanLine)
            }
        }
        if !lines.isEmpty || activeFence != nil {
            result.append(Block(language: activeFence?.info, text: lines.joined(separator: "\n")))
        }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                if let language = block.language {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            Text(language.isEmpty ? "代码" : language)
                            Spacer()
                            CopyButton(text: block.text, showsLabel: true)
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .padding(10)
                        Divider()
                        Text(verbatim: block.text)
                            .font(.system(size: 13, design: .monospaced))
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .padding(11)
                            .frame(width: contentWidth, alignment: .leading)
                    }
                    .background(Palette.raised, in: RoundedRectangle(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Palette.border.opacity(0.6), lineWidth: 0.5) }
                } else if block.text.contains(where: { !$0.isWhitespace }) {
                    FormattedMarkdownBlock(text: block.text, contentWidth: contentWidth)
                        .equatable()
                }
            }
        }
    }
}

private struct FormattedMarkdownBlock: View, Equatable {
    let text: String
    let contentWidth: CGFloat

    var body: some View {
        let markdown = Self.normalizedMathDelimiters(in: text)
        let sections = ReplySection.split(markdown)
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                if section.rows.isEmpty {
                    wrappedMarkdown(section.text)
                } else {
                    ReplyTable(rows: section.rows, width: contentWidth)
                }
            }
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    private func wrappedMarkdown(_ markdown: String) -> some View {
        ViewThatFits(in: .horizontal) {
            MarkdownWidthLayout(width: contentWidth) {
                MarkdownView(markdown)
                    .markdownFeatures([.links, .footnotes])
                    .textSelection(.enabled)
            }
            Text(verbatim: markdown)
                .lineLimit(nil)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .frame(width: contentWidth, alignment: .leading)
    }

    // Match inline code first so examples containing formula delimiters stay literal.
    private static let mathDelimiters = try? NSRegularExpression(
        pattern: #"(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)|(?<!\\)\\\(([^\r\n]*?)(?<!\\)\\\)|(?<!\\)\\\[([\s\S]*?)(?<!\\)\\\]"#
    )

    private static func normalizedMathDelimiters(in text: String) -> String {
        guard let mathDelimiters else { return text }
        let result = NSMutableString(string: text)
        let source = text as NSString
        let matches = mathDelimiters.matches(in: text, range: NSRange(location: 0, length: source.length))
        for match in matches.reversed() {
            let display = match.range(at: 3)
            let inline = match.range(at: 2)
            if display.location != NSNotFound {
                let formula = source.substring(with: display).trimmingCharacters(in: .whitespacesAndNewlines)
                if !formula.isEmpty { result.replaceCharacters(in: match.range, with: "\n\n$$\(formula)$$\n\n") }
            } else if inline.location != NSNotFound {
                let formula = source.substring(with: inline).trimmingCharacters(in: .whitespacesAndNewlines)
                if !formula.isEmpty { result.replaceCharacters(in: match.range, with: "$\(formula)$") }
            }
        }
        return result as String
    }
}

// Measure Markdown after proposing the visible width. The renderer may still report
// a wider size for a table or an inline link/LaTeX segment that cannot wrap.
private struct MarkdownWidthLayout: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: width, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                              proposal: ProposedViewSize(width: width, height: nil))
    }
}

