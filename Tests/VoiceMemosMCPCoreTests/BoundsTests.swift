import Foundation
import Testing

@testable import VoiceMemosMCPCore

@Suite("Bounds")
struct BoundsTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func call(
        _ name: String, _ arguments: [String: Value] = [:], store: FakeRecordingStore,
        configuration: Configuration = Configuration()
    ) async -> (text: String, isError: Bool) {
        let tools = VoiceMemosTools(
            store: store, calendar: Fixtures.calendar, configuration: configuration)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else { return ("(no text)", true) }
        return (text, result.isError)
    }

    private static func library(_ count: Int) -> [RecordingDetail] {
        (0..<count).map { index in
            let stem = String(format: "%04d ", index)
            let id = "Invented folder/" + stem + String(repeating: "i", count: 79 - stem.count) + ".m4a"
            return Fixtures.recording(
                id: id, name: stem + String(repeating: "n", count: 300 - stem.count),
                created: Fixtures.date(2026, 1, 1).addingTimeInterval(Double(index) * 60),
                folder: "Invented folder")
        }
    }

    private func ids(_ recordings: [RecordingDetail]) -> Value {
        .array(recordings.map { .string($0.id) })
    }

    private func utf16(_ text: String) -> Int { text.utf16.count }


    @Test("The default page is about one usual page and holds the newest rows")
    func defaultListing() async {
        let store = FakeRecordingStore(recordings: Self.library(300))
        let result = await call("voicememos_list", store: store)
        #expect(!result.isError)
        #expect(result.text.hasPrefix("Showing 1–50 of 300 recordings. Pass offset=50 for the next page."))
        #expect(utf16(result.text) <= ToolStandard.usualPage * 2)
    }

    @Test("The longest page fits the longest result, however wide its rows")
    func longestListing() async {
        let store = FakeRecordingStore(recordings: Self.library(300))
        for limit in [Configuration.listLimitRange.upperBound, 5000] {
            let result = await call("voicememos_list", ["limit": .int(limit)], store: store)
            #expect(utf16(result.text) <= ToolStandard.longestResult, "limit=\(limit)")
        }
        let past = await call("voicememos_list", ["limit": .int(5000)], store: store)
        #expect(past.text.hasPrefix("limit=5000 is outside 1–100; 100 was used.\n"))
    }

    @Test("A page below the range is moved up and says so")
    func limitBelowRange() async {
        let store = FakeRecordingStore(recordings: Self.library(5))
        let result = await call("voicememos_list", ["limit": .int(0), "offset": .int(-3)], store: store)
        #expect(result.text.hasPrefix("limit=0 is outside 1–100; 1 was used.\noffset=-3 is outside 0–10000000; 0 was used.\n"))
        #expect(result.text.contains("Showing 1–1 of 5 recordings. Pass offset=1 for the next page."))
    }

    @Test("The second page starts where the first ended and the last says that is all")
    func pagesChain() async {
        let library = Self.library(7)
        let store = FakeRecordingStore(recordings: library)
        let newestFirst = library.reversed().map(\.id)
        for offset in [0, 3, 6] {
            let page = await call(
                "voicememos_list", ["limit": .int(3), "offset": .int(offset)], store: store)
            let shown = library.map(\.id).filter { page.text.contains($0) }
            #expect(Set(shown) == Set(newestFirst.dropFirst(offset).prefix(3)), "offset=\(offset)")
            if offset == 3 {
                #expect(page.text.hasPrefix("Showing 4–6 of 7 recordings. Pass offset=6 for the next page."))
            }
            if offset == 6 {
                #expect(page.text.hasPrefix("Showing 7–7 of 7 recordings. That is all."))
            }
        }
    }

    @Test("Recordings made at the same instant are ordered by id")
    func noTies() async {
        let same = Fixtures.date(2026, 3, 3, 10, 0)
        let store = FakeRecordingStore(
            recordings: ["b.m4a", "c.m4a", "a.m4a"].map {
                Fixtures.recording(id: $0, name: $0, created: same)
            })
        let result = await call("voicememos_list", store: store)
        let positions = ["a.m4a", "b.m4a", "c.m4a"].map { result.text.range(of: "  \($0)")!.lowerBound }
        #expect(positions == positions.sorted())
    }

    @Test("A clipped name is announced only when one was clipped, and voicememos_get reads it whole")
    func clippedName() async throws {
        let long = await call("voicememos_list", ["limit": .int(2)], store: FakeRecordingStore(recordings: Self.library(3)))
        #expect(long.text.contains(
            "Name is clipped to 80 characters in each row. Read one in full with voicememos_get."))
        #expect(!long.text.contains(String(repeating: "n", count: 81)))

        let short = await call("voicememos_list", store: FakeRecordingStore())
        #expect(!short.text.contains("clipped"))

        let library = Self.library(1)
        let whole = await call("voicememos_get", ["ids": ids(library)], store: FakeRecordingStore(recordings: library))
        #expect(whole.text.contains(library[0].name))
    }

    @Test("A scan that stopped early is announced before the data")
    func scanStopped() async {
        let store = FakeRecordingStore()
        store.scanStoppedAfter = 3
        let result = await call("voicememos_list", store: store)
        #expect(result.text.hasPrefix(
            "The scan stopped after 3 recordings; more may exist. Narrow by folder, file_name_contains, from_date or to_date."))
    }

    @Test("The date filters are inclusive, refuse what does not exist and an end before the start")
    func dateEdges() async {
        let store = FakeRecordingStore()
        let included = await call("voicememos_list", ["from_date": .string("2026-08-07"), "to_date": .string("2026-08-07T18:15")], store: store)
        #expect(included.text.contains("Shopping list"))
        let excluded = await call("voicememos_list", ["from_date": .string("2026-08-07"), "to_date": .string("2026-08-07T18:14")], store: store)
        #expect(!excluded.text.contains("Shopping list"))

        let onlyFrom = await call("voicememos_list", ["from_date": .string("2026-08-08")], store: store)
        #expect(onlyFrom.text.contains("Half-asleep idea") && !onlyFrom.text.contains("Quarterly"))

        let impossible = await call("voicememos_list", ["to_date": .string("2026-02-30")], store: store)
        #expect(impossible.isError && impossible.text.contains("not a date this server accepts"))

        let backwards = await call("voicememos_list", ["from_date": .string("2026-08-08"), "to_date": .string("2026-08-07")], store: store)
        #expect(backwards.isError)
        #expect(backwards.text == "to_date is before from_date. A date range cannot end before it begins.")
    }

    @Test("An argument the tool does not declare fails clearly and a wrong type is refused")
    func refusals() async {
        let store = FakeRecordingStore()
        let old = await call("voicememos_list", ["created_after": .string("2026-08-01")], store: store)
        #expect(old.isError)
        #expect(old.text.hasPrefix("Not an argument of this tool: 'created_after'. Allowed: file_name_contains, folder, from_date, limit, offset, to_date."))

        let wrongType = await call("voicememos_list", ["limit": .string("ten")], store: store)
        #expect(wrongType.isError)
        #expect(wrongType.text == "Argument 'limit' is not valid: a whole number was expected")

        let wrongText = await call("voicememos_list", ["folder": .int(4)], store: store)
        #expect(wrongText.text == "Argument 'folder' is not valid: text was expected")

        let longName = String(repeating: "x", count: 500)
        let tool = await call(longName, store: store)
        #expect(tool.isError && utf16(tool.text) < 200)
        let argument = await call("voicememos_status", [longName: .bool(true)], store: store)
        #expect(argument.isError && utf16(argument.text) < 300)
    }


    @Test("voicememos_get takes the most ids it advertises and refuses one more")
    func getBound() async {
        let library = Self.library(Configuration.maximumIDs + 1)
        let store = FakeRecordingStore(recordings: library)
        let atMaximum = await call("voicememos_get", ["ids": ids(Array(library.prefix(Configuration.maximumIDs)))], store: store)
        #expect(!atMaximum.isError)
        #expect(utf16(atMaximum.text) <= ToolStandard.longestResult)

        let past = await call("voicememos_get", ["ids": ids(library)], store: store)
        #expect(past.isError)
        #expect(past.text.hasPrefix("11 ids were given; this tool takes at most 10 per call."))
    }

    @Test("A long list of missing ids is cut to a few with the count of the others")
    func missingIDsAreCut() async {
        let asked = (0..<10).map { Value.string("missing-\($0)-" + String(repeating: "z", count: 200) + ".m4a") }
        let result = await call("voicememos_get", ["ids": .array(asked)], store: FakeRecordingStore())
        #expect(result.isError)
        #expect(result.text.contains("and \(asked.count - ToolError.listedCount) more"))
        #expect(utf16(result.text) < 1500)
    }


    @Test("voicememos_export takes the most ids it advertises and refuses one more")
    func exportBound() async {
        let library = Self.library(Configuration.maximumIDs + 1)
        let store = FakeRecordingStore(recordings: library)
        let atMaximum = await call(
            "voicememos_export", ["ids": ids(Array(library.prefix(Configuration.maximumIDs)))],
            store: store)
        #expect(!atMaximum.isError)
        #expect(utf16(atMaximum.text) <= ToolStandard.longestResult)

        let past = await call("voicememos_export", ["ids": ids(library)], store: store)
        #expect(past.isError)
        #expect(past.text.hasPrefix("11 ids were given; this tool takes at most 10 per call."))
    }

    @Test("A long list of failures is cut to a few with the count of the others")
    func failuresAreCut() async {
        let library = Self.library(8)
        let store = FakeRecordingStore(recordings: library)
        store.unexportable = Set(library.map(\.id))
        let result = await call("voicememos_export", ["ids": ids(library)], store: store)
        #expect(result.isError)
        #expect(result.text.contains("and \(library.count - ToolError.listedCount) more"))
        #expect(utf16(result.text) < 3000)
    }

    @Test("A setting is moved into its range")
    func settingsAreClamped() {
        let high = Configuration.parse(["--list-limit", "5000"])
        #expect(high.listLimit == Configuration.listLimitRange.upperBound)
        let low = Configuration.parse(["--list-limit", "0"])
        #expect(low.listLimit == Configuration.listLimitRange.lowerBound)
        let unset = Configuration.parse(["--list-limit", "${user_config.list_limit}"])
        #expect(unset.listLimit == Configuration.defaultListLimit)
        #expect(Configuration.parse([]).listLimit == Configuration.defaultListLimit)
    }

    @Test("Every deadline sits inside the time limit a call may take")
    func deadlines() {
        #expect(Configuration.timeout < ToolStandard.timeLimit)
        #expect(Configuration.scanTime < Configuration.timeout)
    }


    @Test("No instructions or description is longer than a client reads")
    func textsAreShortEnough() {
        var widest = Configuration()
        widest.listLimit = Configuration.listLimitRange.upperBound
        for configuration in [Configuration(), widest] {
            #expect(
                ToolStandard.overlongTexts(
                    instructions: VoiceMemosMCPServer.instructions,
                    catalog: ToolCatalog.all(configuration)).isEmpty)
        }
    }

    @Test("Descriptions and schemas state the bounds the code enforces")
    func descriptionsStateTheBounds() throws {
        var configuration = Configuration()
        configuration.listLimit = 7
        let tools = ToolCatalog.all(configuration)
        func tool(_ name: String) throws -> (description: String, properties: [String: Value]) {
            let tool = try #require(tools.first { $0.name == name })
            return (
                tool.description ?? "",
                tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]
            )
        }
        func bound(_ properties: [String: Value], _ name: String, _ key: String) -> Int? {
            properties[name]?.objectValue?[key]?.intValue
        }

        let list = try tool("voicememos_list")
        #expect(list.description.contains("A page holds 7 recordings unless limit says otherwise, newest first"))
        #expect(list.description.contains("cut to \(Configuration.listNameWidth) characters"))
        #expect(bound(list.properties, "limit", "maximum") == Configuration.listLimitRange.upperBound)
        #expect(bound(list.properties, "limit", "default") == 7)
        #expect(bound(list.properties, "offset", "maximum") == Configuration.offsetRange.upperBound)

        for name in ["voicememos_get", "voicememos_export"] {
            let found = try tool(name)
            #expect(found.description.contains("one to \(Configuration.maximumIDs) recordings"), "\(name)")
            #expect(bound(found.properties, "ids", "maxItems") == Configuration.maximumIDs, "\(name)")
        }

        let status = try tool("voicememos_status")
        #expect(status.description.contains("the most ids a call takes"))
    }

    @Test("The manifest and the README state the figures the code enforces")
    func prosePointsAtTheCode() throws {
        let manifest = try manifestJSON()
        let readme = try String(
            contentsOf: Self.root.appendingPathComponent("README.md"), encoding: .utf8
        ).replacingOccurrences(of: "\n", with: " ")
        let configuration = try #require(manifest["user_config"] as? [String: [String: Any]])
        #expect(Set(configuration.keys) == ["list_limit"])
        let page = try #require(configuration["list_limit"]?["description"] as? String)
        #expect(page.contains("from \(Configuration.listLimitRange.lowerBound) to \(Configuration.listLimitRange.upperBound)"))
        #expect(page.contains("lowered to \(Configuration.listLimitRange.upperBound)"))
        #expect(configuration["list_limit"]?["default"] as? Int == Configuration.defaultListLimit)
        let tools = try #require(manifest["tools"] as? [[String: Any]])
        for name in ["voicememos_get", "voicememos_export"] {
            let text = try #require(tools.first { $0["name"] as? String == name }?["description"] as? String)
            #expect(text.contains("1 to \(Configuration.maximumIDs) recordings"), "\(name)")
        }

        #expect(readme.contains("one to \(Configuration.maximumIDs) recordings"))
        #expect(readme.contains("walk in \(Configuration.scanTime.components.seconds) seconds"))
        #expect(readme.contains("past \(Configuration.scanLimit) matches"))
    }

    private func manifestJSON() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appendingPathComponent("extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }


    private func withLibrary(_ files: [(path: String, date: Date)], _ body: (URL) throws -> Void) throws {
        let root = Fixtures.scratchDirectory("voicememos-walk")
        defer { try? FileManager.default.removeItem(at: root) }
        try Fixtures.emptyFiles(files, under: root)
        try body(root)
    }

    @Test("A walk stops at its ceiling, says so, and orders what it found newest first, then by id")
    func walkCeiling() throws {
        let older = Fixtures.date(2026, 5, 1, 9, 0)
        let same = Fixtures.date(2026, 5, 2, 9, 0)
        let newest = Fixtures.date(2026, 5, 3, 9, 0)
        let files = [
            ("b.m4a", same), ("d.m4a", older), ("a.m4a", same), ("c.m4a", newest),
            ("notes.txt", newest),
        ]
        try withLibrary(files) { root in
            let store = SystemRecordingStore(home: root)
            let all = try store.walk(root, limit: 10, budget: .seconds(60)) { _, _ in true }
            #expect(all.stop == nil)
            #expect(all.entries.map(\.relativePath) == ["c.m4a", "a.m4a", "b.m4a", "d.m4a"])

            let capped = try store.walk(root, limit: 3, budget: .seconds(60)) { _, _ in true }
            #expect(capped.stop == .ceiling)
            #expect(capped.entries.count == 3)

            let exact = try store.walk(root, limit: 4, budget: .seconds(60)) { _, _ in true }
            #expect(exact.stop == nil)

            let narrowed = try store.walk(root, limit: 1, budget: .seconds(60)) { path, _ in path == "a.m4a" }
            #expect(narrowed.stop == nil && narrowed.entries.map(\.relativePath) == ["a.m4a"])
        }
    }

    @Test("A walk that runs out of time says so, and one asked for ids ends when it has them")
    func walkTime() throws {
        let date = Fixtures.date(2026, 5, 1)
        try withLibrary([("a.m4a", date), ("b.m4a", date), ("sub/c.m4a", date)]) { root in
            let store = SystemRecordingStore(home: root)
            let late = try store.walk(root, limit: 10, budget: .zero) { _, _ in true }
            #expect(late.stop == .time)

            let found = try store.walk(root, limit: .max, budget: .seconds(60), stopAfter: 1) { path, _ in
                path == "sub/c.m4a"
            }
            #expect(found.stop == nil && found.entries.map(\.relativePath) == ["sub/c.m4a"])
        }
    }
}
