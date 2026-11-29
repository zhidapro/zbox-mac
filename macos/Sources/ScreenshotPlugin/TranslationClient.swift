import Foundation
import CryptoKit
import CommonCrypto

enum CaptureTranslationError: Error {
    case empty, tooLarge, serviceUnavailable, rateLimited, webChanged, responseTooLarge
    func message(english: Bool) -> String {
        switch self {
        case .empty: return english ? "No text to translate. Return to capture and adjust the region." : "没有可翻译的文字，请返回截图调整范围。"
        case .tooLarge: return english ? "Use no more than 3000 characters / 12288 UTF-8 bytes. Edit the original or capture a smaller region." : "单次最多翻译 3000 字符 / 12288 UTF-8 字节，请编辑原文或缩小截图范围。"
        case .serviceUnavailable: return english ? "Cannot connect to the translation service. Retry or choose another service in Settings." : "暂时无法连接翻译服务，请重试或在设置中切换服务。"
        case .rateLimited: return english ? "The translation service is rate-limiting requests. Please try again later." : "翻译服务请求过于频繁，请稍后重试。"
        case .webChanged: return english ? "The translation service returned an unrecognized response. Retry or choose another service in Settings." : "翻译服务返回了无法识别的数据，请重试或在设置中切换服务。"
        case .responseTooLarge: return english ? "The translation response is too large. Try a smaller selection." : "翻译结果过长，请缩小选区后重试。"
        }
    }
}

private final class TranslationRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Do not forward text or session state to a different host.
        completionHandler(request.url?.scheme == "https" && request.url?.host == task.originalRequest?.url?.host ? request : nil)
    }
}

/// Native adapters for the same public web protocols used by WebTools/translator/providers.js.
/// Each translation has its own ephemeral session; no browser cookies, keys or history are read.
final class CaptureTranslationClient {
    private let configuration: URLSessionConfiguration
    init(configuration: URLSessionConfiguration = .ephemeral) { self.configuration = configuration }

