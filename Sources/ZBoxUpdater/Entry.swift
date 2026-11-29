import Foundation
import Darwin

// This helper is copied outside the app bundle before replacement. No shell interpolation.
let args = CommandLine.arguments
if args.count != 6 { exit(2) }
let pid = pid_t(args[1]) ?? 0
let target = URL(fileURLWithPath: args[2]), candidate = URL(fileURLWithPath: args[3])
let stage = URL(fileURLWithPath: args[4]), result = URL(fileURLWithPath: args[5])
let backup = stage.appendingPathComponent("previous.app")
let fm = FileManager.default
func report(_ message: String) { try? Data(message.utf8).write(to: result, options: .atomic) }
func launch() throws {
    let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = ["-n", target.path]; try process.run(); process.waitUntilExit()
    if process.terminationStatus != 0 { throw NSError(domain: "zBox.Update", code: Int(process.terminationStatus)) }
}
// Refuse to replace a live app if closing/recording shutdown stalls.
for _ in 0..<1200 {
    if kill(pid, 0) != 0 { break }
    usleep(100_000)
}
if pid <= 1 || kill(pid, 0) == 0 { report("升级已取消：应用未能退出。 / App did not exit."); exit(1) }
var movedOld = false, movedNew = false
 do {
    try fm.moveItem(at: target, to: backup); movedOld = true
    try fm.moveItem(at: candidate, to: target); movedNew = true
    try launch()
    try? fm.removeItem(at: stage)
} catch {
    if movedNew { try? fm.removeItem(at: target) }
    if movedOld { try? fm.moveItem(at: backup, to: target) }
    report("升级失败，已尝试恢复原版本：\(error.localizedDescription) / Update failed; previous version restored where possible.")
    try? launch()
    // Keep the backup/staging directory if recovery itself failed.
    exit(1)
}
