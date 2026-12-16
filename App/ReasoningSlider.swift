import Foundation

// Coordinates are logical (low to high). The view mirrors them only at the edge.
struct ReasoningMotion {
    let last: Int
    private(set) var committed: Int
    private(set) var preview: Int
    private(set) var drag: CGFloat?
    private var offset: CGFloat = 0

    init(count: Int, index: Int) {
        let end = max(0, count - 1)
        last = end
        committed = min(end, max(0, index))
        preview = min(end, max(0, index))
    }

    var progress: CGFloat { drag ?? CGFloat(committed) / CGFloat(max(1, last)) }

    mutating func update(start: CGFloat, x: CGFloat, radius: CGFloat, travel: CGFloat) -> Bool {
        guard last > 0, travel > 0 else { return false }
        if drag == nil {
            let delta = start - progress * travel
            offset = abs(delta) <= min(radius, travel / CGFloat(last) * 0.45) ? delta : 0
        }
        let p = min(1, max(0, (x - offset) / travel))
        drag = p
        let nearest = Int((p * CGFloat(last)).rounded())
        guard nearest != preview else { return false }
        preview = nearest
        return true
    }

    mutating func settle(_ index: Int) {
        committed = min(last, max(0, index))
        preview = committed
        drag = nil
        offset = 0
    }

    mutating func sync(_ index: Int) {
        if drag == nil { settle(index) }
    }

    mutating func finish(enabled: Bool) -> Int? {
        guard drag != nil else { return nil }
        let changed = committed != preview || !enabled
        settle(preview)
        return changed ? committed : nil
    }
}

#if canImport(SwiftUI) && canImport(UIKit)
import SwiftUI
import UIKit

@MainActor
struct ReasoningSlider: View {
    let labels: [String]
    let index: Int
    let model: String
    let enabled: Bool
    let onCommit: (Int) -> Void
    @State private var motion: ReasoningMotion
    @GestureState private var tracking = false
    @State private var feedback = UISelectionFeedbackGenerator()
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.isEnabled) private var interactive

    init(labels: [String], index: Int, model: String, enabled: Bool = true,
         onCommit: @escaping (Int) -> Void) {
        self.labels = labels
        self.index = index
        self.model = model
        self.enabled = enabled
        self.onCommit = onCommit
        _motion = State(initialValue: ReasoningMotion(count: labels.count, index: index))
    }

    private var accent: Color {
        scheme == .dark ? Color(red: 0.40, green: 0.78, blue: 1) : Color(red: 0.13, green: 0.33, blue: 0.83)
    }
    private var snap: Animation? {
        reduceMotion ? nil : .spring(duration: 0.21, bounce: 0.06)
    }
    private var title: String {
        guard enabled || motion.drag != nil else { return "深度思考已关闭" }
        return labels.indices.contains(motion.preview) ? labels[motion.preview] : "—"
    }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 3) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(accent)
                    .lineLimit(1).minimumScaleFactor(0.65)
                    .frame(maxWidth: .infinity)
                Text(model)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            .transaction { $0.animation = nil }
            GeometryReader { proxy in
                let width = proxy.size.width
                let height = min(76, max(48, width * 0.208))
                let inset = height * 0.155
                let diameter = height - 2 * inset
                let travel = max(1, width - height)
                let radius = height / 2
                let rtl = direction == .rightToLeft
                let p = motion.progress
                let fill = diameter + travel * p
                ZStack {
                    shell
                    Capsule().fill(Color.primary.opacity(scheme == .dark ? 0.15 : 0.09))
                        .padding(inset)
                    Capsule()
                        .fill(LinearGradient(colors: [Color.indigo, Color.blue, Color.cyan],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: fill, height: diameter)
                        .position(x: inset + fill / 2, y: radius)
                    ForEach(labels.indices, id: \.self) { i in
                        let step = CGFloat(i) / CGFloat(max(1, labels.count - 1))
                        Circle()
                            .fill(step <= p ? Color.white.opacity(0.48) : Color.secondary.opacity(0.48))
                            .frame(width: diameter * 0.18, height: diameter * 0.18)
                            .position(x: radius + travel * step, y: radius)
                    }
                    Circle()
                        .fill(.white)
                        .overlay(Circle().strokeBorder(.black.opacity(0.07)))
                        .shadow(color: .black.opacity(0.19), radius: 3, y: 2)
                        .frame(width: diameter * 0.84, height: diameter * 0.84)
                        .position(x: radius + travel * p, y: radius)
                }
                .environment(\.layoutDirection, .leftToRight)
                .frame(width: width, height: height)
                .scaleEffect(x: rtl ? -1 : 1, y: 1)
                .frame(width: width, height: proxy.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .updating($tracking) { _, active, _ in active = true }
                    .onChanged { value in
                        follow(value, width: width, radius: radius, travel: travel, rtl: rtl)
                    }
                    .onEnded { value in
                        guard interactive, labels.count > 1 else { return }
                        follow(value, width: width, radius: radius, travel: travel, rtl: rtl)
                        let target = withAnimation(snap) { motion.finish(enabled: enabled) }
                        if let target { onCommit(target) }
                    })
            }
            .frame(height: 76)
        }
        .onChange(of: labels.count) { _, count in
            motion = ReasoningMotion(count: count, index: index)
        }
        .onChange(of: index) { _, value in motion.sync(value) }
        .onChange(of: tracking) { _, active in
            // Normal releases already settled synchronously. Only cancellations remain.
            if !active && motion.drag != nil { withAnimation(snap) { motion.settle(index) } }
        }
        .onDisappear { motion.settle(index) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("推理等级，" + model)
        .accessibilityValue(title)
        .accessibilityAdjustableAction { action in
            guard interactive, !labels.isEmpty, motion.drag == nil else { return }
            let target: Int
            switch action {
            case .increment: target = min(motion.last, motion.committed + 1)
            case .decrement: target = max(0, motion.committed - 1)
            @unknown default: return
            }
            guard target != motion.committed || !enabled else { return }
            withAnimation(snap) { motion.settle(target) }
            feedback.selectionChanged()
            onCommit(target)
        }
    }

    private func follow(_ value: DragGesture.Value, width: CGFloat, radius: CGFloat,
                        travel: CGFloat, rtl: Bool) {
        guard interactive else { return }
        let start = (rtl ? width - value.startLocation.x : value.startLocation.x) - radius
        let x = (rtl ? width - value.location.x : value.location.x) - radius
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        let changed = withTransaction(transaction) {
            motion.update(start: start, x: x, radius: radius * 0.60, travel: travel)
        }
        if changed { feedback.selectionChanged(); feedback.prepare() }
    }

    private var shell: some View {
        Group {
            if opaque {
                Capsule().fill(Color(uiColor: .secondarySystemBackground))
            } else if #available(iOS 26.0, *) {
                Capsule().fill(.clear).glassEffect(.regular, in: Capsule())
            } else {
                Capsule().fill(.ultraThinMaterial)
            }
        }
        .overlay(Capsule().strokeBorder(
            LinearGradient(colors: [.white.opacity(0.78), .white.opacity(0.12), .black.opacity(0.12)],
                           startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 4)
    }
}
#endif
