import Foundation
import Synchronization
import Testing

@testable import VoiceMemosMCPCore

@Suite("Tool dispatch")
struct VoiceMemosToolsTests {

    private func call(
        _ name: String, _ arguments: [String: Value] = [:],
        store: FakeRecordingStore = FakeRecordingStore(),
        configuration: Configuration = Configuration(),
        timeout: Duration = Configuration.timeout
    ) async -> (text: String, isError: Bool, output: ToolOutput) {
        let tools = VoiceMemosTools(
            store: store, calendar: Fixtures.calendar, configuration: configuration,
            timeout: timeout)
        let result = await tools.handle(.init(name: name, arguments: arguments))
        guard case .text(let text) = result.content.first else {
            return ("(no text content)", true, result)
        }
        return (text, result.isError, result)
    }

    @Test("Every tool has a unique name, title and description")
    func catalogueIsWellFormed() {
        let names = ToolCatalog.all().map(\.name)
        #expect(names.count == Set(names).count)
        #expect(names.count == 5)
        for tool in ToolCatalog.all() {
            #expect(tool.description?.isEmpty == false, "\(tool.name) has no description")
            #expect(tool.title?.isEmpty == false, "\(tool.name) has no title")
        }
    }

    @Test("Every tool declares its effect and the kind of object, and only the export creates")
    func effectsAreDeclared() {
        let kinds = [
            "voicememos_status": ("library", ToolEffect.read),
            "voicememos_choose_folder": ("folder access", .update),
            "voicememos_list": ("recording", .read),
            "voicememos_get": ("recording", .read),
            "voicememos_export": ("recording copy", .create),
        ]
        for tool in ToolCatalog.all() {
            #expect(tool.objectKind == kinds[tool.name]?.0, "\(tool.name)")
            #expect(tool.effect == kinds[tool.name]?.1, "\(tool.name)")
            #expect(tool.unconfirmedBecause == nil, "\(tool.name)")
        }
    }

    @Test("Annotations say only the export and the folder choice change anything, and neither destroys or overwrites")
    func annotationsAreHonest() {
        let reads = ["voicememos_status", "voicememos_list", "voicememos_get"]
        for tool in ToolCatalog.all() {
            #expect(tool.annotations.readOnlyHint == reads.contains(tool.name), "\(tool.name)")
            #expect(tool.annotations.destructiveHint == false, "\(tool.name)")
            #expect(tool.annotations.idempotentHint == (tool.name != "voicememos_export"), "\(tool.name)")
            let hasVerb = ["create_", "update_", "delete_"].contains {
                tool.name.contains($0)
            }
            #expect(!hasVerb, "\(tool.name) implies something this server does not do")
        }
    }

