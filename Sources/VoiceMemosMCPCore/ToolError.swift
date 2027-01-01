import Foundation

public enum ToolError: Error, Equatable {
    case libraryUnreachable(LibraryLocation)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case badDate(argument: String, value: String)
    case endBeforeStart
    case tooManyIDs(asked: Int, maximum: Int)
    case notFound(ids: [String])
    case nothingExported(failed: [ExportFailure], missing: [String], folder: String)
    case noFolderChosen
    case storeFailure(String)
    case unknownTool(String)
    case unknownArguments([String], allowed: [String])
    case timedOut(seconds: Int, mayHaveWritten: Bool, remedy: TimeoutRemedy)
    case libraryScanTimedOut

    static let detailWidth = 300
    static let listedCount = 5

    var touched: [TouchedObject] {
        switch self {
        case .notFound(let ids):
            return ids.map(Self.touched(id:))
        case .nothingExported(let failed, let missing, _):
            return failed.map { TouchedObject(name: $0.name, identifier: $0.id) }
                + missing.map(Self.touched(id:))
        default:
            return []
        }
    }

    private static func touched(id: String) -> TouchedObject {
        TouchedObject(name: (id as NSString).lastPathComponent, identifier: id)
    }

    public var message: String {
        switch self {
        case .libraryUnreachable(let location):
            return Self.libraryMessage(location)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArguments(let names, let allowed):
            let shown = names.prefix(3).map { "'\(ToolStandard.echo($0))'" }.joined(separator: ", ")
            let more = names.count > 3 ? " and \(names.count - 3) more" : ""
            let list = allowed.isEmpty ? "none" : allowed.joined(separator: ", ")
            return "Not an argument of this tool: \(shown)\(more). Allowed: \(list)."

        case .endBeforeStart:
            return "to_date is before from_date. A date range cannot end before it begins."

        case .timedOut(let seconds, let mayHaveWritten, let remedy):
            guard mayHaveWritten else {
                let abandoned = """
                    The call did not finish within \(seconds) seconds and was abandoned. This \
                    call only reads, so nothing was changed.
                    """
                switch remedy {
                case .none:
                    return abandoned
                case .fewerIDs:
                    return abandoned + """


                        Ask for fewer ids.
                        """
                case .narrowerListing:
                    return abandoned + """


                        Try again with a narrower listing: a smaller limit, or from_date, \
                        to_date, folder or file_name_contains.
                        """
                }
            }
            return """
                The call did not finish within \(seconds) seconds and was abandoned. Copies may \
                still have been written, whole or in part, in the folder chosen last, which voicememos_status names.

                Look there before asking again, then ask for fewer ids: repeating the call \
                does not overwrite a copy, it writes another with a number in its name.
                """

        case .libraryScanTimedOut:
            return """
                Walking the recording library took too long to find every id that was asked \
                for, so none could be told apart from a recording that does not exist.

                Ask for fewer ids, or list the recordings first with from_date and to_date \
                to confirm the ids.
                """

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use one of:
                \(DateParsing.acceptedForms)
                """

        case .tooManyIDs(let asked, let maximum):
            return """
                \(asked) ids were given; this tool takes at most \(maximum) per call.

                Split the list and call again.
                """

        case .notFound(let ids):
            return """
                No recording matches:

                \(Self.listed(ids))

                An id is the file's path relative to the library root, exactly as
                voicememos_list prints it. Renaming or moving a recording changes its id,
                so list again rather than reusing one from an earlier conversation.
                """

        case .nothingExported(let failed, let missing, let folder):
            var sections = ["No recording was copied."]
            if !failed.isEmpty { sections.append("Not copied:\n\(Self.listed(failed))") }
            if !missing.isEmpty { sections.append("Not found:\n\(Self.listed(missing))") }
            sections.append(
                """
                Copies go into '\(ToolStandard.echo(folder))', the folder chosen last. If macOS refused it, look at \
                whether it is locked, and at System Settings → Privacy & Security → Files & Folders. \
                \(ToolCatalog.prefix)\(ChosenFolders.toolSuffix) lets the person choose another.
                """)
            return sections.joined(separator: "\n\n")

        case .noFolderChosen:
            return ChosenFolders.noneChosen(prefix: ToolCatalog.prefix)

        case .storeFailure(let detail):
            return "The recording library returned an error: \(detail.prefix(Self.detailWidth))"
        }
    }

    static func listed(_ ids: [String]) -> String {
        counted(ids.map { ToolStandard.echo($0) })
    }

    static func listed(_ failures: [ExportFailure]) -> String {
        counted(failures.map {
            "\(ToolStandard.echo($0.name)) [\(ToolStandard.echo($0.id))] — \($0.reason.prefix(detailWidth))"
        })
    }

    private static func counted(_ lines: [String]) -> String {
        let more = lines.count > listedCount ? ["and \(lines.count - listedCount) more"] : []
        return (lines.prefix(listedCount) + more).map { "  \($0)" }.joined(separator: "\n")
    }

    static let grantSteps = """
          macOS keeps this folder closed by its own policy for Voice Memos' data. An entry for it \
        under Privacy & Security → Files & Folders is recorded but not honoured: macOS 27.3 refuses \
        it with "Service Policy". The only switch that opens it is Full Disk Access:
          1. Open System Settings → Privacy & Security → Full Disk Access.
          2. Add "apple-voicememos-mcp" with the + button and turn it on.
          The App Sandbox still limits this server to the recordings folder, the folders you choose and its \
        log, whatever Full Disk Access allows. It takes effect at once.
        """

    static func libraryMessage(_ location: LibraryLocation) -> String {
        let verdict: String
        switch location.state {
        case .missing: verdict = "does not exist"
        case .present: verdict = "exists; whether it can be read has not been tried"
        case .refused: verdict = "exists but macOS refused to open it"
        case .readable: verdict = "can be read"
        }
        return """
            The Voice Memos library cannot be read:

              \(location.path)
              \(verdict)

            \(location.state == .missing
                ? "Voice Memos creates it the first time it is opened on this Mac."
                : "Access to another app's data is given by you:\n\n\(Self.grantSteps)")
            """
    }
}

public enum TimeoutRemedy: Sendable, Equatable {
    case none
    case fewerIDs
    case narrowerListing
}
