import Foundation
import Testing

@testable import VoiceMemosMCPCore

/// Exercises `SystemRecordingStore.libraries()` below the `RecordingStore` seam, against
/// synthetic directories under `$TMPDIR` — never against Voice Memos' own store: the home
/// folder the candidates are built from is the scratch folder too. The point is the
/// distinction `FileManager.fileExists` cannot make: a path that is truly absent
/// (`ENOENT`) versus one that exists but cannot be reached, which is exactly what the
/// sandboxed Voice Memos container does without Full Disk Access.
@Suite("SystemRecordingStore library probing")
struct SystemRecordingStoreTests {

    /// A store whose configured library is `libraryPath` and whose Voice Memos candidates
    /// sit under `home`, so no probe reaches the owner's own home folder.
    private func store(libraryPath: String, home: URL) -> SystemRecordingStore {
        var configuration = Configuration()
        configuration.libraryPath = libraryPath
        return SystemRecordingStore(configuration: configuration, home: home)
    }

    private func withScratchRoot(_ body: (URL) throws -> Void) rethrows {
        let root = Fixtures.scratchDirectory("voicememos-probe")
        defer {
            // Restore permissions before removal — an unreadable folder would otherwise
            // make the cleanup itself fail.
            for name in ["locked", "Recordings"] {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o700],
                    ofItemAtPath: root.appendingPathComponent(name).path)
            }
            try? FileManager.default.removeItem(at: root)
        }
        try body(root)
    }

    @Test("The configured folder is tried first, then the Voice Memos locations under home")
    func candidateOrder() {
        withScratchRoot { root in
            let locations = store(libraryPath: root.path, home: root).libraries()
            #expect(
                locations.map(\.origin) == [
                    .configured, .voiceMemosSharedGroupContainer, .voiceMemosContainer,
                    .legacyApplicationSupport,
                ])
            #expect(locations.dropFirst().allSatisfy { $0.path.hasPrefix(root.path + "/Library/") })
            #expect(locations.dropFirst().allSatisfy { !$0.exists })
        }
    }

    @Test("A readable directory reports exists and readable")
    func readableDirectory() {
        withScratchRoot { root in
            let location = store(libraryPath: root.path, home: root).libraries()[0]
            #expect(location.exists)
            #expect(location.isReadable)
        }
    }

    @Test("A path with no such component reports missing, not unreadable")
    func genuinelyAbsentPath() {
        withScratchRoot { root in
            let missing = root.appendingPathComponent("does-not-exist").path
            let location = store(libraryPath: missing, home: root).libraries()[0]
            #expect(!location.exists)
            #expect(!location.isReadable)
        }
    }

    @Test("A path behind a non-traversable parent reports unreadable, not missing")
    func deniedAtStat() throws {
        try withScratchRoot { root in
            let parent = root.appendingPathComponent("locked", isDirectory: true)
            let child = parent.appendingPathComponent("Recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
            // Removing search (x) permission on the parent is what makes `stat` on the
            // child fail with EACCES — chmod-ing the child itself would not, since `stat`
            // needs no permission on its own target.
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o000], ofItemAtPath: parent.path)

            let location = store(libraryPath: child.path, home: root).libraries()[0]
            #expect(location.exists)
            #expect(!location.isReadable)
        }
    }

    @Test("A directory that cannot be opened reports unreadable, not missing")
    func deniedAtOpen() throws {
        try withScratchRoot { root in
            let library = root.appendingPathComponent("Recordings", isDirectory: true)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o000], ofItemAtPath: library.path)

            let location = store(libraryPath: library.path, home: root).libraries()[0]
            #expect(location.exists)
            #expect(!location.isReadable)
        }
    }
}

/// `SystemRecordingStore` listing and copying a scratch folder of files it made itself,
/// configured as the library and as home, so nothing outside that folder is read. The
/// files are empty except where a copy needs bytes to compare, so the audio framework
/// finds no title and no duration in any of them.
@Suite("SystemRecordingStore on a scratch library")
struct SystemRecordingStoreLibraryTests {

    private static let files: [(path: String, date: Date)] = [
        ("20260801 090000.m4a", Fixtures.date(2026, 8, 1, 9, 0)),
        ("20260802 100000.m4a", Fixtures.date(2026, 8, 2, 10, 0)),
        ("b-same.m4a", Fixtures.date(2026, 8, 3, 12, 0)),
        ("a-same.m4a", Fixtures.date(2026, 8, 3, 12, 0)),
        ("Ideas/20260804 080000.m4a", Fixtures.date(2026, 8, 4, 8, 0)),
        ("notes.txt", Fixtures.date(2026, 8, 5, 8, 0)),
    ]

