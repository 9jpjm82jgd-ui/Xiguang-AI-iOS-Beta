import Foundation

@main
struct ContextChecks {
    static func main() {
        let now = ISO8601DateFormatter().date(from: "2026-12-17T16:13:00Z")!
        let east = TimeZone(secondsFromGMT: 8 * 3600)!
        let west = TimeZone(secondsFromGMT: 6 * 3600)!
        let prompt = RequestContext.prompt(model: "deepseek-flash", now: now, zone: east)
        precondition(prompt.contains("DeepSeek-V4.1-Flash-1214"))
        precondition(prompt.contains("2026年12月18日 00:13 (UTC+08:00)"))
        let other = RequestContext.prompt(model: "gpt-6.3-astra", now: now, zone: west)
        precondition(other.contains("GPT-6.3 Astra") && other.contains("2026年12月17日 22:13"))
        let user = ["role": "user", "content": "hello"]
        for prefix in [[], [["role": "system", "content": "original"]]] as [[[String: String]]] {
            let history = prefix + [user]
            let payload: [String: Any] = ["model": "custom-id", "messages": history, "stream": true]
            for minute in 0...1 {
                let sent = RequestContext.addingContext(to: payload, now: now.addingTimeInterval(Double(minute * 60)), zone: east)
                let turns = sent["messages"] as! [[String: String]]
                precondition(turns.count == 2 && turns[1] == user && turns[0]["role"] == "system")
                let content = turns[0]["content"]!
                precondition(content.hasPrefix(prefix.isEmpty ? "你的当前模型：" : "original\n\n"))
                precondition(content.components(separatedBy: "custom-id").count == 2)
                precondition(content.contains("00:\(13 + minute)"))
                precondition(sent["stream"] as? Bool == true && payload["messages"] as! [[String: String]] == history)
            }
        }
    }
}
