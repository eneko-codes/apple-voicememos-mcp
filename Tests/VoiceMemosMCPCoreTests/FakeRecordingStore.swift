import Foundation

@testable import VoiceMemosMCPCore

/// In-memory `RecordingStore` for the tests.
///
/// Every fixture here is invented. Tests that drive the tools through it open no
/// recording, ask for no permission and start no recogniser; the tests of
/// `SystemRecordingStore` itself use scratch folders of empty files: see the data rule in
/// CLAUDE.md.
final class FakeRecordingStore: RecordingStore, @unchecked Sendable {
    var speechStatus: SpeechAuthorization
    var onDevice: OnDeviceSupport
    var locations: [LibraryLocation]
    var recordings: [RecordingDetail]
    /// Ids the fake refuses to transcribe, so the partial-failure path is reachable.
    var unreadable: Set<String> = []
    var transcriptText: String = "This is the invented transcript."
    /// Ids whose transcription never finishes on its own, so the deadline is reachable.
    var stalled: Set<String> = []
    /// A copy that never finishes on its own, so the deadline of a writing tool is reachable.
    var copyStalls = false
    /// A lookup that never finishes on its own, so the deadline of a reading tool is reachable.
    var fetchStalls = false
    /// What the fake reports as where its walk stopped, so the notice is reachable.
    var scanStoppedAfter: Int?

    private(set) var transcribed: [String] = []
    private(set) var copied: [(id: String, destination: URL)] = []
    private(set) var accessRequests = 0

    init(
        speechStatus: SpeechAuthorization = .authorized,
        onDevice: OnDeviceSupport = Fixtures.onDevice,
        locations: [LibraryLocation] = Fixtures.locations,
        recordings: [RecordingDetail] = Fixtures.recordings
    ) {
        self.speechStatus = speechStatus
        self.onDevice = onDevice
        self.locations = locations
        self.recordings = recordings
    }

    func speechAuthorization() -> SpeechAuthorization { speechStatus }

    @discardableResult
    func requestSpeechAccess() async -> SpeechAuthorization {
        accessRequests += 1
        if speechStatus == .notDetermined { speechStatus = .authorized }
        return speechStatus
    }

    func libraries() -> [LibraryLocation] { locations }

    func onDeviceSupport(locale: String?) async -> OnDeviceSupport {
        guard let locale, !locale.isEmpty else { return onDevice }
        return OnDeviceSupport(
            localeIdentifier: locale,
            recognizerExists: onDevice.recognizerExists,
            supportsOnDevice: onDevice.supportsOnDevice)
    }

    func list(_ query: RecordingQuery) async throws -> RecordingPage {
        guard let root = locations.first(where: \.isUsable) else {
            throw ToolError.libraryUnreachable(locations)
        }
        var matches = recordings
        if let folder = query.folder {
            matches = matches.filter { $0.folder == (folder == "(root)" ? "" : folder) }
        }
        // The file name, as the real store matches it, not the title inside the file.
        if let needle = query.nameContains, !needle.isEmpty {
            matches = matches.filter { $0.fileName.localizedCaseInsensitiveContains(needle) }
        }
        if let after = query.createdAfter { matches = matches.filter { $0.created >= after } }
        if let before = query.createdBefore { matches = matches.filter { $0.created < before } }
        matches.sort { $0.created == $1.created ? $0.id < $1.id : $0.created > $1.created }

        let page = matches.dropFirst(query.offset).prefix(query.limit).map {
            RecordingSummary(
                id: $0.id, name: $0.name, created: $0.created, duration: $0.duration,
                folder: $0.folder)
        }
        return RecordingPage(
            results: Array(page), total: matches.count, libraryPath: root.path,
            scanStoppedAfter: scanStoppedAfter)
    }

    func fetch(ids: [String]) async throws -> [RecordingDetail] {
        guard locations.contains(where: \.isUsable) else {
            throw ToolError.libraryUnreachable(locations)
        }
        if fetchStalls { try await Task.sleep(for: .seconds(600)) }
        return ids.compactMap { id in recordings.first { $0.id == id } }
    }

