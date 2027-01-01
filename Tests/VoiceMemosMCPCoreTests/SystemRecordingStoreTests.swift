import Foundation
import Testing

@testable import VoiceMemosMCPCore

private func withScratchHome(_ body: (URL, SystemRecordingStore) async throws -> Void) async throws {
    let home = Fixtures.scratchDirectory("voicememos-home")
    defer {
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: home.appendingPathComponent("Library").path)
        try? FileManager.default.removeItem(at: home)
    }
    try await body(home, SystemRecordingStore(
            home: home, folders: ChosenFolders(paths: [chosenFolder(in: home).path], canWrite: true)))
}

private func chosenFolder(in home: URL) -> URL {
    home.appendingPathComponent("Chosen", isDirectory: true)
}

private func libraryFolder(in home: URL) -> URL {
    home.appendingPathComponent("\(SystemRecordingStore.groupContainer)/Recordings", isDirectory: true)
}

@Suite("SystemRecordingStore library probing")
struct SystemRecordingStoreTests {

    @Test("The only library is the Voice Memos group container, under the home folder")
    func libraryLocation() async throws {
        try await withScratchHome { home, store in
            let location = store.library()
            #expect(location.path == libraryFolder(in: home).path)
            #expect(
                location.path.hasSuffix(
                    "/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings"))
            #expect(!location.exists)
            #expect(!location.isUsable)
            #expect(store.folders.destination?.path == chosenFolder(in: home).path)
        }
    }

    @Test("A readable directory reports exists and readable")
    func readableDirectory() async throws {
        try await withScratchHome { home, store in
            try FileManager.default.createDirectory(
                at: libraryFolder(in: home), withIntermediateDirectories: true)
            #expect(store.library().state == .present)
            #expect(store.openLibrary().state == .readable)
            #expect(store.openLibrary().isUsable)
        }
    }

    @Test("A path behind a non-traversable parent reports unreadable, not missing")
    func deniedAtStat() async throws {
        try await withScratchHome { home, store in
            try FileManager.default.createDirectory(
                at: libraryFolder(in: home), withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o000],
                ofItemAtPath: home.appendingPathComponent("Library").path)
            #expect(store.library().state == .refused)
            #expect(store.openLibrary().state == .refused)
        }
    }

    @Test("A directory that cannot be opened reports unreadable, not missing")
    func deniedAtOpen() async throws {
        try await withScratchHome { home, store in
            let library = libraryFolder(in: home)
            try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o000], ofItemAtPath: library.path)
            defer {
                try? FileManager.default.setAttributes(
                    [.posixPermissions: 0o700], ofItemAtPath: library.path)
            }
            #expect(store.library().state == .present)
            #expect(store.openLibrary().state == .refused)
        }
    }

    @Test("A file where the library should be is reported missing")
    func fileInsteadOfFolder() async throws {
        try await withScratchHome { home, store in
            try FileManager.default.createDirectory(
                at: libraryFolder(in: home).deletingLastPathComponent(),
                withIntermediateDirectories: true)
            try Data().write(to: libraryFolder(in: home))
            #expect(!store.library().exists)
        }
    }

    @Test("Listing or fetching from an unreachable library throws")
    func unreachableLibraryThrows() async throws {
        try await withScratchHome { _, store in
            await #expect(throws: ToolError.self) { try await store.list(RecordingQuery()) }
            await #expect(throws: ToolError.self) { try await store.fetch(ids: ["a.m4a"]) }
        }
    }
}

