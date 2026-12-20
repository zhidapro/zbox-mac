#if DEBUG
import AppKit
import WebKit
import ToolboxUI
import ToolboxCore
import NetworkAssistantCore

extension NetworkAssistantApp {
    // Inherited development IPC only. If a fixture is specified, never fall through to real requests.
    func testProbe() -> ProbeBatch.Probe? {
        let env = ProcessInfo.processInfo.environment
        guard env["TOOLBOX_TESTING"] == "1", let path = env["TOOLBOX_NETWORK_FIXTURE"] else { return nil }
        let samples = (try? JSONDecoder().decode([String: ProbeResult].self, from: Data(contentsOf: URL(fileURLWithPath: path)))) ?? [:]
        return { job in
            try await Task.sleep(nanoseconds: 80_000_000)
            return samples[job.id] ?? ProbeResult(error: "failed")
        }
    }

    func handleTest(_ message: Message) -> Bool {
        guard ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let web, let window else { return false }
        switch message.action {
        case "network.evaluate":
            web.evaluateJavaScript(message.values["script"] ?? "null") { [weak self] result, error in
                self?.connection.reply(message, error == nil ? "evaluated" : "error",
                                       ["result": result.map(String.init(describing:)) ?? "null"])
            }
        case "network.snapshot":
            guard let path = message.values["path"] else { return false }
            web.takeSnapshot(with: nil) { [weak self] image, _ in
                guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      (try? writePNG(cg, to: URL(fileURLWithPath: path))) != nil else {
                    self?.connection.reply(message, "error"); return
                }
                self?.connection.reply(message, "exported")
            }
        case "network.close":
            connection.reply(message)
            window.performClose(nil)
        default: return false
        }
        return true
    }
}
#endif
