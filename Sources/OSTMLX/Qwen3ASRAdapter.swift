import Foundation
import MLX
import MLXAudioSTT
import OSTCore

public enum Qwen3ASRAdapterError: Error, Sendable {
    case modelDirectoryMissing
    case modelNotPrepared
    case unsupportedLanguage(String?)
}

private struct UtteranceSegmenter {
    enum Event {
        case idle
        case started([Float])
        case continued([Float])
        case ended([Float])
    }

    private let speechThreshold: Float = 0.005
    private let requiredSilenceSamples: Int
    private let maximumSamples: Int
    private let preRollLimit: Int

    private var preRoll: [Float] = []
    private var utterance: [Float] = []
    private var silenceSamples = 0
    private var active = false

    init(
        sampleRate: Int = 16_000,
        endpointSilenceSeconds: Double = 0.8,
        maximumUtteranceSeconds: Double = 15
    ) {
        requiredSilenceSamples = max(1, Int((Double(sampleRate) * endpointSilenceSeconds).rounded()))
        maximumSamples = max(1, Int((Double(sampleRate) * maximumUtteranceSeconds).rounded()))
        preRollLimit = sampleRate / 4
    }

    mutating func consume(_ samples: [Float]) -> Event {
        guard !samples.isEmpty else { return .idle }
        let rms = sqrt(samples.reduce(Float.zero) { $0 + $1 * $1 } / Float(samples.count))
        let isSpeech = rms >= speechThreshold

        if !active {
            if isSpeech {
                active = true
                utterance = preRoll + samples
                preRoll.removeAll(keepingCapacity: true)
                silenceSamples = 0
                return .started(utterance)
            }
            preRoll.append(contentsOf: samples)
            if preRoll.count > preRollLimit {
                preRoll.removeFirst(preRoll.count - preRollLimit)
            }
            return .idle
        }

        utterance.append(contentsOf: samples)
        silenceSamples = isSpeech ? 0 : silenceSamples + samples.count
        if silenceSamples >= requiredSilenceSamples || utterance.count >= maximumSamples {
            let complete = utterance
            reset()
            return .ended(complete)
        }
        return .continued(samples)
    }

    mutating func flush() -> [Float]? {
        guard active, !utterance.isEmpty else { return nil }
        let complete = utterance
        reset()
        return complete
    }

    private mutating func reset() {
        active = false
        utterance.removeAll(keepingCapacity: false)
        silenceSamples = 0
        preRoll.removeAll(keepingCapacity: true)
    }
}

