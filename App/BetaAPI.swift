import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum LabProvider: String, CaseIterable {
    case openAI = "OpenAI"
    case claude = "Claude"
    case gemini = "Gemini"
    case grok = "Grok"
    case minimax = "MiniMax（国内）"
    case doubao = "豆包 · 火山方舟"
    case kimi = "Kimi（国内）"

    var preset: String {
        switch self {
        case .openAI: return "gpt-5.4"
        case .claude: return "claude-opus-4-6"
        case .gemini: return "gemini-3-flash-preview"
        case .grok: return "grok-4.3"
        case .minimax: return "MiniMax-M2.5"
        case .doubao: return "doubao-seed-2-1-pro-260915"
        case .kimi: return "kimi-k2.5"
        }
    }

    func levels(_ model: String) -> [String] {
        guard model.trimmingCharacters(in: .whitespacesAndNewlines) == preset else { return [] }
        switch self {
        case .openAI: return ["none", "low", "medium", "high", "xhigh"]
        case .claude: return ["low", "medium", "high", "max"]
        case .gemini, .doubao: return ["minimal", "low", "medium", "high"]
        case .kimi: return ["enabled", "disabled"]
        case .grok, .minimax: return []
        }
    }

    func maxOutputTokens(for effort: String) -> Int {
        switch self {
        case .openAI:
            switch effort {
            case "medium": return 16384
            case "high", "xhigh": return 32768
            default: return 8192
            }
        case .claude:
            switch effort {
            case "medium": return 16384
            case "high": return 32768
            case "max": return 64000
            default: return 8192
            }
        case .gemini:
            switch effort {
            case "medium": return 16384
            case "high": return 32768
            default: return 8192
            }
        default:
            return 8192
        }
    }

    var host: String {
        switch self {
        case .openAI: return "api.openai.com"
        case .claude: return "api.anthropic.com"
        case .gemini: return "generativelanguage.googleapis.com"
        case .grok: return "api.x.ai"
        case .minimax: return "api.minimaxi.com"
        case .doubao: return "ark.cn-beijing.volces.com"
        case .kimi: return "api.moonshot.cn"
        }
    }

    typealias Object = [String: Any]
    func request(key: String, model: String, effort: String, messages: [[String:String]]) throws -> URLRequest {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, key.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !model.isEmpty, model.count <= 128,
              model.range(of: "[^a-zA-Z0-9._-]", options: .regularExpression) == nil,
              model != ".", model != "..", effort.isEmpty || levels(model).contains(effort),
              !messages.isEmpty else { throw LabError("请检查密钥、模型 ID 和推理选项。") }
        var path = "/v1/chat/completions"
        var headers = ["Authorization":"Bearer \(key)"]
        var body: Object = ["model":model, "messages":messages, "stream":false]
        switch self {
        case .openAI:
            path = "/v1/responses"
            body = ["model":model, "input":messages, "store":false, "max_output_tokens":maxOutputTokens(for: effort)]
            if !effort.isEmpty { body["reasoning"] = ["effort":effort] }
        case .claude:
            path = "/v1/messages"
            headers = ["x-api-key":key, "anthropic-version":"2023-06-01"]
            body["max_tokens"] = maxOutputTokens(for: effort)
            if !effort.isEmpty {
                body["thinking"] = ["type":"adaptive"]
                body["output_config"] = ["effort":effort]
            }
        case .gemini:
            path = "/v1beta/models/\(model):generateContent"
            headers = ["x-goog-api-key":key]
            var config: Object = ["maxOutputTokens":maxOutputTokens(for: effort)]
            if !effort.isEmpty { config["thinkingConfig"] = ["thinkingLevel":effort.uppercased()] }
            let contents: [Object] = messages.map { m in
                ["role":m["role"] == "assistant" ? "model" : "user", "parts":[["text":m["content"] ?? ""]]]
            }
            body = ["contents":contents, "generationConfig":config]
        case .doubao:
            path = "/api/v3/chat/completions"
            if !effort.isEmpty { body["reasoning_effort"] = effort }
        case .kimi:
            if !effort.isEmpty { body["thinking"] = ["type":effort] }
        case .minimax, .grok: break
        }
        let context = RequestContext.prompt(model: model)
        switch self {
        case .openAI: body["instructions"] = context
        case .claude: body["system"] = context
        case .gemini: body["systemInstruction"] = ["parts": [["text": context]]]
        case .doubao, .kimi, .minimax, .grok:
            body["messages"] = [["role": "system", "content": context]] + messages
        }
        guard let url = URL(string:"https://\(host)\(path)") else { throw LabError("地址无效") }
        var r = URLRequest(url:url, timeoutInterval:180)
        r.httpMethod = "POST"
        r.allHTTPHeaderFields = headers
        r.setValue("application/json", forHTTPHeaderField:"Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject:body)
        return r
    }

    func decode(_ data: Data, status: Int) throws -> (String,String) {
        guard (200...299).contains(status) else {
            let hint: String
            switch status {
            case 401,403: hint = "检查密钥、地区与模型权限"
            case 429: hint = "检查额度或请求频率"
            case 400,404,422: hint = "检查模型 ID 与推理参数"
            default: hint = "请求失败，请稍后再试"
            }
            throw LabError("HTTP \(status) · \(hint)")
        }
        guard let root = try JSONSerialization.jsonObject(with:data) as? Object else { throw LabError("响应格式异常") }
        var usage = root["usage"] as? Object ?? [:]
        var answer = ""
        var truncated = false
        switch self {
        case .openAI:
            let responseStatus = root["status"] as? String
            let incompleteReason = (root["incomplete_details"] as? Object)?["reason"] as? String
            if responseStatus == "incomplete",
               incompleteReason == "max_output_tokens" || incompleteReason == "max_tokens" {
                truncated = true
            } else if responseStatus != "completed" {
                throw LabError("响应未完成，请缩短输入或降低推理等级。")
            }
            for item in root["output"] as? [Object] ?? [] where item["type"] as? String == "message" {
                for part in item["content"] as? [Object] ?? [] where part["type"] as? String == "output_text" {
                    answer += part["text"] as? String ?? ""
                }
            }
        case .claude:
            for item in root["content"] as? [Object] ?? [] where item["type"] as? String == "text" {
                answer += item["text"] as? String ?? ""
            }
            truncated = root["stop_reason"] as? String == "max_tokens"
        case .gemini:
            let first = (root["candidates"] as? [Object])?.first
            let content = first?["content"] as? Object
            for part in content?["parts"] as? [Object] ?? [] where part["thought"] as? Bool != true {
                answer += part["text"] as? String ?? ""
            }
            usage = root["usageMetadata"] as? Object ?? [:]
            truncated = first?["finishReason"] as? String == "MAX_TOKENS"
        default:
            if self == .minimax,
               let baseResp = root["base_resp"] as? Object,
               let code = baseResp["status_code"] as? Int, code != 0 {
                let reason: String
                switch code {
                case 1002: reason = "请求过于频繁，请稍后重试"
                case 1004, 1016: reason = "API Key 无效或无权限"
                case 1008: reason = "账户余额不足"
                case 1026, 1027: reason = "内容触发安全策略"
                default:
                    let msg = (baseResp["status_msg"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    reason = !msg.isEmpty && msg.count <= 120 ? msg : "服务返回异常"
                }
                throw LabError("MiniMax 错误 \(code) · \(reason)")
            }
            let first = (root["choices"] as? [Object])?.first
            let message = first?["message"] as? Object
            answer = message?["content"] as? String ?? ""
            truncated = first?["finish_reason"] as? String == "length"
            if self == .minimax {
                let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.hasPrefix("<think>"), let end = trimmed.range(of: "</think>") {
                    answer = String(trimmed[end.upperBound...])
                }
            }
        }
        answer = answer.trimmingCharacters(in:.whitespacesAndNewlines)
        if answer.isEmpty {
            if truncated {
                throw LabError("输出被截断且未生成正文，请缩短问题或降低推理等级。")
            }
            throw LabError("未收到文本回答，请检查模型能力。")
        }
        if truncated {
            answer += "\n\n（输出已达到长度上限，内容可能不完整）"
        }
        let input = (usage["input_tokens"] ?? usage["prompt_tokens"] ?? usage["promptTokenCount"]) as? Int
        let thoughts = self == .gemini ? (usage["thoughtsTokenCount"] as? Int) : nil
        let rawOutput = (usage["output_tokens"] ?? usage["completion_tokens"] ?? usage["candidatesTokenCount"]) as? Int
        let output: Int?
        if let thoughts, thoughts > 0 {
            output = (rawOutput ?? 0) + thoughts
        } else {
            output = rawOutput
        }
        let outputText: String
        if let output, let thoughts, thoughts > 0 {
            outputText = "\(output)（含思考 \(thoughts)）"
        } else {
            outputText = output.map(String.init) ?? "—"
        }
        let stats = "输入 \(input.map(String.init) ?? "—") · 输出 \(outputText) Token"
        return (answer,stats)
    }
}

struct LabError: LocalizedError {
    let errorDescription: String?
    init(_ message:String) { errorDescription = message }
}

final class LabNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
