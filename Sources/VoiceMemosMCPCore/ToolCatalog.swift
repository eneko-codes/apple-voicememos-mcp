import Foundation

public enum ToolCatalog {

    public static let statusName = "voicememos_status"
    public static let listName = "voicememos_list"
    public static let getName = "voicememos_get"
    public static let exportName = "voicememos_export"

    public static func all(_ configuration: Configuration = Configuration()) -> [Tool] {
        [status, list(configuration), get, export]
    }

    public static func argumentNames(of tool: Tool) -> [String] {
        (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
    }


    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func stringArray(_ description: String, count: ClosedRange<Int>) -> Value {
        .object([
            "type": .string("array"),
            "items": .object([
                "type": .string("string"), "description": .string("One recording identifier."),
            ]),
            "minItems": .int(count.lowerBound), "maxItems": .int(count.upperBound),
            "description": .string(description),
        ])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int? = nil)
        -> Value
    {
        var schema: [String: Value] = [
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
        ]
        if let def { schema["default"] = .int(def) }
        return .object(schema)
    }

    private static let dateHelp = """
        Accepts 2026-08-12 (whole day), 2026-08-12T09:00 (local time), or \
        2026-08-12T09:00:00+02:00 (explicit offset).
        """

    private static let idHelp = """
        Identifier from the id column of voicememos_list: the file's path relative to the \
        library root, such as "20260809 194500.m4a" or "Ideas/20260809 194500.m4a".
        """

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Voice Memos server status",
        description: """
            Checks whether the Voice Memos recording library, the app's private storage on \
            this Mac, exists, without opening it and without any recording. Changes nothing.

            Returns text: the library's path; its access (missing, present with access not \
            tried, or refused by macOS); the folder copies go to; the default and the largest \
            page size of voicememos_list; the most ids a call takes; the seconds a call may \
            take; this server's own path; and, when access is missing or not yet tried, the \
            steps to give it (Full Disk Access, the only switch macOS honours for this folder).
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly,
        effect: .read,
        on: "library"
    )

    static func list(_ configuration: Configuration) -> Tool {
        Tool(
            name: listName,
            title: "List recordings",
            description: """
                Lists the audio files in Voice Memos' private library by what the files \
                themselves carry: creation date, file name and sub-folder. Reads each listed \
                file's title and duration. Spoken words are not searched.

                Returns text: a header with the library path, the number of matching \
                recordings, the date range, the time zone and the order; then one line per \
                recording with id (path relative to the library root), name (the title, cut to \
                \(Configuration.listNameWidth) characters), recorded (weekday, day, month, year \
                and time in the header's time zone), duration (h:mm:ss, or m:ss under an hour) \
                and folder (the sub-folder, "(root)" when there is none). A page holds \
                \(configuration.listLimit) recordings unless limit says otherwise, newest first, \
                ties by id.

                Refuses when macOS does not let this server read the library, with the steps to \
                allow it.
                """,
            inputSchema: object(properties: [
                "file_name_contains": string(
                    """
                    Optional text matched, ignoring case, against the recording's file name \
                    (such as "20260807"), not against its title.
                    """),
                "folder": string(
                    """
                    Optional sub-folder under the library root, "(root)" for the files with none. \
                    Voice Memos keeps its in-app folders in its own database, not on disk. Omit \
                    to list every folder.
                    """),
                "from_date": string("Earliest recording time to include. \(dateHelp)"),
                "to_date": string(
                    """
                    Latest recording time to include, inclusive at the precision written: \
                    to_date=2026-08-12 covers the whole of that day. \(dateHelp)
                    """),
                "limit": integer(
                    "Maximum number of recordings in one page.",
                    range: Configuration.listLimitRange, default: configuration.listLimit),
                "offset": integer(
                    "Number of recordings to skip, counted from the newest.",
                    range: Configuration.offsetRange, default: 0),
            ]),
            annotations: readOnly,
            effect: .read,
            on: "recording"
        )
    }

    static let get = Tool(
        name: getName,
        title: "Full recording records",
        description: """
            Reads what is stored about one to \(Configuration.maximumIDs) recordings, from the \
            files in Voice Memos' private library, without their audio or the words spoken.

            Returns text, one block per recording: id, name (the whole title), file (the file \
            name), path (full path of the file), folder ("(root)" when none), recorded and \
            modified (weekday, day, month, year and time, this Mac's time zone), duration \
            (h:mm:ss or m:ss), size (kB or MB) and type (the file's uniform type identifier, \
            such as com.apple.m4a-audio); then the ids that matched nothing.

            Refuses when none of the ids matches a recording, or when macOS does not let this \
            server read the library.
            """,
        inputSchema: object(
            properties: [
                "ids": stringArray(
                    "One to \(Configuration.maximumIDs) identifiers. \(idHelp)",
                    count: Configuration.idsRange)
            ],
            required: ["ids"]),
        annotations: readOnly,
        effect: .read,
        on: "recording"
    )

    static let export = Tool(
        name: exportName,
        title: "Export recordings' audio",
        description: """
            Copies the audio files of one to \(Configuration.maximumIDs) recordings from Voice \
            Memos' private library into ~/Downloads, under their own file names. When a name is \
            taken, the copy gets a number before its extension ("memo 2.m4a"), so each call \
            makes new copies and no existing file is overwritten. The originals are not moved, \
            renamed or changed. The copies stay in Downloads until deleted by hand: this server \
            cannot remove them.

            Returns text: how many recordings were copied; then, for each copy, recording (the \
            title and date), id, from (path of the original), to (path of the copy) and size; \
            then the recordings that were not copied, each with its title, id and the reason, \
            and the ids that matched nothing.

            Refuses when no recording could be copied, naming each failure, or when macOS does \
            not let this server read the library.
            """,
        inputSchema: object(
            properties: [
                "ids": stringArray(
                    "One to \(Configuration.maximumIDs) identifiers. \(idHelp)",
                    count: Configuration.idsRange)
            ],
            required: ["ids"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create,
        on: "recording copy"
    )
}
