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

    private struct Request {
        let id = UUID()
        let source: SupportedLanguage
        let target: SupportedLanguage
        var ids: Set<UUID>
        let completion: @MainActor @Sendable (Set<UUID>) async -> Void
    }

    private var requests: [Request] = []
    var onFailure: (@MainActor @Sendable () -> Void)?

    func request(
        source: SupportedLanguage,
        target: SupportedLanguage,
        segmentID: UUID,
        completion: @escaping @MainActor @Sendable (Set<UUID>) async -> Void
    ) {
        errorText = nil
        if let active = requests.first, active.target != target { cancel() }
        if let index = requests.firstIndex(where: { $0.source == source }) {
            requests[index].ids.insert(segmentID)
            return
        }
        requests.append(Request(source: source, target: target, ids: [segmentID], completion: completion))
        if requests.count == 1 { showNextRequest() }
    }

    private func showNextRequest() {
        guard let request = requests.first else {
            configuration = nil
            return
        }
        let source = request.source
        let target = request.target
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
        for index in requests.indices where requests[index].ids.count > segments.count {
            requests[index].ids.formIntersection(segments.lazy.map(\.id))
        }
    }

    func cancel() {
        requests.removeAll()
        configuration = nil
    }

    func prepare(using session: TranslationSession) async {
        let preparation = TranslationPreparationSession(session)
        await prepare { try await preparation.prepare() }
    }

    func prepare(_ operation: () async throws -> Void) async {
        guard let id = requests.first?.id else { return }
        do {
            try await operation()
            guard requests.first?.id == id else { return }
            let completed = requests.removeFirst()
            showNextRequest()
            // Changing configuration can cancel SwiftUI's translationTask.
            await Task { await completed.completion(completed.ids) }.value
        } catch {
            guard requests.first?.id == id else { return }
            errorText = "번역 언어팩을 준비하지 못했습니다."
            requests.removeFirst()
            showNextRequest()
            onFailure?()
        }
    }
}
