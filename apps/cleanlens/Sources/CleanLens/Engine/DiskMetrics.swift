import Foundation

enum DiskMetrics {
    static func currentDiskStatus() -> DiskStatus {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey
        ]

        guard let values = try? rootURL.resourceValues(forKeys: keys) else {
            return .empty
        }

        let total = Int64(values.volumeTotalCapacity ?? 0)
        let rawFree = Int64(values.volumeAvailableCapacity ?? 0)
        let importantAvail = values.volumeAvailableCapacityForImportantUsage ?? rawFree
        let purgeable = max(0, importantAvail - rawFree)
        let used = max(0, total - rawFree)
        let name = values.volumeName ?? "Macintosh HD"

        return DiskStatus(
            totalBytes: max(1, total),
            availableImportantBytes: max(0, importantAvail),
            rawFreeBytes: max(0, rawFree),
            purgeableBytes: purgeable,
            usedBytes: used,
            volumeName: name
        )
    }

    static func hasFullDiskAccess() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probes = [
            home.appendingPathComponent(".Trash"),
            home.appendingPathComponent("Library/Safari")
        ]
        for url in probes where FileManager.default.fileExists(atPath: url.path) {
            if (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil {
                return true
            }
            return false
        }
        return true
    }

    /// Runs `tmutil listlocalsnapshots /` with asynchronous pipe draining + strict timeout
    /// so it can NEVER deadlock on >64KB stdout buffers or hang a scan.
    static func listLocalTimeMachineSnapshots(timeoutSeconds: Double = 4.0) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tmutil")
        process.arguments = ["listlocalsnapshots", "/"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let exitSem = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exitSem.signal() }

        do {
            try process.run()
        } catch {
            return []
        }

        // Drain stdout concurrently on a background queue to prevent pipe-buffer deadlock!
        final class OutputBox: @unchecked Sendable {
            var data = Data()
        }
        let box = OutputBox()
        let readDone = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            box.data = pipe.fileHandleForReading.readDataToEndOfFile()
            readDone.signal()
        }

        if exitSem.wait(timeout: .now() + timeoutSeconds) == .timedOut {
            process.terminate()
            _ = readDone.wait(timeout: .now() + 0.3)
            return []
        }

        _ = readDone.wait(timeout: .now() + 1.0)
        guard let output = String(data: box.data, encoding: .utf8) else { return [] }
        return output
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.contains("com.apple.TimeMachine.") }
    }
}
