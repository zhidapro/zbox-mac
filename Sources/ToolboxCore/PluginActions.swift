import Foundation

/// The UI and a future CLI share these declarations and the same request/reply IDs.
/// Wire v1 values are UTF-8 strings; large files are passed by managed file reference.
public struct PluginParameter: Codable {
    public var description: String
    public var required: Bool
    public init(description: String, required: Bool = false) {
        self.description = description; self.required = required
    }
}

public struct PluginAction: Codable {
    public var id: String
    public var title: String
    public var input: [String: PluginParameter]
    public var output: [String: String]
    public var requiresUI: Bool
    public var agentCallable: Bool
    public init(id: String, title: String, input: [String: PluginParameter] = [:], output: [String: String] = [:], requiresUI: Bool = true, agentCallable: Bool = false) {
        self.id = id; self.title = title; self.input = input; self.output = output
        self.requiresUI = requiresUI; self.agentCallable = agentCallable
    }
}

public struct PluginInvocation: Codable {
    public var protocolVersion: Int = 1
    public var requestID: String
    public var pluginID: String
    public var action: String
    public var arguments: [String: String]
    public init(pluginID: String, action: String, arguments: [String: String] = [:], requestID: String = UUID().uuidString) {
        self.requestID = requestID; self.pluginID = pluginID; self.action = action; self.arguments = arguments
    }
    public func validate(manifest: Manifest, forAgent: Bool) throws {
        guard protocolVersion == 1, pluginID == manifest.id, !requestID.isEmpty, requestID.utf8.count <= 128,
              let declaration = manifest.declaredActions.first(where: { $0.id == action }),
              !forAgent || declaration.agentCallable else { throw WireError.invalid }
        guard Set(arguments.keys).isSubset(of: Set(declaration.input.keys)),
              declaration.input.allSatisfy({ !$0.value.required || arguments[$0.key] != nil }),
              try JSONEncoder().encode(self).count < MessageDecoder.limit - 1024 else { throw WireError.invalid }
    }
}

extension Manifest {
    public var declaredActions: [PluginAction] { actions ?? [PluginAction(id: "open", title: "打开")] }
}

public struct PluginActionResult: Codable {
    public var protocolVersion = 1
    public var requestID: String
    public var pluginID: String
    public var action: String
    public var ok: Bool
    public var values: [String: String]
    public var code: String?
    public var message: String?
    public init(request: PluginInvocation, values: [String: String] = [:], code: String? = nil, message: String? = nil) {
        requestID = request.requestID; pluginID = request.pluginID; action = request.action
        self.values = values; self.code = code; self.message = message; ok = code == nil
    }
}
