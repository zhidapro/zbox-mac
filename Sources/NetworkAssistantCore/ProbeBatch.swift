import Foundation

/// Keep a bounded number of requests in flight, even when the user selects the entire catalog.
public enum ProbeBatch {
    public static let parallelism = 6
    public typealias Probe = @Sendable (ProbeJob) async throws -> ProbeResult

    public static func run(_ jobs: [ProbeJob], probe: @escaping Probe,
                           onResult: @MainActor (String, ProbeResult) -> Void) async {
        await withTaskGroup(of: (String, ProbeResult).self) { group in
            var pending = jobs.makeIterator()
            func schedule(_ job: ProbeJob) {
                group.addTask {
                    do {
                        try Task.checkCancellation()
                        return (job.id, try await probe(job))
                    } catch {
                        return (job.id, ProbeResult(error: "failed"))
                    }
                }
            }
            for _ in 0..<min(parallelism, jobs.count) {
                if let next = pending.next() { schedule(next) }
            }
            for await (id, result) in group {
                guard !Task.isCancelled else { group.cancelAll(); break }
                await onResult(id, result)
                if !Task.isCancelled, let next = pending.next() { schedule(next) }
            }
        }
    }
}
