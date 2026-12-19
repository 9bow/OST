import Foundation
import OSTCore
@testable import OST
import XCTest

@MainActor
final class ModelDownloaderClientTests: XCTestCase {
    private let model = try! ModelCatalog.bundled().models[0]

    private func waitUntil(
        file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for the downloader reply", file: file, line: line)
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func testDownloadReportsProgressThenCompletes() async throws {
        let client = DownloadService(model).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        XCTAssertEqual(client.statusByModelID[model.id]?.completedBytes, 1)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .completed }
        XCTAssertEqual(client.statusByModelID[model.id]?.completedBytes, model.downloadBytes)
        XCTAssertNil(client.errorByModelID[model.id])
    }

    func testCancelResumeAndDelete() async throws {
        let client = DownloadService(model, .waitForCancel).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        client.cancel(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .cancelled }
        let cancelled = client.statusByModelID[model.id]?.requestID
        client.resume(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .completed }
        XCTAssertNotEqual(client.statusByModelID[model.id]?.requestID, cancelled)
        client.delete(model)
        try await waitUntil { client.statusByModelID[model.id] == nil }
        XCTAssertNil(client.errorByModelID[model.id])
    }

    func testRejectedInstallDoesNotStartPolling() async throws {
        let client = DownloadService(model, .rejectInstall).client()
        client.install(model)
        try await waitUntil { client.errorByModelID[model.id] != nil }
        XCTAssertEqual(client.errorByModelID[model.id], "The model download could not be started.")
        XCTAssertNil(client.statusByModelID[model.id])
    }

    func testCancelRetryClearsPreviousError() async throws {
        let client = DownloadService(model, .rejectFirstCancel).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        client.cancel(model)
        try await waitUntil { client.errorByModelID[model.id] != nil }
        XCTAssertEqual(client.statusByModelID[model.id]?.phase, .downloading)
        client.cancel(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .cancelled }
        XCTAssertNil(client.errorByModelID[model.id])
    }

    func testDeleteRetryClearsPreviousError() async throws {
        let client = DownloadService(model, .rejectFirstDelete).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .completed }
        client.delete(model)
        try await waitUntil { client.errorByModelID[model.id] != nil }
        XCTAssertEqual(client.statusByModelID[model.id]?.phase, .completed)
        client.delete(model)
        try await waitUntil { client.statusByModelID[model.id] == nil }
        XCTAssertNil(client.errorByModelID[model.id])
    }

    func testMalformedStatusClearsProgress() async throws {
        let client = DownloadService(model, .malformedStatus).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        try await waitUntil { client.statusByModelID[model.id] == nil }
        XCTAssertEqual(client.errorByModelID[model.id], "The model download service is unavailable.")
    }

    func testStatusForAnotherRequestIsRejected() async throws {
        let client = DownloadService(model, .wrongRequest).client()
        client.install(model)
        try await waitUntil { client.errorByModelID[model.id] != nil || client.statusByModelID[model.id] != nil }
        XCTAssertNil(client.statusByModelID[model.id])
        XCTAssertNotNil(client.errorByModelID[model.id])
    }

    func testDeletingBeforeTheLastPollDoesNotRestoreTheStatus() async throws {
        let client = DownloadService(model).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        client.delete(model)
        try await waitUntil { client.statusByModelID[model.id] == nil }
        try await Task.sleep(for: .milliseconds(750))
        XCTAssertNil(client.statusByModelID[model.id])
        XCTAssertNil(client.errorByModelID[model.id])
    }

    func testDisconnectionDuringPollingClearsProgress() async throws {
        let client = DownloadService(model, .disconnect).client()
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .downloading }
        try await waitUntil { client.statusByModelID[model.id] == nil }
        XCTAssertEqual(client.errorByModelID[model.id], "The model download service is unavailable.")
    }

    func testUnavailableServiceThenRetry() async throws {
        let service = DownloadService(model)
        var firstAttempt = true
        let client = ModelDownloaderClient {
            if firstAttempt {
                firstAttempt = false
                return NSXPCConnection(serviceName: "com.reserve.OST.MissingDownloader")
            }
            return NSXPCConnection(listenerEndpoint: service.listener.endpoint)
        }
        client.install(model)
        try await waitUntil { client.errorByModelID[model.id] != nil }
        XCTAssertEqual(client.errorByModelID[model.id], "The model download service is unavailable.")
        XCTAssertNil(client.statusByModelID[model.id])
        client.install(model)
        try await waitUntil { client.statusByModelID[model.id]?.phase == .completed }
        XCTAssertNil(client.errorByModelID[model.id])
    }
}

