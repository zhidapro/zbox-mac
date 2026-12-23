import Foundation
import ToolboxCore

extension PluginPackage {
    /// The Swift Codable model is also the list of permitted v3 fields, including nested settings
    /// and arbitrary keyed translations. Legacy files keep the previous permissive decoding.
    public static func decodeManifest(_ data: Data) throws -> Manifest {
        guard data.count <= 65_536 else {
            throw WebValidationError("too_large", "manifest.json", "清单不能超过 64 KiB。")
        }
        do {
            let manifest = try JSONDecoder().decode(Manifest.self, from: data)
            guard manifest.schemaVersion == 3 else { return manifest }
            try checkKeys(data)
            let original = try JSONSerialization.jsonObject(with: data)
            let recognized = try JSONSerialization.jsonObject(with: JSONEncoder().encode(manifest))
            try checkFields(original, recognized, path: "")
            return manifest
        } catch let error as DecodingError {
            let path: [CodingKey]
            switch error {
            case .keyNotFound(let key, let context): path = context.codingPath + [key]
            case .typeMismatch(_, let context), .dataCorrupted(let context), .valueNotFound(_, let context):
                path = context.codingPath
            @unknown default: path = []
            }
            throw WebValidationError("invalid_manifest", path.isEmpty ? "manifest.json" : path.map(\.stringValue).joined(separator: "."),
                                     "请检查 JSON 语法、字段类型和必填项。")
        }
    }

    private static func checkFields(_ source: Any, _ model: Any, path: String) throws {
        if let values = source as? [String: Any], let fields = model as? [String: Any] {
            for (key, value) in values {
                let child = path.isEmpty ? key : path + "." + key
                guard let known = fields[key] else {
                    throw WebValidationError("unknown_field", child, "移除未支持或值为 null 的字段。")
                }
                try checkFields(value, known, path: child)
            }
        } else if let values = source as? [Any], let fields = model as? [Any] {
            for (index, pair) in zip(values, fields).enumerated() {
                try checkFields(pair.0, pair.1, path: "\(path)[\(index)]")
            }
        }
    }

    /// JSONDecoder accepts duplicate object keys. Inspect the original UTF-8 token stream before
    /// trusting any v3 field. Decode key strings with JSONDecoder to normalize escaped spellings.
    private static func checkKeys(_ data: Data) throws {
        let json = [UInt8](data)
        let invalid = WebValidationError("invalid_manifest", "manifest.json", "请使用严格的 UTF-8 JSON。")
        guard !json.contains(0), String(data: data, encoding: .utf8) != nil else { throw invalid }
        let space: Set<UInt8> = [9, 10, 13, 32]
        var scopes = [Set<String>]()
        var i = 0
        while i < json.count {
            switch json[i] {
            case 123: scopes.append([]) // {
            case 125: guard scopes.popLast() != nil else { throw invalid }
            case 44: // No trailing commas.
                i += 1
                while i < json.count && space.contains(json[i]) { i += 1 }
                guard i < json.count && json[i] != 125 && json[i] != 93 else { throw invalid }
                continue
            case 34:
                let start = i
                i += 1
                while i < json.count && json[i] != 34 { i += json[i] == 92 ? 2 : 1 }
                guard i < json.count else { throw invalid }
                let end = i
                i += 1
                while i < json.count && space.contains(json[i]) { i += 1 }
                if i < json.count && json[i] == 58 {
                    let name = try JSONDecoder().decode(String.self, from: Data(json[start...end]))
                    guard !scopes.isEmpty, scopes[scopes.count - 1].insert(name).inserted else {
                        throw WebValidationError("duplicate_key", name, "请移除同一对象中的重复 JSON 键。")
                    }
                }
                continue
            default: break
            }
            i += 1
        }
    }
}