    func transcribe(_ recording: RecordingDetail, locale: String?) async throws -> Transcript {
        guard !unreadable.contains(recording.id) else {
            throw ToolError.transcriptionFailed(
                id: recording.id, detail: "the fake was told this file is unreadable")
        }
        if stalled.contains(recording.id) { try await Task.sleep(for: .seconds(600)) }
        transcribed.append(recording.id)
        return Transcript(
            recordingID: recording.id, text: transcriptText,
            localeIdentifier: locale ?? onDevice.localeIdentifier,
            byteSize: recording.byteSize, modified: recording.modified)
    }

    func copy(_ recording: RecordingDetail, to destination: URL) async throws -> ExportedFile {
        if copyStalls { try await Task.sleep(for: .seconds(600)) }
        copied.append((recording.id, destination))
        return ExportedFile(
            recordingID: recording.id, sourcePath: recording.path,
            destinationPath: destination.path, byteSize: recording.byteSize)
    }
}

enum Fixtures {
    /// A new, empty directory under `$TMPDIR`. The caller removes it.
    static func scratchDirectory(_ prefix: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Empty files at `files`' relative paths under `root`, each created and last modified
    /// at its date, which is what `SystemRecordingStore` lists and orders by.
    static func emptyFiles(_ files: [(path: String, date: Date)], under root: URL) throws {
        for file in files {
            let url = root.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
            try FileManager.default.setAttributes(
                [.creationDate: file.date, .modificationDate: file.date], ofItemAtPath: url.path)
        }
    }

    /// `url` with every symbolic link followed, as the export check compares paths:
    /// `$TMPDIR` itself sits behind one.
    static func canonical(_ url: URL) -> String {
        let resolved = realpath(url.path, nil)!
        defer { free(resolved) }
        return String(cString: resolved)
    }

    /// Fixed so a rendered timestamp is decided by the fixtures, not by where the suite
    /// happens to run.
    static let timeZone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0)
        -> Date
    {
        calendar.date(
            from: DateComponents(
                timeZone: timeZone, year: year, month: month, day: day, hour: hour, minute: minute)
        )!
    }

    static let libraryPath = "/invented/Recordings"

    static let onDevice = OnDeviceSupport(
        localeIdentifier: "en-US", recognizerExists: true, supportsOnDevice: true)

    static let locations: [LibraryLocation] = [
        LibraryLocation(
            path: libraryPath, origin: .configured, exists: true, isReadable: true),
        LibraryLocation(
            path: "/invented/Containers/Recordings", origin: .voiceMemosContainer,
            exists: true, isReadable: false),
    ]

    /// No library this server can read — the state a fresh install is in.
    static let unreachableLocations: [LibraryLocation] = [
        LibraryLocation(
            path: "/invented/Containers/Recordings", origin: .voiceMemosContainer,
            exists: true, isReadable: false),
        LibraryLocation(
            path: "/invented/Application Support/Recordings",
            origin: .legacyApplicationSupport, exists: false, isReadable: false),
    ]

    static func recording(
        id: String,
        name: String,
        created: Date,
        duration: TimeInterval = 65,
        folder: String = "",
        byteSize: Int = 512_000
    ) -> RecordingDetail {
        RecordingDetail(
            id: id, name: name, fileName: (id as NSString).lastPathComponent,
            path: "\(libraryPath)/\(id)", folder: folder,
            created: created, modified: created, duration: duration,
            byteSize: byteSize, typeIdentifier: "com.apple.m4a-audio")
    }

    static let recordings: [RecordingDetail] = [
        recording(
            id: "20260803 090000.m4a", name: "Quarterly review notes",
            created: date(2026, 8, 3, 9, 0), duration: 3725),
        recording(
            id: "20260807 181500.m4a", name: "Shopping list",
            created: date(2026, 8, 7, 18, 15), duration: 42),
        recording(
            id: "Ideas/20260808 220000.m4a", name: "Half-asleep idea",
            created: date(2026, 8, 8, 22, 0), duration: 18, folder: "Ideas"),
    ]
}
