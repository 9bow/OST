@preconcurrency import AVFoundation
import Foundation
import Synchronization

public enum PCMConverterError: Error {
    case formatUnavailable
    case allocationFailed
    case conversionFailed(Error?)
}

public final class PCMConverter: @unchecked Sendable {
    public static let outputSampleRate: Double = 16_000

    private let inputFormat: AVAudioFormat
    private let outputFormat: AVAudioFormat
    private let converter: AVAudioConverter?
    private var inputBuffer: AVAudioPCMBuffer?
    private var outputBuffer: AVAudioPCMBuffer?

    public init(inputStreamDescription: AudioStreamBasicDescription) throws {
        var description = inputStreamDescription
        guard let source = AVAudioFormat(streamDescription: &description),
              let destination = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: Self.outputSampleRate,
                channels: 1,
                interleaved: false
              ) else {
            throw PCMConverterError.formatUnavailable
        }
        inputFormat = source
        outputFormat = destination
        converter = source == destination ? nil : AVAudioConverter(from: source, to: destination)
        if source != destination, converter == nil {
            throw PCMConverterError.formatUnavailable
        }
    }

    public func convert(_ samples: [Float]) throws -> [Float] {
        guard !samples.isEmpty else { return [] }
        guard let converter else { return samples }
        let inputFrames = AVAudioFrameCount(samples.count)
        let input = try Self.reusableBuffer(&inputBuffer, format: inputFormat, capacity: inputFrames)
        input.frameLength = inputFrames
        guard let inputChannel = input.floatChannelData?[0] else {
            throw PCMConverterError.formatUnavailable
        }
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress {
                inputChannel.update(from: base, count: source.count)
            }
        }

        let ratio = outputFormat.sampleRate / inputFormat.sampleRate
        let capacity = AVAudioFrameCount(ceil(Double(samples.count) * ratio) + 64)
        let output = try Self.reusableBuffer(&outputBuffer, format: outputFormat, capacity: capacity)
        let supplied = Atomic(false)
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if supplied.exchange(true, ordering: .acquiringAndReleasing) {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return input
        }
        guard status != .error, let channel = output.floatChannelData?[0] else {
            throw PCMConverterError.conversionFailed(conversionError)
        }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private static func reusableBuffer(
        _ buffer: inout AVAudioPCMBuffer?, format: AVAudioFormat, capacity: AVAudioFrameCount
    ) throws -> AVAudioPCMBuffer {
        if let buffer, buffer.frameCapacity >= capacity { return buffer }
        guard let allocated = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else {
            throw PCMConverterError.allocationFailed
        }
        buffer = allocated
        return allocated
    }
}
