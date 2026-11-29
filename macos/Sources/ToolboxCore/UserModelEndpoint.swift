import Foundation

public struct UserModelError: Error, Equatable {
    public let code: String
    public init(_ code: String) { self.code = code }
}

/// Host-owned model configuration. Credentials never enter page settings or the package.
public struct UserModelEndpoint: Codable, Equatable {
    public var id = "custom-" + UUID().uuidString.lowercased()
    public var name = ""
    public var url = ""
    public var model = ""
    public var authentication = "apiKey"
    public var credential: String?
    public var timeout = 60
    public var maxTokens = 4096
    public var tokenParameter = "max_tokens"
    public var messageMode = "separate"
    public var revision = 1
    public var lastTest: String?
    public var testedAt: Date?
    public init() {}

    public func target() throws -> URL {
        guard url.utf8.count <= 2048, let target = URL(string: url), target.absoluteString == url,
              let host = target.host, !host.isEmpty, target.user == nil, target.password == nil,
              target.query == nil, target.fragment == nil, !target.path.isEmpty, target.path != "/",
              target.port == nil || (1...65535).contains(target.port!),
              !url.unicodeScalars.contains(where: { CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0) }),
              target.scheme == "https" || (target.scheme == "http" && Self.isLocalHost(host)) else { throw UserModelError("invalid_url") }
        return target
    }
    public static func isLocalHost(_ host: String) -> Bool { ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased()) }
    public func validate() throws {
        guard id.hasPrefix("custom-"), WebRequestEndpoint.validName(id), !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, name.count <= 40 else { throw UserModelError("invalid_name") }
        _ = try target()
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, model.utf8.count <= 128,
              !model.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw UserModelError("invalid_model") }
        guard ["apiKey", "none"].contains(authentication), credential == nil || WebRequestEndpoint.validName(credential!),
              (15...180).contains(timeout), (1...16384).contains(maxTokens),
              ["max_tokens", "max_completion_tokens"].contains(tokenParameter), ["separate", "single"].contains(messageMode),
              (1...Int.max - 1).contains(revision) else { throw UserModelError("invalid_parameters") }
    }
    public func requestBody(messages: [[String: String]]) throws -> String {
        try validate()
        let value: [String: Any] = ["model": model, "messages": messages, "stream": false, tokenParameter: maxTokens]
        return String(data: try JSONSerialization.data(withJSONObject: value), encoding: .utf8)!
    }
    public func validateBody(_ body: String) throws {
        try validate()
        guard body.utf8.count <= 65536, let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
              Set(json.keys) == ["model", "messages", "stream", tokenParameter], json["model"] as? String == model,
              let stream = json["stream"] as? NSNumber, CFGetTypeID(stream) == CFBooleanGetTypeID(), !stream.boolValue,
              let tokens = json[tokenParameter] as? NSNumber, CFGetTypeID(tokens) != CFBooleanGetTypeID(), tokens.doubleValue == Double(maxTokens),
              let messages = json["messages"] as? [[String: String]], (1...2).contains(messages.count),
              messages.allSatisfy({ Set($0.keys) == ["role", "content"] && ["system", "user"].contains($0["role"]!) && $0["content"]!.utf8.count <= 32768 }) else { throw UserModelError("invalid_arguments") }
    }
    public func pageValue(keyAvailable: Bool) -> [String: Any] {
        ["id": id, "name": name, "url": url, "model": model, "authentication": authentication,
         "timeout": timeout, "maxTokens": maxTokens, "tokenParameter": tokenParameter, "messageMode": messageMode,
         "revision": revision, "ready": authentication == "none" || keyAvailable]
    }
    public static let sample = "Please translate this sentence into Chinese."
    public func sampleBody() throws -> String {
        try requestBody(messages: messageMode == "single" ? [["role": "user", "content": "Translate into Chinese. Return only the translation.\n\n" + Self.sample]] : [["role": "system", "content": "Translate into Chinese. Return only the translation."], ["role": "user", "content": Self.sample]])
    }
}

public struct UserModelPreset {
    public let id: String, title: String, englishTitle: String, url: String
    public var tokenParameter = "max_tokens"
    public var authentication = "apiKey"
    public static let all: [UserModelPreset] = [
        .init(id: "custom", title: "自定义接口", englishTitle: "Custom endpoint", url: ""),
        .init(id: "deepseek", title: "DeepSeek", englishTitle: "DeepSeek", url: "https://api.deepseek.com/chat/completions"),
        .init(id: "glm", title: "GLM", englishTitle: "GLM", url: "https://open.bigmodel.cn/api/paas/v4/chat/completions"),
        .init(id: "kimi", title: "Kimi", englishTitle: "Kimi", url: "https://api.moonshot.cn/v1/chat/completions"),
        .init(id: "siliconflow", title: "硅基流动", englishTitle: "SiliconFlow", url: "https://api.siliconflow.cn/v1/chat/completions"),
        .init(id: "bailian", title: "百炼平台", englishTitle: "Alibaba Cloud Bailian", url: "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"),
        .init(id: "openai", title: "OpenAI", englishTitle: "OpenAI", url: "https://api.openai.com/v1/chat/completions", tokenParameter: "max_completion_tokens"),
        .init(id: "local", title: "本机Ollama", englishTitle: "Local Ollama", url: "http://127.0.0.1:11434/v1/chat/completions", authentication: "none")
    ]
}
