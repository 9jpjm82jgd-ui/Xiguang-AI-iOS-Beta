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
        case .openAI: selected = (json["reasoning"] as? [String:String])?["effort"]
        case .claude: selected = (json["output_config"] as? [String:String])?["effort"]
        case .gemini:
            let config = json["generationConfig"] as? LabProvider.Object
            selected = (config?["thinkingConfig"] as? [String:String])?["thinkingLevel"]?.lowercased()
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