public actor Qwen3ASRAdapter: TranscriptionProvider {
    public nonisolated let id: ProviderID = .qwen3ASR
    public nonisolated let capabilities = TranscriptionCapabilities(
        supportedLanguages: Set(SupportedLanguage.allCases),
        supportsAutomaticLanguageDetection: true,
        supportsVolatileResults: true
    )

    private var model: Qwen3ASRModel?
    private var configuration: TranscriptionConfiguration?
    private var runTask: Task<Void, Never>?
    private var streamingSession: StreamingInferenceSession?
    private var streamingEventsTask: Task<Void, Never>?
    private let languageStabilizer = AutomaticLanguageStabilizer()

    public init() {}

    public func prepare(configuration: TranscriptionConfiguration) async throws {
        guard let directory = configuration.modelDirectory else {
            throw Qwen3ASRAdapterError.modelDirectoryMissing
        }
        model = try await Qwen3ASRModel.fromModelDirectory(directory)
        self.configuration = configuration
        await languageStabilizer.reset()
    }

    public func transcribe(_ audio: AsyncStream<PCMChunk>) -> AsyncThrowingStream<TranscriptEvent, Error> {
        guard model != nil, configuration != nil else {
            return AsyncThrowingStream { $0.finish(throwing: Qwen3ASRAdapterError.modelNotPrepared) }
        }

        let (stream, continuation) = AsyncThrowingStream<TranscriptEvent, Error>.makeStream(bufferingPolicy: .bufferingOldest(32))
        let task = Task { [weak self] in
            guard let self else { continuation.finish(); return }
            await self.run(audio: audio, continuation: continuation)
        }
        runTask = task
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    public func finish() async {
        await runTask?.value
        await stop()
    }

    public func stop() async {
        runTask?.cancel()
        await runTask?.value
        runTask = nil
        cancelPreview()
        model = nil
        configuration = nil
        Memory.clearCache()
    }

    private func run(
        audio: AsyncStream<PCMChunk>,
        continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation
    ) async {
        guard let model, let configuration else {
            continuation.finish(throwing: Qwen3ASRAdapterError.modelNotPrepared)
            return
        }

        var segmenter = UtteranceSegmenter(
            endpointSilenceSeconds: configuration.endpointSilenceSeconds
        )
        var silenceDetector = SilenceDetector()
        var activeSegmentID: UUID?
        var startTime = Duration.zero
        do {
            for await chunk in audio {
                try Task.checkCancellation()
                if silenceDetector.observe(chunk.samples) {
                    await continuation.emit(.silence)
                }
                switch segmenter.consume(chunk.samples) {
                case .idle:
                    continue
                case .started(let samples):
                    let segmentID = UUID()
                    activeSegmentID = segmentID
                    let preRoll = Double(samples.count - chunk.samples.count) / chunk.sampleRate
                    startTime = max(.zero, chunk.startTime - .seconds(preRoll))
                    startStreaming(
                        model: model,
                        segmentID: segmentID,
                        startTime: startTime,
                        configuration: configuration,
                        continuation: continuation
                    )
                    streamingSession?.feedAudio(samples: samples)
                case .continued(let samples):
                    streamingSession?.feedAudio(samples: samples)
                case .ended(let utterance):
                    cancelPreview()
                    let segmentID = activeSegmentID ?? UUID()
                    activeSegmentID = nil
                    try await emitFinal(
                        model: model,
                        samples: utterance,
                        segmentID: segmentID,
                        startTime: startTime,
                        configuration: configuration,
                        continuation: continuation
                    )
                }
            }
            cancelPreview()
            if let remaining = segmenter.flush() {
                try await emitFinal(
                    model: model,
                    samples: remaining,
                    segmentID: activeSegmentID ?? UUID(),
                    startTime: startTime,
                    configuration: configuration,
                    continuation: continuation
                )
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish()
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func startStreaming(
        model: Qwen3ASRModel,
        segmentID: UUID,
        startTime: Duration,
        configuration: TranscriptionConfiguration,
        continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation
    ) {
        guard case .fixed(let language) = configuration.sourceMode else { return }
        let session = StreamingInferenceSession(
            model: model,
            config: StreamingConfig(
                decodeIntervalSeconds: 0.8,
                delayPreset: .agent,
                language: language.modelLanguageName,
                temperature: 0,
                maxTokensPerPass: 256,
                maxDecodeWindows: 2
            )
        )
        streamingSession = session
        streamingEventsTask = Task {
            for await event in session.events {
                guard !Task.isCancelled else { return }
                switch event {
                case .provisional(let text):
                    let sanitized = MLXModelOutputSanitizer.transcription(
                        text,
                        prompt: MLXPromptDefaults.transcription,
                        language: language
                    )
                    guard !sanitized.isEmpty else { continue }
                    await continuation.emit(.segment(TranscriptSegment(
                        id: segmentID,
                        startTime: startTime,
                        language: language,
                        sourceText: sanitized,
                        isFinal: false
                    )))
                case .displayUpdate(let confirmed, let provisional):
                    let sanitized = MLXModelOutputSanitizer.transcription(
                        confirmed + provisional,
                        prompt: MLXPromptDefaults.transcription,
                        language: language
                    )
                    guard !sanitized.isEmpty else { continue }
                    await continuation.emit(.segment(TranscriptSegment(
                        id: segmentID,
                        startTime: startTime,
                        language: language,
                        sourceText: sanitized,
                        isFinal: false
                    )))
                case .confirmed, .stats, .ended:
                    break
                }
            }
        }
    }

    private func emitFinal(
        model: Qwen3ASRModel,
        samples: [Float],
        segmentID: UUID,
        startTime: Duration,
        configuration: TranscriptionConfiguration,
        continuation: AsyncThrowingStream<TranscriptEvent, Error>.Continuation
    ) async throws {
        try Task.checkCancellation()
        let requestedLanguage: String?
        switch configuration.sourceMode {
        case .fixed(let language): requestedLanguage = language.modelLanguageName
        case .automatic: requestedLanguage = nil
        }
        let prompt = MLXPromptDefaults.renderTranscription(vocabulary: configuration.vocabulary)
        let duration = Double(samples.count) / Double(model.sampleRate)
        let output = model.generate(
            audio: MLXArray(samples),
            maxTokens: 512,
            temperature: 0,
            context: prompt,
            language: requestedLanguage,
            // The segmenter already bounds the utterance, including its last audio chunk.
            chunkDuration: Float(duration),
            minChunkDuration: 1
        )
        try Task.checkCancellation()

        let language: SupportedLanguage
        switch configuration.sourceMode {
        case .fixed(let fixed):
            language = fixed
        case .automatic:
            guard let detected = try? Self.mapDetectedLanguage(
                    output.language,
                    chinesePreference: configuration.chineseScriptPreference
                  ) else {
                await continuation.emit(.unsupportedLanguage)
                return
            }
            language = await languageStabilizer.observe(detected)
        }
        let text = MLXModelOutputSanitizer.transcription(
            output.text,
            prompt: prompt,
            language: language
        )
        guard !text.isEmpty else {
            await continuation.emit(.silence)
            return
        }
        await continuation.emit(.segment(TranscriptSegment(
            id: segmentID,
            startTime: startTime,
            endTime: startTime + .seconds(duration),
            language: language,
            sourceText: text,
            isFinal: true
        )))
        if output.totalTime > duration, duration > 0 {
            await continuation.emit(.overload)
        }
    }

    private static func mapDetectedLanguage(
        _ value: String?,
        chinesePreference: ChineseScriptPreference
    ) throws -> SupportedLanguage {
        switch value?.lowercased() {
        case "en", "english": .english
        case "zh", "chinese", "mandarin": chinesePreference.language
        case "ja", "japanese": .japanese
        case "ko", "korean": .korean
        default: throw Qwen3ASRAdapterError.unsupportedLanguage(value)
        }
    }

    private func cancelPreview() {
        streamingEventsTask?.cancel()
        streamingEventsTask = nil
        streamingSession?.cancel()
        streamingSession = nil
    }
}
