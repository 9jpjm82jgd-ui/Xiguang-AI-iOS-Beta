import Foundation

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
        if !level.isEmpty { precondition(body.lowercased().contains("\"\(level)\"")) }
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
