import Foundation
import UIKit
import Observation

// Pace the aggregate foreground traffic, including short files across task boundaries.
nonisolated struct DownloadPacer {
    var deadline: TimeInterval = 0
    mutating func delay(bytes: Int64, limitKB: Int, now: TimeInterval) -> TimeInterval {
        guard limitKB > 0 else { deadline = 0; return 0 }
        deadline = max(deadline, now) + Double(bytes) / (Double(limitKB) * 1000)
        return max(0, deadline - now)
    }
}

@MainActor @Observable
private final class TransferMeter {
    var rate: Int64 = 0
    var count = 0
}

/// The request UUID is persisted before resume(), so delegate events can be
/// matched to the same database entry after a system relaunch.
@MainActor
final class DownloadTransferClient: NSObject, @preconcurrency URLSessionDownloadDelegate {
    static let identifier = (Bundle.main.bundleIdentifier ?? "MeloX") + ".song-downloads"
    static let shared = DownloadTransferClient()
    private var backgroundCompletion: (() -> Void)?
    private let configuration: URLSessionConfiguration
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)
    private var running: [UUID: URLSessionTask] = [:]
    private var order: [UUID] = []
    private var parallelLimit = 3
    private var speedLimitKB = 0
    private var pacer = DownloadPacer()
    private var wake: Task<Void, Never>?
    private var tick: Task<Void, Never>?
    private var intervalBytes: Int64 = 0
    private var lastSample = 0.0
    private let meter = TransferMeter()
    var bytesPerSecond: Int64 { meter.rate }
    var runningCount: Int { meter.count }
    weak var store: DownloadStore?

    init(configuration: URLSessionConfiguration? = nil) {
        let config = configuration ?? .background(withIdentifier: Self.identifier)
        config.httpMaximumConnectionsPerHost = 8
        self.configuration = config
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(leavingForeground),
            name: UIApplication.didEnterBackgroundNotification, object: nil)
    }

    @objc private func leavingForeground() {
        // Never leave a throttled background session waiting on a suspended app timer.
        wake?.cancel()
        wake = nil
        pacer = DownloadPacer()
        balance()
    }

    func setParallelLimit(_ limit: Int) {
        parallelLimit = limit
        balance()
    }

    func setSpeedLimit(_ limit: Int) {
        speedLimitKB = limit
        leavingForeground()
    }

    private func balance() {
        let count = min(parallelLimit, order.count)
        if meter.count != count { meter.count = count }
        for (index, id) in order.enumerated() {
            guard let task = running[id] else { continue }
            let admitted = index < count
            store?.markStarted(id, admitted)
            if admitted && wake == nil {
                if task.state == .suspended { task.resume() }
            } else if task.state == .running {
                task.suspend()
            }
        }
        if !order.isEmpty && tick == nil {
            lastSample = ProcessInfo.processInfo.systemUptime
            tick = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self else { return }
                    if order.isEmpty && intervalBytes == 0 {
                        meter.rate = 0
                        tick = nil
                        return
                    }
                    let now = ProcessInfo.processInfo.systemUptime
                    meter.rate = Int64(Double(intervalBytes) / max(0.1, now - lastSample))
                    intervalBytes = 0
                    lastSample = now
                }
            }
        }
    }

    private func account(_ bytes: Int64) {
        intervalBytes += max(0, bytes)
        guard speedLimitKB > 0, UIApplication.shared.applicationState != .background else { return }
        let delay = pacer.delay(bytes: max(0, bytes), limitKB: speedLimitKB,
                                now: ProcessInfo.processInfo.systemUptime)
        guard delay >= 0.12, wake == nil else { return }
        wake = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            wake = nil
            let remaining = pacer.deadline - ProcessInfo.processInfo.systemUptime
            if remaining >= 0.12 { account(0) } else { balance() }
        }
        balance()
    }

    private func detach(_ id: UUID) {
        guard running.removeValue(forKey: id) != nil else { return }
        order.removeAll { $0 == id }
        balance()
    }

    func handleEvents(completion: @escaping () -> Void) {
        backgroundCompletion = completion
        _ = session
    }

    func reconnect() async -> Set<UUID> {
        for task in await session.allTasks {
            guard let description = task.taskDescription, let id = UUID(uuidString: description),
                  store?.isPending(id) == true else {
                task.cancel()
                continue
            }
            running[id] = task
            store?.updateProgress(id: id, received: task.countOfBytesReceived, expected: task.countOfBytesExpectedToReceive)
            if !order.contains(id) { order.append(id) }
        }
        balance()
        return Set(running.keys)
    }

    func start(id: UUID, url: URL) {
        let task = session.downloadTask(with: url)
        task.taskDescription = id.uuidString
        running[id] = task
        order.append(id)
        balance()
    }

    func cancel(id: UUID) {
        running[id]?.cancel()
        detach(id)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        guard running[id]?.taskIdentifier == downloadTask.taskIdentifier else { return }
        account(bytesWritten)
        store?.updateProgress(id: id, received: totalBytesWritten, expected: totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        if let current = running[id], current.taskIdentifier != downloadTask.taskIdentifier { return }
        detach(id)
        store?.finish(id: id, file: location, response: downloadTask.response)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        if let current = running[id], current.taskIdentifier != task.taskIdentifier { return }
        detach(id)
        if let error { store?.fail(id: id, error: error) }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        let completion = backgroundCompletion
        backgroundCompletion = nil
        completion?()
    }
}