    private func withLibrary(_ body: (URL, SystemRecordingStore) async throws -> Void) async throws {
        let root = Fixtures.scratchDirectory("voicememos-library")
        defer { try? FileManager.default.removeItem(at: root) }
        try Fixtures.emptyFiles(Self.files, under: root)
        var configuration = Configuration()
        configuration.libraryPath = root.path
        try await body(root, SystemRecordingStore(configuration: configuration, home: root))
    }

    private func ids(_ page: RecordingPage) -> [String] { page.results.map(\.id) }

    @Test("Listing is newest first, ties by id, audio only, with the folder of each file")
    func listsInOrder() async throws {
        try await withLibrary { _, store in
            let page = try await store.list(RecordingQuery())
            #expect(ids(page) == [
                "Ideas/20260804 080000.m4a", "a-same.m4a", "b-same.m4a",
                "20260802 100000.m4a", "20260801 090000.m4a",
            ])
            #expect(page.total == 5)
            #expect(page.scanStoppedAfter == nil)
            #expect(page.results.map(\.folder) == ["Ideas", "", "", "", ""])
            // An empty file carries no title, so the name is the file name without its extension.
            #expect(page.results[3].name == "20260802 100000")
        }
    }

    @Test("folder narrows to one sub-folder, and \"(root)\" to the files at the root")
    func folderFilter() async throws {
        try await withLibrary { _, store in
            let ideas = try await store.list(RecordingQuery(folder: "Ideas"))
            #expect(ids(ideas) == ["Ideas/20260804 080000.m4a"])
            let root = try await store.list(RecordingQuery(folder: "(root)"))
            #expect(ids(root) == ["a-same.m4a", "b-same.m4a", "20260802 100000.m4a", "20260801 090000.m4a"])
        }
    }

    @Test("name_contains matches the file name, not the folder it sits in")
    func nameFilter() async throws {
        try await withLibrary { _, store in
            let byName = try await store.list(RecordingQuery(nameContains: "0802"))
            #expect(ids(byName) == ["20260802 100000.m4a"])
            let byFolder = try await store.list(RecordingQuery(nameContains: "Ideas"))
            #expect(byFolder.total == 0)
        }
    }

    @Test("The lower date bound is included and the upper one is not")
    func dateBounds() async throws {
        try await withLibrary { _, store in
            let page = try await store.list(
                RecordingQuery(
                    createdAfter: Fixtures.date(2026, 8, 2, 10, 0),
                    createdBefore: Fixtures.date(2026, 8, 3, 12, 0)))
            #expect(ids(page) == ["20260802 100000.m4a"])
        }
    }

    @Test("A page is cut from the ordered matches, and a scan past its ceiling or its time says so")
    func pagingAndCeiling() async throws {
        try await withLibrary { _, store in
            let second = try await store.list(RecordingQuery(limit: 2, offset: 2))
            #expect(ids(second) == ["b-same.m4a", "20260802 100000.m4a"])
            #expect(second.total == 5)

            let stopped = try await store.list(RecordingQuery(scanLimit: 2))
            #expect(stopped.scanStoppedAfter == 2)
            #expect(stopped.total == 2)

            let outOfTime = try await store.list(RecordingQuery(scanTime: .zero))
            #expect(outOfTime.scanStoppedAfter == 0)
            #expect(outOfTime.results.isEmpty)
        }
    }

    @Test("Export copies into folders it creates and leaves the source as it was")
    func copyCreatesFolders() async throws {
        try await withLibrary { root, store in
            let source = root.appendingPathComponent("20260801 090000.m4a")
            let bytes = Data("invented audio bytes".utf8)
            try bytes.write(to: source)
            let before = try FileManager.default.attributesOfItem(atPath: source.path)
            let recording = try #require(try await store.fetch(ids: ["20260801 090000.m4a"]).first)

            let exports = Fixtures.scratchDirectory("voicememos-exports")
            defer { try? FileManager.default.removeItem(at: exports) }
            let destination = exports.appendingPathComponent("new/sub/x.m4a")
            let receipt = try await store.copy(recording, to: destination)

            #expect(receipt.destinationPath == destination.path)
            #expect(try Data(contentsOf: destination) == bytes)
            #expect(try Data(contentsOf: source) == bytes)
            let after = try FileManager.default.attributesOfItem(atPath: source.path)
            #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        }
    }
}
