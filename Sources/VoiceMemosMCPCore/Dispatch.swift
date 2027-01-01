import Foundation

struct ToolResult: Sendable {
    let text: String
    let objects: [TouchedObject]
}

public struct VoiceMemosTools: ToolHandler {
    private let store: any RecordingStore
    private let calendar: Calendar
    private let configuration: Configuration
    private let format: Format
    private let timeout: Duration

    public init(
        store: any RecordingStore,
        calendar: Calendar = .current,
        configuration: Configuration = Configuration(),
        timeout: Duration = Configuration.timeout
    ) {
        self.timeout = timeout
        self.store = store
        self.calendar = calendar
        self.configuration = configuration
        self.format = Format(calendar: calendar)
    }

    public func handle(_ parameters: ToolCall) async -> ToolOutput {
        let started = ContinuousClock.now
        let tool = ToolCatalog.all(configuration).first { $0.name == parameters.name }
        let writes = tool?.annotations.readOnlyHint == false
        let remedy = tool.map(Self.remedy(for:)) ?? .none
        let outcome = await Deadline.run(within: timeout) {
            do {
                return Result<ToolResult, any Error>.success(try await run(parameters))
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let result)?:
            return ToolOutput(text: result.text, objects: result.objects)
        case .failure(let error)?:
            return failure(error, tool: parameters.name, since: started)
        case nil:
            return failure(
                ToolError.timedOut(
                    seconds: Int(timeout.components.seconds), mayHaveWritten: writes, remedy: remedy),
                tool: parameters.name, since: started)
        }
    }

    private func failure(_ error: any Error, tool: String, since started: ContinuousClock.Instant)
        -> ToolOutput
    {
        Diagnostics.toolFailed(tool, error: error, since: started)
        let message =
            (error as? ToolError)?.message
            ?? ToolError.storeFailure(error.localizedDescription).message
        return ToolOutput(
            failure: Diagnostics.kind(of: error), text: message,
            objects: (error as? ToolError)?.touched ?? [])
    }

    private func run(_ parameters: ToolCall) async throws -> ToolResult {
        guard let tool = ToolCatalog.all(configuration).first(where: { $0.name == parameters.name })
        else { throw ToolError.unknownTool(parameters.name) }
        let arguments = try Arguments(
            parameters.arguments, calendar: calendar, allowed: ToolCatalog.argumentNames(of: tool))

        switch parameters.name {
        case ToolCatalog.statusName:
            return ToolResult(
                text: format.status(
                    store.library(), folders: store.folders,
                    binaryPath: Self.binaryPath, configuration: configuration),
                objects: [])

        case ToolCatalog.listName:
            return try await list(arguments)

        case ToolCatalog.getName:
            return try await get(arguments)

        case ToolCatalog.exportName:
            return try await export(arguments)

        default:
            throw ToolError.unknownTool(parameters.name)
        }
    }


    private func list(_ arguments: Arguments) async throws -> ToolResult {
        var query = RecordingQuery()
        query.fileNameContains = try arguments.optionalString("file_name_contains")
        query.folder = try arguments.optionalString("folder")
        let from = try arguments.optionalDate("from_date")
        let to = try arguments.optionalDate("to_date")
        let end = to?.endExclusive(calendar: calendar)
        if let from, let end, end <= from.date { throw ToolError.endBeforeStart }
        query.createdAtOrAfter = from?.date
        query.createdBefore = end
        let page = try arguments.page(
            defaultLimit: configuration.listLimit, limits: Configuration.listLimitRange)
        query.limit = page.limit
        query.offset = page.offset

        let found = try await store.list(query)
        let stopped = found.scanStoppedAfter.map {
            Notice.scanStopped(
                after: $0, things: "recordings", narrowBy: "folder, file_name_contains, from_date or to_date")
        }

        var listed: [RecordingSummary] = []
        let text = ToolStandard.fitting(page.limit) { size in
            let shown = Array(found.results.prefix(size))
            listed = shown
            var notices = arguments.notices + [stopped].compactMap { $0 }
            if let position = Notice.page(
                offset: page.offset, count: shown.count, total: found.total, things: "recordings")
            {
                notices.append(position)
            }
            if shown.contains(where: { $0.name.count > Configuration.listNameWidth }) {
                notices.append(
                    Notice.clipped(
                        field: "Name", width: Configuration.listNameWidth, tool: ToolCatalog.getName))
            }
            return ToolStandard.withNotices(
                notices,
                format.listing(
                    shown, total: found.total, libraryPath: found.libraryPath, from: from, to: to))
        }
        return ToolResult(
            text: text,
            objects: listed.map {
                TouchedObject(name: format.personName($0.name, created: $0.created), identifier: $0.id)
            })
    }

    private func get(_ arguments: Arguments) async throws -> ToolResult {
        let ids = try arguments.uniqueIdentifiers("ids", count: Configuration.idsRange)
        let (found, missing) = try await resolve(ids)
        return ToolResult(text: format.details(found, missing: missing), objects: objects(of: found))
    }

    private func objects(of recordings: [RecordingDetail]) -> [TouchedObject] {
        recordings.map {
            TouchedObject(name: format.personName($0.name, created: $0.created), identifier: $0.id)
        }
    }

    private func export(_ arguments: Arguments) async throws -> ToolResult {
        let ids = try arguments.uniqueIdentifiers("ids", count: Configuration.idsRange)
        guard let folder = store.folders.destination else { throw ToolError.noFolderChosen }
        let (found, missing) = try await resolve(ids)

        var exported: [(recording: RecordingDetail, file: ExportedFile)] = []
        var failures: [ExportFailure] = []
        for recording in found {
            try Task.checkCancellation()
            do {
                exported.append((recording, try await store.export(recording, into: folder)))
            } catch {
                failures.append(
                    ExportFailure(
                        id: recording.id,
                        name: format.personName(recording.name, created: recording.created),
                        reason: error.localizedDescription))
            }
        }
        guard !exported.isEmpty else {
            throw ToolError.nothingExported(failed: failures, missing: missing, folder: folder.path)
        }
        return ToolResult(
            text: format.exported(exported, failures: failures, missing: missing),
            objects: objects(of: exported.map(\.recording)))
    }

    private func resolve(_ ids: [String]) async throws -> (found: [RecordingDetail], missing: [String]) {
        let found = try await store.fetch(ids: ids)
        let resolved = Set(found.map(\.id))
        let missing = ids.filter { !resolved.contains($0) }
        guard !found.isEmpty else { throw ToolError.notFound(ids: missing) }
        return (found, missing)
    }

    static func remedy(for tool: Tool) -> TimeoutRemedy {
        let taken = ToolCatalog.argumentNames(of: tool)
        if taken.contains("ids") { return .fewerIDs }
        if taken.contains("limit") { return .narrowerListing }
        return .none
    }

    static var binaryPath: String {
        CommandLine.arguments.first.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            ?? "(unknown)"
    }
}
