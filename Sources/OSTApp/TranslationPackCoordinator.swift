import Foundation
import Combine
import OSTCore
import Translation

private final class TranslationPreparationSession: @unchecked Sendable {
    private let session: TranslationSession

    init(_ session: TranslationSession) {
        self.session = session
    }

    func prepare() async throws {
        try await session.prepareTranslation()
    }
}

@MainActor
final class TranslationPackCoordinator: ObservableObject {
    @Published var configuration: TranslationSession.Configuration?
    @Published var errorText: String?

    private var requestID = UUID()
    private var pendingIDs = Set<UUID>()
    private var completion: (@MainActor @Sendable (Set<UUID>) async -> Void)?
    private var requestedPair: (source: SupportedLanguage, target: SupportedLanguage)?
    var onFailure: (@MainActor @Sendable () -> Void)?

    func request(
        source: SupportedLanguage,
        target: SupportedLanguage,
        segmentID: UUID,
        completion: @escaping @MainActor @Sendable (Set<UUID>) async -> Void
    ) {
        self.completion = completion
        errorText = nil
        if configuration != nil,
           requestedPair?.source == source,
           requestedPair?.target == target {
            pendingIDs.insert(segmentID)
            return
        }
        requestID = UUID()
        requestedPair = (source, target)
        pendingIDs = [segmentID]
        if #available(macOS 26.4, *) {
            configuration = TranslationSession.Configuration(
                source: source.locale.language,
                target: target.locale.language,
                preferredStrategy: .lowLatency
            )
        } else {
            configuration = TranslationSession.Configuration(
                source: source.locale.language,
                target: target.locale.language
            )
        }
    }

    func retainPendingSegments(in segments: [TranscriptSegment]) {
        if pendingIDs.count > segments.count {
            pendingIDs.formIntersection(segments.lazy.map(\.id))
        }
    }

    func cancel() {
        requestID = UUID()
        configuration = nil
        requestedPair = nil
        pendingIDs.removeAll()
        completion = nil
    }

    func prepare(using session: TranslationSession) async {
        let preparation = TranslationPreparationSession(session)
        await prepare { try await preparation.prepare() }
    }

    func prepare(_ operation: () async throws -> Void) async {
        let id = requestID
        do {
            try await operation()
            guard requestID == id else { return }
            let callback = completion
            let ids = pendingIDs
            cancel()
            // Clearing the configuration can cancel SwiftUI's translationTask.
            await Task { await callback?(ids) }.value
        } catch {
            guard requestID == id else { return }
            errorText = "번역 언어팩을 준비하지 못했습니다."
            cancel()
            onFailure?()
        }
    }
}
