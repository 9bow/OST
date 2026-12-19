import Foundation
import OSTCore

public final class ModelDownloaderService: NSObject, ModelDownloaderXPCProtocol, Sendable {
    private let installer: ModelInstaller

    public init(catalog: ModelCatalog, containerURL: URL) {
        installer = ModelInstaller(catalog: catalog, containerURL: containerURL)
        super.init()
    }

    public func installModel(
        _ modelID: NSString,
        revision: NSString,
        allowedFiles: [NSString],
        withReply reply: @escaping @Sendable (NSUUID?, NSError?) -> Void
    ) {
        let modelID = modelID as String
        let revision = revision as String
        let allowedFiles = allowedFiles.map { $0 as String }
        Task {
            do {
                let requestID = try await installer.install(
                    modelID: modelID,
                    revision: revision,
                    allowedFiles: allowedFiles
                )
                reply(requestID as NSUUID, nil)
            } catch {
                reply(nil, Self.publicError(error))
            }
        }
    }

    public func resumeModel(
        _ modelID: NSString,
        revision: NSString,
        allowedFiles: [NSString],
        withReply reply: @escaping @Sendable (NSUUID?, NSError?) -> Void
    ) {
        let modelID = modelID as String
        let revision = revision as String
        let allowedFiles = allowedFiles.map { $0 as String }
        Task {
            do {
                let requestID = try await installer.resume(
                    modelID: modelID,
                    revision: revision,
                    allowedFiles: allowedFiles
                )
                reply(requestID as NSUUID, nil)
            } catch {
                reply(nil, Self.publicError(error))
            }
        }
    }

    public func cancelInstall(
        _ requestID: NSUUID,
        withReply reply: @escaping @Sendable (NSError?) -> Void
    ) {
        let requestID = requestID as UUID
        Task {
            do {
                try await installer.cancel(requestID: requestID)
                reply(nil)
            } catch {
                reply(Self.publicError(error))
            }
        }
    }

    public func installationStatus(
        _ requestID: NSUUID,
        withReply reply: @escaping @Sendable (NSData?, NSError?) -> Void
    ) {
        let requestID = requestID as UUID
        Task {
            do {
                let status = try await installer.status(requestID: requestID)
                reply(try status.encoded(), nil)
            } catch {
                reply(nil, Self.publicError(error))
            }
        }
    }

    public func deleteModel(
        _ modelID: NSString,
        revision: NSString,
        withReply reply: @escaping @Sendable (NSError?) -> Void
    ) {
        let modelID = modelID as String
        let revision = revision as String
        Task {
            do {
                try await installer.delete(
                    modelID: modelID,
                    revision: revision
                )
                reply(nil)
            } catch {
                reply(Self.publicError(error))
            }
        }
    }

    private static func publicError(_ error: Error) -> NSError {
        NSError(
            domain: "com.reserve.OST.ModelDownloader",
            code: 1,
            userInfo: [NSLocalizedDescriptionKey: "모델 작업을 완료하지 못했습니다."]
        )
    }
}
