import Foundation
import Combine
import OSTCore

@MainActor
final class ModelDownloaderClient: ObservableObject {
    @Published var statusByModelID: [String: ModelDownloadStatus] = [:]
    @Published var errorByModelID: [String: String] = [:]

    private let makeConnection: () -> NSXPCConnection
    private var currentConnection: NSXPCConnection?
    private var pollingTasks: [String: Task<Void, Never>] = [:]

    init(makeConnection: @escaping () -> NSXPCConnection = {
        NSXPCConnection(serviceName: "com.reserve.OST.ModelDownloader")
    }) {
        self.makeConnection = makeConnection
    }

    isolated deinit {
        currentConnection?.invalidate()
        pollingTasks.values.forEach { $0.cancel() }
    }

    func install(_ descriptor: ModelDescriptor) {
        errorByModelID[descriptor.id] = nil
        guard let proxy = proxy(modelID: descriptor.id) else {
            errorByModelID[descriptor.id] = "The model download service is unavailable."
            return
        }
        proxy.installModel(
            descriptor.id as NSString,
            revision: descriptor.revision as NSString,
            allowedFiles: descriptor.files.map { $0.path as NSString }
        ) { @Sendable [weak self] requestID, error in
            Task { @MainActor in
                self?.handleStartReply(descriptor, requestID: requestID, error: error)
            }
        }
    }

    func resume(_ descriptor: ModelDescriptor) {
        errorByModelID[descriptor.id] = nil
        guard let proxy = proxy(modelID: descriptor.id) else {
            errorByModelID[descriptor.id] = "The model download service is unavailable."
            return
        }
        proxy.resumeModel(
            descriptor.id as NSString,
            revision: descriptor.revision as NSString,
            allowedFiles: descriptor.files.map { $0.path as NSString }
        ) { @Sendable [weak self] requestID, error in
            Task { @MainActor in
                self?.handleStartReply(descriptor, requestID: requestID, error: error)
            }
        }
    }

    func cancel(_ descriptor: ModelDescriptor) {
        guard let requestID = statusByModelID[descriptor.id]?.requestID,
              let proxy = proxy(modelID: descriptor.id) else { return }
        errorByModelID[descriptor.id] = nil
        proxy.cancelInstall(requestID as NSUUID) { @Sendable [weak self] error in
            Task { @MainActor in
                if error != nil {
                    self?.errorByModelID[descriptor.id] = "The model download could not be cancelled."
                }
            }
        }
    }

    func delete(_ descriptor: ModelDescriptor) {
        guard let proxy = proxy(modelID: descriptor.id) else { return }
        errorByModelID[descriptor.id] = nil
        proxy.deleteModel(
            descriptor.id as NSString,
            revision: descriptor.revision as NSString
        ) { @Sendable [weak self] error in
            Task { @MainActor in
                if error != nil {
                    self?.errorByModelID[descriptor.id] = "The downloaded model could not be deleted."
                } else {
                    self?.pollingTasks.removeValue(forKey: descriptor.id)?.cancel()
                    self?.errorByModelID[descriptor.id] = nil
                    self?.statusByModelID[descriptor.id] = nil
                }
            }
        }
    }

    private func poll(descriptor: ModelDescriptor, requestID: UUID) {
        pollingTasks[descriptor.id]?.cancel()
        pollingTasks[descriptor.id] = Task { [weak self] in
            while !Task.isCancelled {
                let (stream, reply) = AsyncStream<ModelDownloadStatus>.makeStream(bufferingPolicy: .bufferingNewest(1))
                guard let proxy = self?.proxy(modelID: descriptor.id, onError: { reply.finish() }) else { return }
                proxy.installationStatus(requestID as NSUUID) { @Sendable data, error in
                    if error == nil, let data, let status = try? ModelDownloadStatus.decode(data as Data) {
                        reply.yield(status)
                    }
                    reply.finish()
                }
                var iterator = stream.makeAsyncIterator()
                let status = await iterator.next()
                guard !Task.isCancelled else { return }
                guard let status, status.requestID == requestID,
                      status.modelID == descriptor.id, status.revision == descriptor.revision,
                      status.totalBytes == descriptor.downloadBytes,
                      (0...descriptor.downloadBytes).contains(status.completedBytes) else {
                    self?.errorByModelID[descriptor.id] = "The model download service is unavailable."
                    self?.statusByModelID[descriptor.id] = nil
                    return
                }
                self?.statusByModelID[descriptor.id] = status
                if [.completed, .cancelled, .failed].contains(status.phase) { return }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func handleStartReply(
        _ descriptor: ModelDescriptor,
        requestID: NSUUID?,
        error: NSError?
    ) {
        guard error == nil, let requestID else {
            errorByModelID[descriptor.id] = "The model download could not be started."
            return
        }
        poll(descriptor: descriptor, requestID: requestID as UUID)
    }

    private nonisolated func configure(_ connection: NSXPCConnection) {
        connection.remoteObjectInterface = NSXPCInterface(with: ModelDownloaderXPCProtocol.self)
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        let id = ObjectIdentifier(connection)
        connection.invalidationHandler = { @Sendable [weak self] in
            Task { @MainActor in
                guard let current = self?.currentConnection, ObjectIdentifier(current) == id else { return }
                self?.currentConnection = nil
            }
        }
    }

    private func proxy(modelID: String, onError: (@Sendable () -> Void)? = nil) -> ModelDownloaderXPCProtocol? {
        let connection: NSXPCConnection
        if let existing = currentConnection {
            connection = existing
        } else {
            connection = makeConnection()
            configure(connection)
            connection.resume()
            currentConnection = connection
        }
        return connection.remoteObjectProxyWithErrorHandler { @Sendable [weak self] _ in
            if let onError {
                onError()
                return
            }
            Task { @MainActor in self?.errorByModelID[modelID] = "The model download service is unavailable." }
        } as? ModelDownloaderXPCProtocol
    }
}
