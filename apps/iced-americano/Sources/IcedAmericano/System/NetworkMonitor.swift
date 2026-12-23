import AppKit
import Foundation
import Network

final class NetworkMonitor: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.icedamericano.netmon", qos: .utility)
    private var lastSignature: String = ""
    private var debounceWork: DispatchWorkItem?
    private var wakeObserver: NSObjectProtocol?
    private var onChange: (@Sendable () -> Void)?
    private var isStopped = false

    func start(onChange: @escaping @Sendable () -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = false
            self.onChange = onChange

            self.monitor.pathUpdateHandler = { [weak self] path in
                guard let self, !self.isStopped else { return }
                let ifaces = path.availableInterfaces.map { "\($0.name):\($0.type)" }.joined(separator: ",")
                let sig = "\(path.status)|\(ifaces)"
                if self.lastSignature.isEmpty {
                    self.lastSignature = sig
                    return
                }
                guard sig != self.lastSignature, path.status == .satisfied else { return }
                self.lastSignature = sig
                self.scheduleNotifyOnQueue()
            }
            self.monitor.start(queue: self.queue)

            let observer = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: nil
            ) { [weak self] _ in
                self?.queue.async { [weak self] in
                    self?.scheduleNotifyOnQueue()
                }
            }
            self.wakeObserver = observer
        }
    }

    private func scheduleNotifyOnQueue() {
        guard !isStopped else { return }
        debounceWork?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            self.onChange?()
        }
        debounceWork = item
        queue.asyncAfter(deadline: .now() + 0.7, execute: item)
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            self.debounceWork?.cancel()
            self.debounceWork = nil
            self.onChange = nil
            self.monitor.cancel()
            if let wakeObserver = self.wakeObserver {
                NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
                self.wakeObserver = nil
            }
        }
    }
}