    @Test("No property declares its type as a union")
    func schemasDeclareScalarTypes() {
        func walk(_ value: Value, path: String) {
            guard let node = value.objectValue else { return }
            if let declared = node["type"] {
                #expect(
                    declared.stringValue != nil,
                    "\(path): type must be a single string, not a union")
            }
            for (key, child) in node["properties"]?.objectValue ?? [:] {
                walk(child, path: "\(path).\(key)")
            }
            if let items = node["items"] { walk(items, path: "\(path)[]") }
        }
        for tool in ToolCatalog.all() { walk(tool.inputSchema, path: tool.name) }
    }

    @Test("Advertised limits come from the live configuration")
    func catalogueReflectsConfiguration() throws {
        var configuration = Configuration()
        configuration.listLimit = 7
        let list = try #require(ToolCatalog.all(configuration).first { $0.name == "voicememos_list" })
        let limit = list.inputSchema.objectValue?["properties"]?.objectValue?["limit"]?.objectValue
        #expect(limit?["default"]?.intValue == 7)
    }

    @Test("Status reports the library and the folder copies go to, and never opens the library")
    func statusReportsLibrary() async {
        let store = FakeRecordingStore()
        let result = await call("voicememos_status", store: store)
        #expect(!result.isError)
        #expect(result.text.contains(Fixtures.libraryPath))
        #expect(result.text.contains("present, access not tried"))
        #expect(result.text.contains("/invented/Chosen"))
        #expect(result.text.contains(ToolError.grantSteps))
        #expect(store.opened == 0)
        #expect(result.output.objects.isEmpty)
        #expect(result.output.failure == nil)
    }

    @Test("Status says what to grant when the library cannot be read")
    func statusReportsUnreachableLibrary() async {
        let store = FakeRecordingStore(location: Fixtures.unreachableLocation)
        let result = await call("voicememos_status", store: store)
        #expect(!result.isError)
        #expect(result.text.contains("refused by macOS"))
        #expect(result.text.contains(ToolError.grantSteps))
    }

    @Test("Status says when the library does not exist")
    func statusReportsMissingLibrary() async {
        let store = FakeRecordingStore(location: Fixtures.missingLocation)
        let result = await call("voicememos_status", store: store)
        #expect(result.text.contains("missing"))
        #expect(result.text.contains("does not exist"))
    }

    @Test("Listing returns one line per recording, newest first")
    func listReturnsRows() async throws {
        let result = await call("voicememos_list")
        #expect(!result.isError)
        let ideaLine = result.text.range(of: "Half-asleep idea")
        let quarterlyLine = result.text.range(of: "Quarterly review notes")
        #expect(ideaLine != nil && quarterlyLine != nil)
        #expect(ideaLine!.lowerBound < quarterlyLine!.lowerBound)
        #expect(result.text.contains("1:02:05"))
        #expect(result.output.count == 3)
        #expect(
            result.output.objects.first
                == TouchedObject(
                    name: "Half-asleep idea (Sat 08 Aug 2026 22:00)", identifier: "Ideas/20260808 220000.m4a"))
        #expect(result.text.contains("3 recordings"))
        #expect(!result.text.contains("Showing"))
        let lines = result.text.split(separator: "\n")
        let idea = try #require(lines.first { $0.contains("Half-asleep idea") })
        let shopping = try #require(lines.first { $0.contains("Shopping list") })
        #expect(idea.hasSuffix("  Ideas"))
        #expect(shopping.hasSuffix("  (root)"))
    }

    @Test("The page size of the extension's setting is the default page, and limit overrides it")
    func listLimitSettingIsTheDefaultPage() async {
        var configuration = Configuration()
        configuration.listLimit = 2
        let page = await call("voicememos_list", configuration: configuration)
        #expect(page.text.hasPrefix("Showing 1–2 of 3 recordings. Pass offset=2 for the next page."))
        let wider = await call("voicememos_list", ["limit": .int(3)], configuration: configuration)
        #expect(!wider.text.contains("Showing"))
    }

    @Test("Filters narrow the listing")
    func listFilters() async {
        let byName = await call("voicememos_list", ["file_name_contains": .string("181500")])
        #expect(byName.text.contains("Shopping list"))
        #expect(!byName.text.contains("Quarterly"))
        let byTitle = await call("voicememos_list", ["file_name_contains": .string("shopping")])
        #expect(byTitle.text.contains("No recordings match."))

        let byFolder = await call("voicememos_list", ["folder": .string("Ideas")])
        #expect(byFolder.text.contains("Half-asleep idea"))
        #expect(!byFolder.text.contains("Shopping list"))

        let byDate = await call(
            "voicememos_list",
            ["from_date": .string("2026-08-07"), "to_date": .string("2026-08-07")])
        #expect(byDate.text.contains("Shopping list"))
        #expect(!byDate.text.contains("Half-asleep idea"))
        #expect(!byDate.text.contains("Quarterly"))
    }

    @Test("to_date given as a plain day includes that whole day")
    func rangeEndCoversTheDay() async {
        let result = await call(
            "voicememos_list",
            ["from_date": .string("2026-08-08"), "to_date": .string("2026-08-08")])
        #expect(result.text.contains("Half-asleep idea"))
    }

    @Test("A truncated listing says what it withheld")
    func listReportsTruncation() async {
        let result = await call("voicememos_list", ["limit": .int(1)])
        #expect(result.text.contains("Showing 1–1 of 3"))
    }

    @Test("A page past the end says so instead of looking empty")
    func listReportsEmptyPage() async {
        let result = await call("voicememos_list", ["offset": .int(99)])
        #expect(result.text.contains("Showing 0 of 3 recordings: offset=99 is past the end."))
    }

    @Test("An unreachable library explains the one folder to grant")
    func listReportsUnreachableLibrary() async {
        let store = FakeRecordingStore(location: Fixtures.unreachableLocation)
        let result = await call("voicememos_list", store: store)
        #expect(result.isError)
        #expect(result.output.failure == "ToolError.libraryUnreachable")
        #expect(result.output.objects.isEmpty)
        #expect(result.text.contains(ToolError.grantSteps))
        #expect(ToolError.grantSteps.contains("Full Disk Access"))
        #expect(ToolError.grantSteps.contains("not honoured"))
        #expect(!ToolError.grantSteps.lowercased().contains("choose allow"))
        #expect(!result.text.contains("Recording library folder"))
    }

    @Test("A bad date names all three accepted forms")
    func listRejectsBadDate() async {
        let result = await call("voicememos_list", ["from_date": .string("last tuesday")])
        #expect(result.isError)
        #expect(result.text.contains("2026-08-12T09:00:00+02:00"))
    }


    @Test("Get returns the full record for several ids at once")
    func getReturnsDetails() async {
        let result = await call(
            "voicememos_get",
            ["ids": .array([.string("Ideas/20260808 220000.m4a"), .string("20260807 181500.m4a")])]
        )
        #expect(!result.isError)
        #expect(result.text.contains("/invented/Recordings/Ideas/20260808 220000.m4a"))
        #expect(result.text.contains("com.apple.m4a-audio"))
        #expect(result.text.contains("512 kB"))
        #expect(
            result.output.objects.map(\.name) == [
                "Half-asleep idea (Sat 08 Aug 2026 22:00)", "Shopping list (Fri 07 Aug 2026 18:15)",
            ])
    }

    @Test("Get reports ids that matched nothing alongside the ones that did")
    func getReportsMissing() async {
        let result = await call(
            "voicememos_get",
            ["ids": .array([.string("20260807 181500.m4a"), .string("nope.m4a")])])
        #expect(!result.isError)
        #expect(result.text.contains("Shopping list"))
        #expect(result.text.contains("Not found:\n  nope.m4a"))
    }

    @Test("Get with no match at all is an error that explains what an id is")
    func getWithNoMatchesFails() async {
        let result = await call("voicememos_get", ["ids": .array([.string("nope.m4a")])])
        #expect(result.isError)
        #expect(result.text.contains("path relative to the library root"))
        #expect(result.output.objects == [TouchedObject(name: "nope.m4a", identifier: "nope.m4a")])
    }

    @Test("Get requires at least one id")
    func getRequiresIDs() async {
        let result = await call("voicememos_get", ["ids": .array([])])
        #expect(result.isError)
        #expect(result.text.contains("Missing required argument 'ids'"))
    }

    @Test("A single string where an array is expected is accepted")
    func getAcceptsASingleString() async {
        let result = await call("voicememos_get", ["ids": .string("20260807 181500.m4a")])
        #expect(!result.isError)
        #expect(result.text.contains("Shopping list"))
    }


    @Test("Export copies every recording asked for and leaves the originals alone")
    func exportCopies() async {
        let store = FakeRecordingStore()
        let result = await call(
            "voicememos_export",
            ["ids": .array([.string("20260807 181500.m4a"), .string("Ideas/20260808 220000.m4a")])],
            store: store)
        #expect(!result.isError)
        #expect(store.exported == ["20260807 181500.m4a", "Ideas/20260808 220000.m4a"])
        #expect(result.text.contains("Copied 2 recordings. The originals are untouched."))
        #expect(result.text.contains("recording Shopping list (Fri 07 Aug 2026 18:15)"))
        #expect(
            result.output.objects == [
                TouchedObject(name: "Shopping list (Fri 07 Aug 2026 18:15)", identifier: "20260807 181500.m4a"),
                TouchedObject(
                    name: "Half-asleep idea (Sat 08 Aug 2026 22:00)", identifier: "Ideas/20260808 220000.m4a"),
            ])
        #expect(result.text.contains("/invented/Chosen/20260808 220000.m4a"))
    }

    @Test("A repeated id is exported once")
    func exportDeduplicates() async {
        let store = FakeRecordingStore()
        _ = await call(
            "voicememos_export",
            ["ids": .array([.string("20260807 181500.m4a"), .string("20260807 181500.m4a")])],
            store: store)
        #expect(store.exported == ["20260807 181500.m4a"])
    }

    @Test("One failure in a batch does not lose the other copies, and unknown ids are listed")
    func exportSurvivesOneFailure() async {
        let store = FakeRecordingStore()
        store.unexportable = ["Ideas/20260808 220000.m4a"]
        let result = await call(
            "voicememos_export",
            ["ids": .array([
                .string("20260807 181500.m4a"), .string("Ideas/20260808 220000.m4a"),
                .string("nope.m4a"),
            ])],
            store: store)
        #expect(!result.isError)
        #expect(store.exported == ["20260807 181500.m4a"])
        #expect(
            result.text.contains(
                "Not copied:\n  Half-asleep idea (Sat 08 Aug 2026 22:00) [Ideas/20260808 220000.m4a] — "))
        #expect(result.output.objects.map(\.identifier) == ["20260807 181500.m4a"])
        #expect(result.text.contains("Not found:\n  nope.m4a"))
    }

    @Test("A batch where nothing is copied is an error naming every failure, the folder and how to choose another")
    func exportFailsWhenNothingCopied() async {
        let store = FakeRecordingStore()
        store.unexportable = ["20260807 181500.m4a"]
        let result = await call(
            "voicememos_export",
            ["ids": .array([.string("20260807 181500.m4a")])], store: store)
        #expect(result.isError)
        #expect(result.text.contains("No recording was copied."))
        #expect(
            result.output.objects == [
                TouchedObject(name: "Shopping list (Fri 07 Aug 2026 18:15)", identifier: "20260807 181500.m4a")
            ])
        #expect(result.text.contains("Files & Folders"))
        #expect(result.text.contains("/invented/Chosen") && result.text.contains("voicememos_choose_folder"))
    }

    @Test("With no folder chosen nothing is read or copied, and the error and the status name the tool that opens the panel")
    func exportWithoutAFolder() async {
        let store = FakeRecordingStore()
        store.folders = ChosenFolders(paths: [], canWrite: true)
        let refused = await call("voicememos_export", ["ids": .array([.string("20260807 181500.m4a")])], store: store)
        #expect(refused.isError && refused.text == ChosenFolders.noneChosen(prefix: "voicememos"))
        #expect(store.exported.isEmpty)
        let status = await call("voicememos_status", store: store)
        #expect(status.text.contains("No folder is chosen yet") && status.text.contains("voicememos_choose_folder"))
    }

    @Test("Export of an unknown id fails before anything is copied")
    func exportRejectsUnknownID() async {
        let store = FakeRecordingStore()
        let result = await call("voicememos_export", ["ids": .array([.string("nope.m4a")])], store: store)
        #expect(result.isError)
        #expect(result.text.contains("No recording matches"))
        #expect(store.exported.isEmpty)
    }

    @Test("Export refuses an argument it does not take, so no destination can be chosen")
    func exportTakesNoDestination() async {
        let store = FakeRecordingStore()
        let result = await call(
            "voicememos_export",
            ["ids": .array([.string("20260807 181500.m4a")]), "destination": .string("/tmp/x.m4a")],
            store: store)
        #expect(result.isError)
        #expect(result.text.hasPrefix("Not an argument of this tool: 'destination'. Allowed: ids."))
        #expect(store.exported.isEmpty)
    }

    @Test("An abandoned export says copies may have been written; an abandoned read says nothing changed")
    func abandonedCallsFollowTheirMarking() async {
        let store = FakeRecordingStore()
        store.exportStalls = true
        let copy = await call(
            "voicememos_export", ["ids": .array([.string("20260807 181500.m4a")])],
            store: store, timeout: .seconds(1))
        #expect(copy.isError)
        #expect(copy.output.failure == "ToolError.timedOut")
        #expect(copy.text.contains("Copies may still have been written"))
        await store.held.release()

        let reading = FakeRecordingStore()
        reading.fetchStalls = true
        let read = await call(
            "voicememos_get", ["ids": .array([.string("20260807 181500.m4a")])],
            store: reading, timeout: .seconds(1))
        #expect(read.isError)
        #expect(read.text.contains("This call only reads, so nothing was changed."))
        await reading.held.release()
    }

    @Test("An unknown tool name is refused by name")
    func unknownToolIsRefused() async {
        let result = await call("recordings_summarise")
        #expect(result.isError)
        #expect(result.text.contains("is not a tool of this server"))
    }

    @Test("The logged line of a call names the recordings and never a search text or an argument")
    func theLogHoldsNamesNotArguments() async throws {
        let lines = Mutex<[String]>([])
        let tools = VoiceMemosTools(store: FakeRecordingStore(), calendar: Fixtures.calendar)
        let handler = VoiceMemosMCPServer.handler(
            tools: tools, log: { line in lines.withLock { $0.append(line) } })
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"voicememos_list","arguments":{"file_name_contains":"secret phrase"}}}"#
        )
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"voicememos_list","arguments":{"limit":"ten"}}}"#
        )
        _ = await handler.respond(
            to: #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}},"name":"voicememos_list","arguments":{}}}"#
        )
        let written = lines.withLock { $0 }
        #expect(written.count == 3)
        #expect(written[2].contains("Half-asleep idea (Sat 08 Aug 2026 22:00)"))
        #expect(written[2].contains("Ideas/20260808 220000.m4a"))
        #expect(written.allSatisfy { !$0.contains("secret phrase") })
        #expect(written[0].contains("\"effect\":\"read\"") && written[0].contains("\"object\":\"recording\""))
        #expect(written[1].contains("\"outcome\":\"failed\"") && written[1].contains("ToolError.badArgument"))
    }
}
