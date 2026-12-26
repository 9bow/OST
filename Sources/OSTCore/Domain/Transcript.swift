import Foundation

public enum AudioSource: String, Sendable, CaseIterable {
    case systemAudio
    case microphone
}

public struct PCMChunk: Sendable, Equatable {
    public let samples: [Float]
    public let sampleRate: Double
    public let startTime: Duration

    public init(samples: [Float], sampleRate: Double = 16_000, startTime: Duration = .zero) {
        self.samples = samples
        self.sampleRate = sampleRate
        self.startTime = startTime
    }
}

public struct TranscriptSegment: Identifiable, Sendable, Equatable {
    public let id: UUID
    public internal(set) var startTime: Duration
    public var endTime: Duration?
    public var language: SupportedLanguage
    public var sourceText: String
    public var translatedText: String?
    // A final transcript can still be displaying its last live translation.
    var translationIsPreview = false
    public var confirmedTranslation: String? {
        isFinal && !translationIsPreview ? translatedText : nil
    }
    public var isFinal: Bool
    public var audioSource: AudioSource
    /// Session-local and independent for each input. Never sent to a translator.
    public var speakerNumber: Int?

    public init(
        id: UUID = UUID(),
        startTime: Duration,
        endTime: Duration? = nil,
        language: SupportedLanguage,
        sourceText: String,
        translatedText: String? = nil,
        isFinal: Bool,
        audioSource: AudioSource = .systemAudio
    ) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.language = language
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.isFinal = isFinal
        self.audioSource = audioSource
    }
}

public enum TranscriptEvent: Sendable, Equatable {
    case segment(TranscriptSegment)
    case discardPreview(UUID)
    case unsupportedLanguage
    case silence
    case overload

    public var segment: TranscriptSegment? {
        guard case .segment(let segment) = self else { return nil }
        return segment
    }
}

public extension AsyncThrowingStream<TranscriptEvent, Error>.Continuation {
    // Providers use bufferingOldest so a full queue rejects the incoming event.
    // Finals and retractions must reach the consumer even when the queue is full.
    func emit(_ event: TranscriptEvent) async {
        while !Task.isCancelled {
            guard case .dropped = yield(event) else { return }
            switch event {
            case .discardPreview: break
            case .segment(let segment) where segment.isFinal: break
            default: return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