@Suite("SystemRecordingStore on an invented library")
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
        try await withScratchHome { home, store in
            try Fixtures.emptyFiles(Self.files, under: libraryFolder(in: home))
            try await body(home, store)
        }
    }

    private func ids(_ page: RecordingPage) -> [String] { page.results.map(\.id) }

    @Test("Listing is newest first, ties by id, audio only, with the folder of each file")
    func listsInOrder() async throws {
        try await withLibrary { _, store in
            let page = try await store.list(RecordingQuery())
            #expect(
                ids(page) == [
                    "Ideas/20260804 080000.m4a", "a-same.m4a", "b-same.m4a",
                    "20260802 100000.m4a", "20260801 090000.m4a",
                ])
            #expect(page.total == 5)
            #expect(page.scanStoppedAfter == nil)
            #expect(page.results.map(\.folder) == ["Ideas", "", "", "", ""])
            #expect(page.results[3].name == "20260802 100000")
        }
    }

    @Test("folder narrows to one sub-folder, and \"(root)\" to the files at the root")
    func folderFilter() async throws {
        try await withLibrary { _, store in
            let ideas = try await store.list(RecordingQuery(folder: "Ideas"))
            #expect(ids(ideas) == ["Ideas/20260804 080000.m4a"])
            let root = try await store.list(RecordingQuery(folder: "(root)"))
            #expect(
                ids(root) == [
                    "a-same.m4a", "b-same.m4a", "20260802 100000.m4a", "20260801 090000.m4a",
                ])
        }
    }

    @Test("file_name_contains matches the file name, not the folder it sits in")
    func nameFilter() async throws {
        try await withLibrary { _, store in
            let byName = try await store.list(RecordingQuery(fileNameContains: "0802"))
            #expect(ids(byName) == ["20260802 100000.m4a"])
            let byFolder = try await store.list(RecordingQuery(fileNameContains: "Ideas"))
            #expect(byFolder.total == 0)
        }
    }

    @Test("The lower date bound is included and the upper one is not")
    func dateBounds() async throws {
        try await withLibrary { _, store in
            let page = try await store.list(
                RecordingQuery(
                    createdAtOrAfter: Fixtures.date(2026, 8, 2, 10, 0),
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

    @Test("Fetch answers only for ids that are files of the library, never for a path that climbs out")
    func fetchStaysInsideTheLibrary() async throws {
        try await withLibrary { home, store in
            try Data("outside".utf8).write(to: home.appendingPathComponent("outside.m4a"))
            let found = try await store.fetch(ids: [
                "Ideas/20260804 080000.m4a", "../../../../outside.m4a", "/absolute/outside.m4a",
                "nope.m4a",
            ])
            #expect(found.map(\.id) == ["Ideas/20260804 080000.m4a"])
            #expect(found[0].folder == "Ideas")
            #expect(found[0].fileName == "20260804 080000.m4a")
        }
    }

    @Test("A link to a file outside the library is neither listed nor fetched")
    func linksAreIgnored() async throws {
        try await withLibrary { home, store in
            let outside = home.appendingPathComponent("outside.m4a")
            try Data("outside".utf8).write(to: outside)
            try FileManager.default.createSymbolicLink(
                at: libraryFolder(in: home).appendingPathComponent("link.m4a"),
                withDestinationURL: outside)
            let page = try await store.list(RecordingQuery())
            #expect(!ids(page).contains("link.m4a"))
            #expect(try await store.fetch(ids: ["link.m4a"]).isEmpty)
        }
    }

    @Test("Export copies into the chosen folder under the file's own name and leaves the source as it was")
    func exportCopies() async throws {
        try await withLibrary { home, store in
            let source = libraryFolder(in: home).appendingPathComponent("20260801 090000.m4a")
            let bytes = Data("invented audio bytes".utf8)
            try bytes.write(to: source)
            let before = try FileManager.default.attributesOfItem(atPath: source.path)
            let chosen = chosenFolder(in: home)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
            let recording = try #require(try await store.fetch(ids: ["20260801 090000.m4a"]).first)

            let receipt = try await store.export(recording, into: chosenFolder(in: home))

            let expected = chosen.appendingPathComponent("20260801 090000.m4a")
            #expect(receipt.destinationPath == expected.path)
            #expect(receipt.byteSize == bytes.count)
            #expect(try Data(contentsOf: expected) == bytes)
            #expect(try Data(contentsOf: source) == bytes)
            let after = try FileManager.default.attributesOfItem(atPath: source.path)
            #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)
        }
    }

    @Test("Export never overwrites: a taken name gets a number before the extension")
    func exportNumbersTakenNames() async throws {
        try await withLibrary { home, store in
            let chosen = chosenFolder(in: home)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
            let taken = chosen.appendingPathComponent("a-same.m4a")
            try Data("already here".utf8).write(to: taken)
            try Data("already here too".utf8).write(
                to: chosen.appendingPathComponent("a-same 2.m4a"))
            let recording = try #require(try await store.fetch(ids: ["a-same.m4a"]).first)

            let receipt = try await store.export(recording, into: chosenFolder(in: home))
            #expect(receipt.destinationPath == chosen.appendingPathComponent("a-same 3.m4a").path)
            #expect(try String(contentsOf: taken, encoding: .utf8) == "already here")

            let again = try await store.export(recording, into: chosenFolder(in: home))
            #expect(again.destinationPath == chosen.appendingPathComponent("a-same 4.m4a").path)
        }
    }

    @Test("A recording in a sub-folder is copied directly into the chosen folder, and two with one name get numbers")
    func exportFromSubfoldersLandsInTheChosenFolder() async throws {
        try await withScratchHome { home, store in
            let library = libraryFolder(in: home)
            let day = Fixtures.date(2026, 8, 4, 8, 0)
            try Fixtures.emptyFiles(
                [("Ideas/memo.m4a", day), ("Work/memo.m4a", day), ("memo.m4a", day)], under: library)
            let chosen = chosenFolder(in: home)
            try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
            let found = try await store.fetch(ids: ["Ideas/memo.m4a", "Work/memo.m4a", "memo.m4a"])
            #expect(found.count == 3)
            var destinations: [String] = []
            for recording in found { destinations.append(try await store.export(recording, into: chosenFolder(in: home)).destinationPath) }
            #expect(
                Set(destinations.map { URL(fileURLWithPath: $0).lastPathComponent })
                    == ["memo.m4a", "memo 2.m4a", "memo 3.m4a"])
            #expect(
                Set(destinations.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path })
                    == [chosen.path])
            #expect(try FileManager.default.contentsOfDirectory(atPath: chosen.path).count == 3)
        }
    }

    @Test("An export into a chosen folder that does not exist fails and creates nothing")
    func exportIntoAnAbsentFolderFails() async throws {
        try await withLibrary { home, store in
            let recording = try #require(try await store.fetch(ids: ["a-same.m4a"]).first)
            await #expect(throws: (any Error).self) { _ = try await store.export(recording, into: chosenFolder(in: home)) }
            #expect(!FileManager.default.fileExists(atPath: chosenFolder(in: home).path))
        }
    }

    @Test("A hidden file, and a file inside a hidden folder, are not recordings")
    func hiddenFilesAreSkipped() async throws {
        try await withScratchHome { home, store in
            let day = Fixtures.date(2026, 8, 4, 8, 0)
            try Fixtures.emptyFiles(
                [("seen.m4a", day), (".hidden.m4a", day), (".Trash/gone.m4a", day)],
                under: libraryFolder(in: home))
            let page = try await store.list(RecordingQuery())
            #expect(page.results.map(\.id) == ["seen.m4a"])
            #expect(try await store.fetch(ids: [".hidden.m4a", ".Trash/gone.m4a"]).isEmpty)
        }
    }

    private func scratchFiles(_ home: URL) throws -> (source: URL, chosen: URL) {
        let chosen = chosenFolder(in: home)
        try FileManager.default.createDirectory(at: chosen, withIntermediateDirectories: true)
        let source = home.appendingPathComponent("memo.m4a")
        try Data("invented audio".utf8).write(to: source)
        return (source, chosen)
    }

    private func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    @Test("A copy that fails leaves a file already in the folder under that name alone, and no private file")
    func failedExportKeepsTheExistingFile() async throws {
        try await withScratchHome { home, store in
            let (source, chosen) = try scratchFiles(home)
            let existing = chosen.appendingPathComponent("memo.m4a")
            try Data("mine".utf8).write(to: existing)
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: source.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: source.path) }

            #expect(throws: (any Error).self) {
                _ = try store.copyToFreeName(source, in: chosen, expectedBytes: 14)
            }
            #expect(try Data(contentsOf: existing) == Data("mine".utf8))
            #expect(try names(chosen) == ["memo.m4a"])
        }
    }

    @Test("A copy that ends short is refused, and nothing is left in the folder")
    func shortCopyIsRefused() async throws {
        try await withScratchHome { home, store in
            let (source, chosen) = try scratchFiles(home)
            #expect(throws: SystemRecordingStore.ExportError.incomplete(copied: 14, expected: 99)) {
                _ = try store.copyToFreeName(source, in: chosen, expectedBytes: 99)
            }
            #expect(try names(chosen).isEmpty)
        }
    }

    @Test("A name taken between the copy and the move is never replaced, and the copy takes the next number")
    func nameTakenBetweenStagingAndMove() async throws {
        try await withScratchHome { home, store in
            let (source, chosen) = try scratchFiles(home)
            let intruder = chosen.appendingPathComponent("memo.m4a")
            let destination = try store.copyToFreeName(source, in: chosen, expectedBytes: 14) {
                try? Data("intruder".utf8).write(to: intruder)
            }
            #expect(destination.lastPathComponent == "memo 2.m4a")
            #expect(try Data(contentsOf: intruder) == Data("intruder".utf8))
            #expect(try Data(contentsOf: destination) == Data("invented audio".utf8))
            #expect(try names(chosen) == ["memo 2.m4a", "memo.m4a"])
        }
    }

    @Test("After a successful copy no private file remains")
    func noPrivateFileAfterSuccess() async throws {
        try await withScratchHome { home, store in
            let (source, chosen) = try scratchFiles(home)
            _ = try store.copyToFreeName(source, in: chosen, expectedBytes: 14)
            #expect(try names(chosen) == ["memo.m4a"])
        }
    }

    @Test("Numbered names keep the extension, and a name without one gets the number at the end")
    func numberedNames() {
        #expect(SystemRecordingStore.numbered("memo.m4a", 1) == "memo.m4a")
        #expect(SystemRecordingStore.numbered("memo.m4a", 2) == "memo 2.m4a")
        #expect(SystemRecordingStore.numbered("memo", 3) == "memo 3")
    }
}
