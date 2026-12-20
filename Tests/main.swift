import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

for p in LabProvider.allCases {
    let messages = [["role":"user","content":"test"]]
    func make(_ effort:String) throws -> URLRequest {
        try p.request(key:"fixture-key", model:p.preset, effort:effort, messages:messages)
    }
    for level in [""] + p.levels(p.preset) {
        let req = try make(level)
        precondition(req.url?.host == p.host && req.url?.scheme == "https")
        let body = String(decoding:req.httpBody!,as:UTF8.self)
        precondition(!body.contains("fixture-key"))
        let json = try JSONSerialization.jsonObject(with:req.httpBody!) as! LabProvider.Object
        let context: String
        switch p {
        case .openAI:
            context = json["instructions"] as! String
            precondition(json["input"] as! [[String:String]] == messages)
        case .claude:
            context = json["system"] as! String
            precondition(json["messages"] as! [[String:String]] == messages)
        case .gemini:
            let instruction = json["systemInstruction"] as! LabProvider.Object
            context = (instruction["parts"] as! [[String:String]])[0]["text"]!
            precondition((json["contents"] as! [LabProvider.Object]).count == messages.count)
        default:
            let turns = json["messages"] as! [[String:String]]
            precondition(turns[0]["role"] == "system" && Array(turns.dropFirst()) == messages)
            context = turns[0]["content"]!
        }
        precondition(context.contains(p.preset) && context.contains("当前系统时间："))
        precondition(body.components(separatedBy: "当前系统时间：").count == 2)
        let selected: String?
        switch p {
        case .openAI:
            selected = (json["reasoning"] as? [String:String])?["effort"]
            precondition(json["max_output_tokens"] as? Int == p.maxOutputTokens(for: level))
        case .claude:
            selected = (json["output_config"] as? [String:String])?["effort"]
            precondition(json["max_tokens"] as? Int == p.maxOutputTokens(for: level))
        case .gemini:
            let config = json["generationConfig"] as? LabProvider.Object
            selected = (config?["thinkingConfig"] as? [String:String])?["thinkingLevel"]?.lowercased()
            precondition(config?["maxOutputTokens"] as? Int == p.maxOutputTokens(for: level))
        case .kimi: selected = (json["thinking"] as? [String:String])?["type"]
        default: selected = json["reasoning_effort"] as? String
        }
        precondition(selected == (level.isEmpty ? nil : level))
        let auth = p == .claude ? "x-api-key" : (p == .gemini ? "x-goog-api-key" : "Authorization")
        precondition(req.value(forHTTPHeaderField:auth) == (auth == "Authorization" ? "Bearer fixture-key" : "fixture-key"))
    }
    precondition((try? make("unlisted")) == nil && p.levels("unknown").isEmpty)
    let sample: String
    switch p {
    case .openAI: sample = #"{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}"#
    case .claude: sample = #"{"content":[{"type":"thinking","thinking":"ignore"},{"type":"text","text":"ok"}]}"#
    case .gemini: sample = #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"ignore"},{"text":"ok"}]}}]}"#
    default: sample = #"{"choices":[{"message":{"content":"ok"}}],"usage":{"prompt_tokens":5,"completion_tokens":2}}"#
    }
    let data = Data(sample.utf8)
    let result = try p.decode(data,status:200)
    precondition(result.0 == "ok")
    for status in [302,400,401,403,404,429,500] { precondition((try? p.decode(data,status:status)) == nil) }
    for invalid in ["{}", "{"] { precondition((try? p.decode(Data(invalid.utf8),status:200)) == nil) }
    print(p.rawValue, "fixtures passed")
}