    static func validate(_ text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CaptureTranslationError.empty }
        guard text.count <= 3000, text.utf8.count <= 12288 else { throw CaptureTranslationError.tooLarge }
    }
    static func direction(_ text: String, target: String) -> (from: String, to: String) {
        let scalars = text.unicodeScalars.map(\.value)
        let from = scalars.contains { (0x3040...0x30FF).contains($0) } ? "ja" : scalars.contains { (0xAC00...0xD7AF).contains($0) } ? "ko" : scalars.contains { (0x3400...0x9FFF).contains($0) } ? "zh" : "auto"
        return (from, target == "smart" ? (from == "zh" ? "en" : "zh") : target)
    }
    func translate(_ text: String, provider: String, target: String = "smart") async throws -> String {
        try Self.validate(text); try Task.checkCancellation()
        guard ["youdao", "bing"].contains(provider), ["smart", "zh", "en", "ja", "ko"].contains(target) else { throw CaptureTranslationError.webChanged }
        let direction = Self.direction(text, target: target)
        if direction.from == direction.to { return text }
        let configuration = configuration.copy() as! URLSessionConfiguration
        configuration.timeoutIntervalForRequest = 20; configuration.timeoutIntervalForResource = 45
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData; configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: TranslationRedirects(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let result: String
            if provider == "youdao" { result = try await youdao(text, from: direction.from, to: direction.to, session: session) }
            else { result = try await bing(text, from: direction.from, to: direction.to, session: session) }
            try Task.checkCancellation()
            guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CaptureTranslationError.webChanged }
            guard result.utf8.count <= 12288 else { throw CaptureTranslationError.responseTooLarge }
            return result
        } catch is CancellationError { throw CancellationError() }
        catch let error as CaptureTranslationError { throw error }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw CaptureTranslationError.serviceUnavailable }
    }
    private func request(_ url: String, query: [String: String] = [:], body: [String: String]? = nil, session: URLSession, page: Bool = false) async throws -> Data {
        try Task.checkCancellation()
        var components = URLComponents(string: url)!
        if !query.isEmpty { components.percentEncodedQuery = Self.form(query) }
        var request = URLRequest(url: components.url!)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        if let body { request.httpMethod = "POST"; request.httpBody = Data(Self.form(body).utf8) }
        if !page {
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            if url.contains("youdao.com") {
                request.setValue("https://fanyi.youdao.com/", forHTTPHeaderField: "Referer")
                request.setValue("https://fanyi.youdao.com", forHTTPHeaderField: "Origin")
            } else { request.setValue("https://cn.bing.com/translator", forHTTPHeaderField: "Referer") }
        }
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw CaptureTranslationError.serviceUnavailable }
        if http.statusCode == 429 { throw CaptureTranslationError.rateLimited }
        guard http.statusCode == 200 else { throw CaptureTranslationError.serviceUnavailable }
        let limit = page ? 1_048_576 : 262_144
        guard response.expectedContentLength <= limit else { throw CaptureTranslationError.responseTooLarge }
        var data = Data(); data.reserveCapacity(min(limit, 16384))
        for try await byte in bytes {
            guard data.count < limit else { throw CaptureTranslationError.responseTooLarge }
            data.append(byte)
        }
        try Task.checkCancellation(); return data
    }
    static func form(_ values: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return values.sorted { $0.key < $1.key }.map { $0.key.addingPercentEncoding(withAllowedCharacters: allowed)! + "=" + $0.value.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "&")
    }
    private static func md5(_ value: String) -> Data { Data(Insecure.MD5.hash(data: Data(value.utf8))) }
    private func youdaoParameters(_ key: String) -> [String: String] {
        let time = String(Int64(Date().timeIntervalSince1970 * 1000))
        let sign = Self.md5("client=fanyideskweb&mysticTime=\(time)&product=webfanyi&key=\(key)").map { String(format: "%02x", $0) }.joined()
        return ["client": "fanyideskweb", "product": "webfanyi", "appVersion": "12.0.0", "vendor": "web", "pointParam": "client,mysticTime,product", "keyfrom": "fanyi.web", "mysticTime": time, "sign": sign]
    }
    private func youdao(_ text: String, from: String, to: String, session: URLSession) async throws -> String {
        _ = try await request("https://fanyi.youdao.com/index.html", session: session, page: true)
        // Public website bootstrap value, as in the existing translator; not a cloud API credential.
        var parameters = youdaoParameters("yU5nT5dK3eZ1pI4j"); parameters["keyid"] = "webfanyi-key-getter-2025"
        let data = try await request("https://dict.youdao.com/webtranslate/key", query: parameters, session: session)
        guard let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any], reply["code"] as? Int == 0,
              let keys = reply["data"] as? [String: Any], let secret = keys["secretKey"] as? String,
              let key = keys["aesKey"] as? String, let iv = keys["aesIv"] as? String else { throw CaptureTranslationError.webChanged }
        var body = youdaoParameters(secret)
        body.merge(["keyid": "webfanyi", "i": text, "from": from == "zh" ? "zh-CHS" : from, "to": to == "zh" ? "zh-CHS" : to, "dictResult": "false"]) { _, new in new }
        let encrypted = try await request("https://dict.youdao.com/webtranslate", body: body, session: session)
        let decoded = try Self.decryptYoudao(encrypted, key: key, iv: iv)
        guard let value = try? JSONSerialization.jsonObject(with: decoded) as? [String: Any], value["code"] as? Int == 0,
              let groups = value["translateResult"] as? [[[String: Any]]] else { throw CaptureTranslationError.webChanged }
        return try groups.map { group in try group.map { part in
            guard let text = part["tgt"] as? String else { throw CaptureTranslationError.webChanged }; return text
        }.joined() }.joined(separator: "\n")
    }
    static func decryptYoudao(_ data: Data, key: String, iv: String) throws -> Data {
        guard var base64 = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else { throw CaptureTranslationError.webChanged }
        base64 = base64.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let cipher = Data(base64Encoded: base64) else { throw CaptureTranslationError.webChanged }
        let key = md5(key), iv = md5(iv), capacity = cipher.count + kCCBlockSizeAES128
        var output = Data(count: capacity), length = 0
        let status = output.withUnsafeMutableBytes { dest in cipher.withUnsafeBytes { input in key.withUnsafeBytes { key in iv.withUnsafeBytes { iv in
            CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding), key.baseAddress, kCCKeySizeAES128, iv.baseAddress, input.baseAddress, cipher.count, dest.baseAddress, capacity, &length)
        } } } }
        guard status == kCCSuccess else { throw CaptureTranslationError.webChanged }
        output.count = length; return output
    }
    private func bing(_ text: String, from: String, to: String, session: URLSession) async throws -> String {
        let page = try await request("https://cn.bing.com/translator", session: session, page: true)
        guard let html = String(data: page, encoding: .utf8) else { throw CaptureTranslationError.webChanged }
        let tokens = try Self.bingTokens(html)
        let data = try await request("https://cn.bing.com/ttranslatev3", query: ["isVertical": "1", "IG": tokens.ig, "IID": tokens.iid],
                                     body: ["text": text, "fromLang": from == "auto" ? "auto-detect" : from == "zh" ? "zh-Hans" : from,
                                            "to": to == "zh" ? "zh-Hans" : to, "token": tokens.token, "key": tokens.key, "tryFetchingGenderDebiasedTranslations": "true"], session: session)
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
              let translations = rows.first?["translations"] as? [[String: Any]], let text = translations.first?["text"] as? String else { throw CaptureTranslationError.webChanged }
        return text
    }
    static func bingTokens(_ html: String) throws -> (ig: String, iid: String, key: String, token: String) {
        func match(_ pattern: String) -> String? {
            guard let regex = try? NSRegularExpression(pattern: pattern), let result = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
                  let range = Range(result.range(at: 1), in: html) else { return nil }; return String(html[range])
        }
        guard let ig = match(#"\bIG:\s*"([^"]+)""#), let iid = match(#"data-iid\s*=\s*"(translator\.[^"]+)""#),
              let raw = match(#"params_AbusePreventionHelper\s*=\s*(\[[^\]]+\])"#), let data = raw.data(using: .utf8),
              let tokens = try? JSONSerialization.jsonObject(with: data) as? [Any], tokens.count >= 2,
              let key = tokens[0] as? NSNumber, let token = tokens[1] as? String else { throw CaptureTranslationError.webChanged }
        return (ig, iid, key.stringValue, token)
    }
}
