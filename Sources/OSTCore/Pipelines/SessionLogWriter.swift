import Foundation
import SQLite3

public struct SessionLogURLs: Sendable, Equatable {
    public let transcript: URL
    public let translation: URL

    public init(transcript: URL, translation: URL) {
        self.transcript = transcript
        self.translation = translation
    }
}

// The temporary index stores IDs, source flags, and byte counts only.
// Transcript and translation text stay in the selected folder.
private final class SessionLogIndex {
    private let file = FileManager.default.temporaryDirectory.appending(path: "OST-session-\(UUID().uuidString).sqlite")
    private let database: OpaquePointer

    init() throws {
        var handle: OpaquePointer?
        let status = sqlite3_open(file.path, &handle)
        guard status == SQLITE_OK, let handle else {
            sqlite3_close(handle)
            try? FileManager.default.removeItem(at: file)
            throw CocoaError(.fileWriteUnknown)
        }
        database = handle
        // An anonymous SQLite database can keep every page in memory on macOS.
        // The index is disposable if a write fails or the process exits.
        try query("PRAGMA journal_mode = OFF")
        try query("PRAGMA synchronous = OFF")
        try query("PRAGMA cache_size = -512")
        try query("""
            CREATE TABLE entries (
                id TEXT UNIQUE, transcript INTEGER DEFAULT 0, translation INTEGER DEFAULT 0, mic INTEGER DEFAULT 0
            )
            """)
    }

    deinit {
        sqlite3_close(database)
        try? FileManager.default.removeItem(at: file)
    }

    @discardableResult
    func query(_ sql: String) throws -> [Int64] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { sqlite3_finalize(statement) }
        switch sqlite3_step(statement) {
        case SQLITE_DONE: return []
        case SQLITE_ROW: return (0..<sqlite3_column_count(statement)).map { sqlite3_column_int64(statement, $0) }
        default: throw CocoaError(.fileWriteUnknown)
        }
    }
}

public actor SessionLogWriter {
    private enum Track: String { case transcript, translation }
    private static let microphonePrefix = Data("[Microphone] ".utf8)
    private var index: SessionLogIndex?
    private var urls: SessionLogURLs?
    private var lastRow: [Track: Int64] = [:]

    public init() {}

    public static func fileTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return formatter.string(from: date)
    }

    @discardableResult
    public func start(directory: URL, startedAt: Date = Date()) throws -> SessionLogURLs {
        finish()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let timestamp = Self.fileTimestamp(startedAt)
        let index = try SessionLogIndex()
        var prefix = timestamp
        while true {
            let urls = SessionLogURLs(
                transcript: directory.appending(path: "\(prefix)-transcript.txt"),
                translation: directory.appending(path: "\(prefix)-translation.txt")
            )
            do {
                try Data().write(to: urls.transcript, options: .withoutOverwriting)
                do {
                    try Data().write(to: urls.translation, options: .withoutOverwriting)
                } catch {
                    try FileManager.default.removeItem(at: urls.transcript)
                    throw error
                }
            } catch CocoaError.fileWriteFileExists {
                prefix = "\(timestamp)-\(UUID().uuidString)"
                continue
            }
            self.index = index
            self.urls = urls
            return urls
        }
    }

    public func recordTranscript(id: UUID, text: String, audioSource: AudioSource = .systemAudio) throws {
        try record(id: id, text: text, track: .transcript, source: audioSource)
    }

    public func recordTranslation(id: UUID, text: String) throws {
        try record(id: id, text: text, track: .translation, source: nil)
    }

    public func saveSnapshot(_ text: String, to destination: URL) throws {
        // Replacing an active file would invalidate its correction offsets.
        if let urls {
            let keys: Set<URLResourceKey> = [.fileResourceIdentifierKey]
            let target = try? destination.resourceValues(forKeys: keys).fileResourceIdentifier
            for file in [urls.transcript, urls.translation] {
                let active = try? file.resourceValues(forKeys: keys).fileResourceIdentifier
                if destination.standardizedFileURL == file.standardizedFileURL || target?.isEqual(active) == true {
                    throw CocoaError(.fileWriteFileExists)
                }
            }
        }
        try text.write(to: destination, atomically: true, encoding: .utf8)
    }

    public func finish() {
        index = nil
        urls = nil
        lastRow.removeAll()
    }

    private func record(id: UUID, text: String, track: Track, source: AudioSource?) throws {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let index, let urls else { return }
        do {
            try index.query("INSERT OR IGNORE INTO entries (id) VALUES ('\(id.uuidString)')")
            let row = try index.query("SELECT rowid, \(track.rawValue), mic, translation FROM entries WHERE id = '\(id.uuidString)'")
            let rowID = row[0]
            let wasMicrophone = row[2] != 0
            let microphone = source.map { $0 == .microphone } ?? wasMicrophone
            let prefix = microphone ? Self.microphonePrefix : Data()
            let data = prefix + Data((text + "\n").utf8)
            let url = track == .transcript ? urls.transcript : urls.translation
            try write(data, to: url, track: track, row: rowID, replacing: row[1], index: index)
            if microphone != wasMicrophone, row[3] > 0 {
                let oldPrefixLength = wasMicrophone ? Int64(Self.microphonePrefix.count) : 0
                try write(prefix, to: urls.translation, track: .translation, row: rowID,
                          replacing: oldPrefixLength, index: index)
                let length = row[3] - oldPrefixLength + Int64(prefix.count)
                try index.query("UPDATE entries SET translation = \(length) WHERE rowid = \(rowID)")
            }
            try index.query("UPDATE entries SET \(track.rawValue) = \(data.count), mic = \(microphone ? 1 : 0) WHERE rowid = \(rowID)")
        } catch {
            finish()
            throw error
        }
    }

    private func write(_ data: Data, to url: URL, track: Track, row: Int64,
                       replacing length: Int64, index: SessionLogIndex) throws {
        if row > lastRow[track, default: 0] {
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            let end = try file.seekToEnd()
            do {
                try file.write(contentsOf: data)
            } catch {
                try? file.truncate(atOffset: end)
                throw error
            }
            lastRow[track] = row
            return
        }

        // Corrections and late translations can change the length of an older line.
        let offset = try index.query("SELECT COALESCE(SUM(\(track.rawValue)), 0) FROM entries WHERE rowid < \(row)")[0]
        let manager = FileManager.default
        let temporary = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
        try manager.copyItem(at: url, to: temporary)
        defer { try? manager.removeItem(at: temporary) }
        let output = try FileHandle(forWritingTo: temporary)
        defer { try? output.close() }
        try output.seek(toOffset: UInt64(offset))
        try output.write(contentsOf: data)
        if length != data.count {
            let input = try FileHandle(forReadingFrom: url)
            defer { try? input.close() }
            try input.seek(toOffset: UInt64(offset + length))
            while let chunk = try input.read(upToCount: 64 * 1024), !chunk.isEmpty {
                try output.write(contentsOf: chunk)
            }
            try output.truncate(atOffset: output.offset())
        }
        try output.close()
        _ = try manager.replaceItemAt(url, withItemAt: temporary)
    }
}
