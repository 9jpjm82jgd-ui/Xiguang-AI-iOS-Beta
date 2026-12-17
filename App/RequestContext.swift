import Foundation

enum RequestContext {
    static func prompt(model: String, now: Date = Date(), zone: TimeZone = .current) -> String {
        let name: String
        switch model {
        case "deepseek-flash":
            // Rolling alias. Recheck https://api-docs.deepseek.com/updates/ on releases.
            name = "DeepSeek-V4.1-Flash-1214（\(model)，按 2026-12-14 官方映射）"
        case "gpt-6.3-astra":
            name = "GPT-6.3 Astra（\(model)）"
        default:
            name = model
        }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.calendar = Calendar(identifier: .gregorian)
        clock.timeZone = zone
        clock.dateFormat = "yyyy年M月d日 HH:mm '(UTC'xxx')'"
        return "你的当前模型：\(name)\n当前系统时间：\(clock.string(from: now))"
    }

    // Enrich a copy only. A tool loop may send the same history more than once.
    static func addingContext(to payload: [String: Any], now: Date = Date(),
                              zone: TimeZone = .current) -> [String: Any] {
        guard let model = payload["model"] as? String,
              var turns = payload["messages"] as? [[String: Any]] else { return payload }
        let context = prompt(model: model, now: now, zone: zone)
        if turns.first?["role"] as? String == "system", let original = turns[0]["content"] as? String {
            turns[0]["content"] = original + "\n\n" + context
        } else {
            turns.insert(["role": "system", "content": context], at: 0)
        }
        var result = payload
        result["messages"] = turns
        return result
    }
}
