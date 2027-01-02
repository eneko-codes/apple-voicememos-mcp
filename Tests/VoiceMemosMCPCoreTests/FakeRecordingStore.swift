import Foundation

@testable import VoiceMemosMCPCore

actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !isOpen else { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func release() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

final class FakeRecordingStore: RecordingStore, @unchecked Sendable {
    var location: LibraryLocation
    var recordings: [RecordingDetail]
    var unexportable: Set<String> = []
    var exportStalls = false
    var fetchStalls = false
    let held = Gate()
    var scanStoppedAfter: Int?
    var folders = ChosenFolders(paths: ["/invented/Earlier", "/invented/Chosen"], canWrite: true)

    private(set) var exported: [String] = []
    private(set) var opened = 0

    init(
        location: LibraryLocation = Fixtures.location,
        recordings: [RecordingDetail] = Fixtures.recordings
    ) {
        self.location = location
        self.recordings = recordings
    }

    func library() -> LibraryLocation {
        location.state == .readable ? LibraryLocation(path: location.path, state: .present) : location
    }

    func openLibrary() -> LibraryLocation {
        opened += 1
        return location
    }

    func list(_ query: RecordingQuery) async throws -> RecordingPage {
        guard location.isUsable else { throw ToolError.libraryUnreachable(location) }
        var matches = recordings
        if let folder = query.folder {
            matches = matches.filter { $0.folder == (folder == "(root)" ? "" : folder) }
        }
        if let needle = query.fileNameContains, !needle.isEmpty {
            matches = matches.filter { $0.fileName.localizedCaseInsensitiveContains(needle) }
        }
        if let after = query.createdAtOrAfter { matches = matches.filter { $0.created >= after } }
        if let before = query.createdBefore { matches = matches.filter { $0.created < before } }
        matches.sort { $0.created == $1.created ? $0.id < $1.id : $0.created > $1.created }

        let page = matches.dropFirst(query.offset).prefix(query.limit).map {
            RecordingSummary(
                id: $0.id, name: $0.name, created: $0.created, duration: $0.duration,
                folder: $0.folder)
        }
        return RecordingPage(
            results: Array(page), total: matches.count, libraryPath: location.path,
            scanStoppedAfter: scanStoppedAfter)
    }

    func fetch(ids: [String]) async throws -> [RecordingDetail] {
        guard location.isUsable else { throw ToolError.libraryUnreachable(location) }
        if fetchStalls { await held.wait() }
        return ids.compactMap { id in recordings.first { $0.id == id } }
    }

    func export(_ recording: RecordingDetail, into folder: URL) async throws -> ExportedFile {
        if exportStalls { await held.wait() }
        guard !unexportable.contains(recording.id) else {
            throw ToolError.storeFailure("the fake was told this file cannot be copied")
        }
        exported.append(recording.id)
        return ExportedFile(
            recordingID: recording.id, sourcePath: recording.path,
            destinationPath: folder.appendingPathComponent(recording.fileName).path,
            byteSize: recording.byteSize)
    }
}

enum Fixtures {
    static func scratchDirectory(_ prefix: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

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

    static func canonical(_ url: URL) -> String {
        let resolved = realpath(url.path, nil)!
        defer { free(resolved) }
        return String(cString: resolved)
    }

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

    static let location = LibraryLocation(path: libraryPath, state: .readable)

    static let unreachableLocation = LibraryLocation(
        path: "/invented/Group Containers/Recordings", state: .refused)

    static let missingLocation = LibraryLocation(
        path: "/invented/Group Containers/Recordings", state: .missing)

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