// Effort-scaled token limits
precondition(LabProvider.openAI.maxOutputTokens(for: "") == 8192)
precondition(LabProvider.openAI.maxOutputTokens(for: "low") == 8192)
precondition(LabProvider.openAI.maxOutputTokens(for: "medium") == 16384)
precondition(LabProvider.openAI.maxOutputTokens(for: "high") == 32768)
precondition(LabProvider.openAI.maxOutputTokens(for: "xhigh") == 32768)
precondition(LabProvider.claude.maxOutputTokens(for: "") == 8192)
precondition(LabProvider.claude.maxOutputTokens(for: "low") == 8192)
precondition(LabProvider.claude.maxOutputTokens(for: "medium") == 16384)
precondition(LabProvider.claude.maxOutputTokens(for: "high") == 32768)
precondition(LabProvider.claude.maxOutputTokens(for: "max") == 64000)
precondition(LabProvider.gemini.maxOutputTokens(for: "") == 8192)
precondition(LabProvider.gemini.maxOutputTokens(for: "minimal") == 8192)
precondition(LabProvider.gemini.maxOutputTokens(for: "low") == 8192)
precondition(LabProvider.gemini.maxOutputTokens(for: "medium") == 16384)
precondition(LabProvider.gemini.maxOutputTokens(for: "high") == 32768)

// Whitespace trimming for key & model ID
do {
    precondition(LabProvider.openAI.levels("  \(LabProvider.openAI.preset)  ") == LabProvider.openAI.levels(LabProvider.openAI.preset))
    let req = try LabProvider.openAI.request(key: "  fixture-key \n", model: "  \(LabProvider.openAI.preset)  ", effort: "high", messages: [["role":"user","content":"hi"]])
    precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key")
    let json = try JSONSerialization.jsonObject(with: req.httpBody!) as! LabProvider.Object
    precondition(json["model"] as? String == LabProvider.openAI.preset)
}

// Multi-turn Gemini assistant -> model role mapping
do {
    let multiTurn = [
        ["role": "user", "content": "hi"],
        ["role": "assistant", "content": "hello"],
        ["role": "user", "content": "follow-up"]
    ]
    let req = try LabProvider.gemini.request(key: "fixture-key", model: LabProvider.gemini.preset, effort: "medium", messages: multiTurn)
    let json = try JSONSerialization.jsonObject(with: req.httpBody!) as! LabProvider.Object
    let contents = json["contents"] as! [LabProvider.Object]
    precondition(contents.count == 3)
    precondition(contents.map { $0["role"] as? String } == ["user", "model", "user"])
}

// Partial-answer preservation on truncation across providers
do {
    let openAITruncated = #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"message","content":[{"type":"output_text","text":"partial openai"}]}]}"#
    let (openAIAns, _) = try LabProvider.openAI.decode(Data(openAITruncated.utf8), status: 200)
    precondition(openAIAns.hasPrefix("partial openai") && openAIAns.contains("长度上限"))

    let openAIEmptyTruncated = #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[]}"#
    precondition((try? LabProvider.openAI.decode(Data(openAIEmptyTruncated.utf8), status: 200)) == nil)

    let openAIContentFilter = #"{"status":"incomplete","incomplete_details":{"reason":"content_filter"},"output":[{"type":"message","content":[{"type":"output_text","text":"filtered"}]}]}"#
    precondition((try? LabProvider.openAI.decode(Data(openAIContentFilter.utf8), status: 200)) == nil)

    let claudeTruncated = #"{"stop_reason":"max_tokens","content":[{"type":"text","text":"partial claude"}]}"#
    let (claudeAns, _) = try LabProvider.claude.decode(Data(claudeTruncated.utf8), status: 200)
    precondition(claudeAns.hasPrefix("partial claude") && claudeAns.contains("长度上限"))

    let claudeEmptyTruncated = #"{"stop_reason":"max_tokens","content":[]}"#
    precondition((try? LabProvider.claude.decode(Data(claudeEmptyTruncated.utf8), status: 200)) == nil)

    let geminiTruncated = #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"text":"partial gemini"}]}}]}"#
    let (geminiAns, _) = try LabProvider.gemini.decode(Data(geminiTruncated.utf8), status: 200)
    precondition(geminiAns.hasPrefix("partial gemini") && geminiAns.contains("长度上限"))

    let geminiEmptyTruncated = #"{"candidates":[{"finishReason":"MAX_TOKENS","content":{"parts":[{"thought":true,"text":"only thinking"}]}}]}"#
    precondition((try? LabProvider.gemini.decode(Data(geminiEmptyTruncated.utf8), status: 200)) == nil)

    let compatTruncated = #"{"choices":[{"finish_reason":"length","message":{"content":"partial compat"}}]}"#
    for compat in [LabProvider.grok, .minimax, .doubao, .kimi] {
        let (ans, _) = try compat.decode(Data(compatTruncated.utf8), status: 200)
        precondition(ans.hasPrefix("partial compat") && ans.contains("长度上限"))
    }
    let compatEmptyTruncated = #"{"choices":[{"finish_reason":"length","message":{"content":""}}]}"#
    precondition((try? LabProvider.grok.decode(Data(compatEmptyTruncated.utf8), status: 200)) == nil)
}

