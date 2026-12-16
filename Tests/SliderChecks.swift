import Foundation

@main
struct SliderChecks {
    static func main() {
        var checks = 0
        for count in [2, 3, 4, 5, 6, 8] {
            for width: CGFloat in [240, 280, 320, 354, 390, 430, 600] {
                let height = min(76, max(48, width * 0.208))
                let travel = width - height
                for rtl in [false, true] {
                    func physical(_ x: CGFloat) -> CGFloat { rtl ? width - x : x }
                    func logical(_ x: CGFloat) -> CGFloat { physical(x) - height / 2 }
                    for initial in 0..<count {
                        for target in 0..<count {
                            var s = ReasoningMotion(count: count, index: initial)
                            let x = physical(height / 2 + travel * CGFloat(target) / CGFloat(count - 1))
                            let point = logical(x)
                            let tick = s.update(start: point, x: point, radius: height * 0.30, travel: travel)
                            precondition(tick == (initial != target))
                            precondition(!s.update(start: point, x: point, radius: height * 0.30, travel: travel))
                            let before = s.progress
                            s.sync(initial)
                            precondition(s.committed == initial && s.progress == before && s.preview == target)
                            let write = s.finish(enabled: true)
                            precondition(write == (initial == target ? nil : target))
                            precondition(s.committed == target && s.drag == nil)
                            let settled = s.progress
                            s.sync(target)
                            precondition(s.progress == settled && s.finish(enabled: true) == nil)
                            checks += 1
                        }
                    }
                    var m = ReasoningMotion(count: count, index: 0)
                    var ticks = 0
                    for pass in 0..<10 {
                        for n in 0...200 {
                            let p = CGFloat(pass % 2 == 0 ? n : 200 - n) / 200
                            let changed = m.update(start: 5, x: p * travel + 5, radius: 15, travel: travel)
                            if changed { ticks += 1 }
                            precondition(abs(m.progress - p) < 0.00001 && m.committed == 0)
                        }
                    }
                    precondition(ticks == 10 * (count - 1))
                    precondition(m.finish(enabled: true) == nil)
                    _ = m.update(start: 0, x: travel * 2, radius: 15, travel: travel)
                    precondition(m.progress == 1)
                    m.settle(0)
                    precondition(m.progress == 0 && m.drag == nil)
                    _ = m.update(start: 0, x: -10, radius: 15, travel: travel)
                    precondition(m.finish(enabled: false) == 0)
                    _ = m.update(start: 0, x: 0.83 * travel, radius: 15, travel: travel)
                    let snap = Int((0.83 * Double(count - 1)).rounded())
                    precondition(m.finish(enabled: true) == snap)
                }
            }
        }
        for n in [0, 1] {
            var s = ReasoningMotion(count: n, index: 0)
            precondition(!s.update(start: 0, x: 50, radius: 10, travel: 100))
            precondition(s.progress == 0 && s.finish(enabled: true) == nil)
        }
        print("Passed \(checks) stop combinations and 840 continuous sweeps")
    }
}
