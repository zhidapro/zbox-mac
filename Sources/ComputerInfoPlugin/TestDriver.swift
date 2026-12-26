#if DEBUG
import AppKit
import ToolboxCore
import ToolboxUI
import WebKit

extension Snapshot {
    static func testSnapshot() -> Snapshot? {
        let env = ProcessInfo.processInfo.environment
        guard env["TOOLBOX_TESTING"] == "1", let path = env["TOOLBOX_COMPUTER_FIXTURE"] else { return nil }
        // Missing or invalid fixtures must never fall back to the user's real device.
        return (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: URL(fileURLWithPath: path))))
            ?? Snapshot(hardware: nil, storage: nil, network: nil)
    }
}

extension ComputerInfoApp {
    func handleTest(_ message: Message) -> Bool {
        guard ProcessInfo.processInfo.environment["TOOLBOX_TESTING"] == "1", let web, let window else { return false }
        switch message.action {
        case "computer.evaluate":
            web.evaluateJavaScript(message.values["script"] ?? "null") { [weak self] result, error in
                self?.connection.reply(message, error == nil ? "evaluated" : "error",
                                       ["result": result.map(String.init(describing:)) ?? "null"])
            }
        case "computer.copied":
            connection.reply(message, "copied", ["text": testPasteboard.string(forType: .string) ?? ""])
        case "computer.snapshot":
            guard let path = message.values["path"], ProcessInfo.processInfo.environment["TOOLBOX_COMPUTER_FIXTURE"] != nil else { return false }
            web.takeSnapshot(with: nil) { [weak self] image, _ in
                guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      (try? writePNG(cg, to: URL(fileURLWithPath: path))) != nil else {
                    self?.connection.reply(message, "error"); return
                }
                self?.connection.reply(message, "exported")
            }
        case "computer.close":
            connection.reply(message)
            window.performClose(nil)
        default: return false
        }
        return true
    }
}
#endif