// MiniMax HTTP 200 base_resp business errors
do {
    for (code, expected) in [(1002, "频繁"), (1004, "Key"), (1008, "余额"), (1026, "安全")] {
        let payload = #"{"base_resp":{"status_code":\#(code),"status_msg":"raw"}}"#
        do {
            _ = try LabProvider.minimax.decode(Data(payload.utf8), status: 200)
            preconditionFailure("Expected MiniMax error for code \(code)")
        } catch {
            precondition(error.localizedDescription.contains("\(code)") && error.localizedDescription.contains(expected))
        }
    }
    let unknownErr = #"{"base_resp":{"status_code":2049,"status_msg":"custom issue"}}"#
    do {
        _ = try LabProvider.minimax.decode(Data(unknownErr.utf8), status: 200)
        preconditionFailure("Expected MiniMax error for code 2049")
    } catch {
        precondition(error.localizedDescription.contains("2049") && error.localizedDescription.contains("custom issue"))
    }
    let okPayload = #"{"base_resp":{"status_code":0,"status_msg":"success"},"choices":[{"message":{"content":"ok"}}]}"#
    let (ans, _) = try LabProvider.minimax.decode(Data(okPayload.utf8), status: 200)
    precondition(ans == "ok")
}

// MiniMax <think>...</think> prefix vs literal </think> in normal text
do {
    let prefixed = #"{"choices":[{"message":{"content":"  \n<think>internal reasoning</think>\nfinal answer"}}]}"#
    let (ans1, _) = try LabProvider.minimax.decode(Data(prefixed.utf8), status: 200)
    precondition(ans1 == "final answer")

    let literal = #"{"choices":[{"message":{"content":"Close reasoning tags with </think> in markup."}}]}"#
    let (ans2, _) = try LabProvider.minimax.decode(Data(literal.utf8), status: 200)
    precondition(ans2 == "Close reasoning tags with </think> in markup.")
}

// Gemini thoughtsTokenCount usage reporting
do {
    let withThoughts = #"{"candidates":[{"content":{"parts":[{"thought":true,"text":"hmm"},{"text":"42"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":20,"thoughtsTokenCount":100}}"#
    let (ans, stats) = try LabProvider.gemini.decode(Data(withThoughts.utf8), status: 200)
    precondition(ans == "42")
    precondition(stats.contains("输入 10") && stats.contains("输出 120（含思考 100）"))

    let noThoughts = #"{"candidates":[{"content":{"parts":[{"text":"42"}]}}],"usageMetadata":{"promptTokenCount":10,"candidatesTokenCount":20}}"#
    let (_, stats2) = try LabProvider.gemini.decode(Data(noThoughts.utf8), status: 200)
    precondition(stats2 == "输入 10 · 输出 20 Token")
}

print("all regression checks passed")