// Use real XPC reply queues without downloading model files or touching the app group.
private final class DownloadService: NSObject, NSXPCListenerDelegate, ModelDownloaderXPCProtocol {
    enum Scenario {
        case success, waitForCancel, rejectInstall, malformedStatus, disconnect
        case rejectFirstCancel, rejectFirstDelete, wrongRequest
    }

    let listener = NSXPCListener.anonymous()
    private var scenario: Scenario
    private var status: ModelDownloadStatus

    init(_ model: ModelDescriptor, _ scenario: Scenario = .success) {
        self.scenario = scenario
        status = ModelDownloadStatus(
            requestID: UUID(), modelID: model.id, revision: model.revision,
            phase: .downloading, completedBytes: 1, totalBytes: model.downloadBytes
        )
        super.init()
        listener.delegate = self
        listener.resume()
    }

    deinit { listener.invalidate() }

    @MainActor
    func client() -> ModelDownloaderClient {
        ModelDownloaderClient { NSXPCConnection(listenerEndpoint: self.listener.endpoint) }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: ModelDownloaderXPCProtocol.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func installModel(
        _ modelID: NSString, revision: NSString, allowedFiles: [NSString],
        withReply reply: @escaping @Sendable (NSUUID?, NSError?) -> Void
    ) {
        if scenario == .rejectInstall {
            reply(nil, NSError(domain: "OSTTests", code: 1))
        } else {
            reply(status.requestID as NSUUID, nil)
        }
    }

    func installationStatus(_ requestID: NSUUID, withReply reply: @escaping @Sendable (NSData?, NSError?) -> Void) {
        XCTAssertEqual(requestID as UUID, status.requestID)
        if scenario == .wrongRequest {
            let other = ModelDownloadStatus(
                requestID: UUID(), modelID: status.modelID, revision: status.revision,
                phase: .completed, completedBytes: status.totalBytes, totalBytes: status.totalBytes
            )
            reply(try! other.encoded(), nil)
            return
        }
        if status.phase == .completed {
            switch scenario {
            case .malformedStatus:
                reply(Data("invalid".utf8) as NSData, nil)
                return
            case .disconnect:
                NSXPCConnection.current()?.invalidate()
                return
            default: break
            }
        }
        reply(try! status.encoded(), nil)
        if scenario != .waitForCancel && scenario != .rejectFirstCancel {
            status.phase = .completed
            status.completedBytes = status.totalBytes
        }
    }

    func cancelInstall(_ requestID: NSUUID, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        XCTAssertEqual(requestID as UUID, status.requestID)
        if scenario == .rejectFirstCancel {
            scenario = .waitForCancel
            reply(NSError(domain: "OSTTests", code: 2))
            return
        }
        status.phase = .cancelled
        reply(nil)
    }

    func resumeModel(
        _ modelID: NSString, revision: NSString, allowedFiles: [NSString],
        withReply reply: @escaping @Sendable (NSUUID?, NSError?) -> Void
    ) {
        status = ModelDownloadStatus(
            requestID: UUID(), modelID: status.modelID, revision: status.revision,
            phase: .completed, completedBytes: status.totalBytes, totalBytes: status.totalBytes
        )
        reply(status.requestID as NSUUID, nil)
    }

    func deleteModel(_ modelID: NSString, revision: NSString, withReply reply: @escaping @Sendable (NSError?) -> Void) {
        if scenario == .rejectFirstDelete {
            scenario = .success
            reply(NSError(domain: "OSTTests", code: 3))
            return
        }
        reply(nil)
    }
}
