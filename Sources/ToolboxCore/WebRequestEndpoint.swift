import Foundation

/// Named, exact endpoints. Pages cannot supply URLs, headers or authentication values.
public struct WebRequestEndpoint: Codable {
    public var id: String
    public var url: String
    public var method: String
    public var queryKeys: [String]?
    public var headers: [String: String]?
    public var credential: String?
    public var jsonModels: [String]?
    public var sessionCookies: Bool?
    public var responseLimit: Int?

    public static func validName(_ value: String) -> Bool {
        value.range(of: "^[a-zA-Z0-9_.-]{1,80}$", options: .regularExpression) != nil
    }
    public func validate() throws {
        guard Self.validName(id), ["GET", "POST"].contains(method), url.utf8.count <= 2048,
              let target = URL(string: url), target.scheme == "https", target.host?.contains(".") == true,
              target.user == nil, target.password == nil, target.query == nil, target.fragment == nil,
              target.port == nil || target.port == 443, target.absoluteString == url,
              (queryKeys ?? []).count <= 24, (queryKeys ?? []).allSatisfy(Self.validName),
              (1024...1_048_576).contains(responseLimit ?? 131_072) else { throw WireError.invalid }
        let allowed: Set<String> = ["accept", "content-type", "referer", "origin", "user-agent"]
        for (key, value) in headers ?? [:] {
            guard allowed.contains(key.lowercased()), value.utf8.count <= 2048,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { throw WireError.invalid }
        }
        if let credential {
            guard Self.validName(credential), method == "POST", (queryKeys ?? []).isEmpty, sessionCookies != true else { throw WireError.invalid }
        }
        if let models = jsonModels {
            guard method == "POST", !models.isEmpty, models.count <= 16, models.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 128 }) else { throw WireError.invalid }
        }
    }
    public func request(query: [String: String], body: String?) throws -> URLRequest {
        try validate()
        guard Set(query.keys).isSubset(of: Set(queryKeys ?? [])), query.values.allSatisfy({ $0.utf8.count <= 2048 }),
              (body?.utf8.count ?? 0) <= 65_536, method == "POST" || body == nil else { throw WireError.invalid }
        if let models = jsonModels {
            guard let data = body?.data(using: .utf8), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let model = json["model"] as? String, models.contains(model), json["stream"] as? Bool != true else { throw WireError.invalid }
        }
        var components = URLComponents(string: url)!
        if !query.isEmpty { components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let target = components.url, target.absoluteString.utf8.count <= 8192 else { throw WireError.invalid }
        var request = URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method; request.httpBody = body.map { Data($0.utf8) }
        for (key, value) in headers ?? [:] { request.setValue(value, forHTTPHeaderField: key) }
        return request
    }
}
