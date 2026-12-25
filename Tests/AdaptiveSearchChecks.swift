import Foundation

@main
struct AdaptiveSearchChecks {
    static func main() throws {
        let prior = "DeepSeek 新模型"
        let off = SearchPlan(.disabled, question: "请联网搜索", previous: prior)
        precondition(!off.allowWeb && off.query == nil)
        let denied = SearchPlan(.required, question: "不要联网，查一下", previous: nil)
        precondition(!denied.allowWeb && denied.query == nil)
        let plain = SearchPlan(.automatic, question: "一加一", previous: nil)
        precondition(plain.allowWeb && plain.query == nil)
        let follow = SearchPlan(.automatic, question: "你确定？", previous: prior)
        precondition(follow.query?.contains(prior) == true)
        precondition(SearchPlan(.required, question: "苹果", previous: nil).query == "苹果")
        precondition(SearchPlan(.automatic, question: "联网查一下", previous: prior).query != nil)
        let raw = Data(#"{"results":[{"title":"官方","url":"https://example.org","snippet":"摘要"},{"url":"https://example.org","summary":"重复"},{"url":"file:///tmp/a","summary":"忽略"},{"url":"https://b.example.org","summary":""}]}"#.utf8)
        let rows = try SearchEvidence.decode(raw)
        precondition(rows.count == 1 && rows[0].summary == "摘要")
        let empty = try SearchEvidence.decode(Data(#"{"results":[]}"#.utf8))
        precondition(empty.isEmpty)
        precondition((try? SearchEvidence.decode(Data("{}".utf8))) == nil)
        let saved = try JSONEncoder().encode(rows)
        let restored = try JSONDecoder().decode([SearchEvidence].self, from: saved)
        precondition(restored.first?.url == rows.first?.url)
        print("Adaptive search checks passed")
    }
}
