import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot
/// be called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop. Every tool here is a read of the recording library; the one that
/// writes anything, `voicememos_export`, only ever writes a copy into a folder the owner
/// nominated.
public enum ToolCatalog {

    /// Names are constants rather than being read back off a `Tool`, because a tool
    /// whose schema depends on the configuration has to be built as a function and its
    /// name would then have nowhere stable to live.
    public static let statusName = "voicememos_status"
    public static let listName = "voicememos_list"
    public static let getName = "voicememos_get"
    public static let transcribeName = "voicememos_transcribe"
    public static let exportName = "voicememos_export"

    /// Built from the live configuration so a description never states a limit the
    /// running server does not actually enforce.
    public static func all(_ configuration: Configuration = Configuration()) -> [Tool] {
        [status, list(configuration), get, transcribe(configuration), export(configuration)]
    }

    /// The arguments a tool declares, read from its schema so that what is accepted and
    /// what is advertised cannot differ.
    public static func argumentNames(of tool: Tool) -> [String] {
        (tool.inputSchema.objectValue?["properties"]?.objectValue ?? [:]).keys.sorted()
    }

    // MARK: Schema helpers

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

    /// `type` is always a single string, never `["string", "null"]`. Claude Desktop's
    /// schema sanitiser drops a property whose type is a union and hands the model a bare
    /// `{}` in its place; an array argument is then serialised to a string and rejected on
    /// arrival. A test walks the whole catalogue to keep unions out.
    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func stringArray(_ description: String, count: ClosedRange<Int>) -> Value {
        .object([
            "type": .string("array"),
            "items": .object(["type": .string("string")]),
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
        Identifier from voicememos_list — the file's path relative to the library root, \
        such as "20260809 194500.m4a".
        """

    // MARK: Tools

    static let status = Tool(
        name: statusName,
        title: "Voice Memos server status",
        description: """
            Checks which recording library this server can reach, whether speech \
            recognition is granted and whether the on-device model for the recognition \
            locale is installed. It reads no audio.

            Returns those states, every library path that was tried with what each one \
            answered, and where exports and cached transcripts go.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static func list(_ configuration: Configuration) -> Tool {
        Tool(
            name: listName,
            title: "List recordings",
            description: """
                Lists recordings by what the files themselves carry: 'from_date' and \
                'to_date' (both included; to_date=2026-08-12 covers the whole of that day), \
                'folder' and 'name_contains'. Spoken words are not searched. 'folder' is the \
                sub-folder under the library root, "(root)" when there is none: Voice Memos \
                keeps its in-app folders in its own database, not on disk. A library too \
                large to walk in \(Configuration.scanTime.components.seconds) seconds, or \
                past \(Configuration.scanLimit) matches, is only partly scanned.

                Returns \(configuration.listLimit) recordings to a page, newest first (ties \
                by id), one line each with id, name, date, duration and folder. A name is cut \
                to \(Configuration.listNameWidth) characters.
                """,
            inputSchema: object(properties: [
                "name_contains": string("Optional text to match against the recording's file name."),
                "folder": string(
                    "Optional sub-folder under the library root. Omit to list every folder."),
                "from_date": string("Earliest recording time to include. \(dateHelp)"),
                "to_date": string(
                    "Latest recording time to include, inclusive at the precision written. \(dateHelp)"
                ),
                "limit": integer(
                    "Maximum number of recordings in one page.",
                    range: Configuration.listLimitRange, default: configuration.listLimit),
                "offset": integer(
                    """
                    Number of recordings to skip. A result that does not hold every match \
                    says, in its first lines, the offset to pass for the next page.
                    """, range: Configuration.offsetRange, default: 0),
            ]),
            annotations: .init(
                readOnlyHint: true, destructiveHint: false, idempotentHint: true,
                openWorldHint: false)
        )
    }

    static let get = Tool(
        name: getName,
        title: "Full recording records",
        description: """
            Reads what is stored about one to \(Configuration.maximumGetIDs) recordings, \
            without their audio or their words.

            Returns, for each, its whole name, file name, full path, folder, creation and \
            modification dates, duration, size and file type.

            Refuses more than \(Configuration.maximumGetIDs) ids in one call.
            """,
        inputSchema: object(
            properties: [
                "ids": stringArray(
                    "One to \(Configuration.maximumGetIDs) identifiers. \(idHelp)",
                    count: Configuration.getIDsRange)
            ],
            required: ["ids"]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static func transcribe(_ configuration: Configuration) -> Tool {
        let count = configuration.maximumTranscribeCount
        return Tool(
            name: transcribeName,
            title: "Transcribe recordings",
            description: """
                Transcribes one to \(count) recordings to text with Apple's Speech framework \
                (SpeechAnalyzer/SpeechTranscriber), on this Mac only: the audio never leaves \
                it. It needs the Speech Recognition permission, which the other tools do \
                not. A locale's on-device model downloads the first time it is used, which \
                can take a while. Finished transcripts are cached, and a call that reaches \
                its time limit of \(Configuration.transcribeTimeout.components.seconds) \
                seconds keeps the ones it finished.

                Returns what the recogniser heard, punctuation included, with no summary, \
                speaker labels or cleanup: about \(Configuration.defaultMaxCharacters) \
                characters shared among the ids asked for, each transcript through its own \
                window.
                """,
            inputSchema: object(
                properties: [
                    "ids": stringArray(
                        "One to \(count) identifiers. \(idHelp)",
                        count: 1...count),
                    "locale": string(
                        """
                        Optional recognition locale such as "en-US" or "es-ES". Omit to use \
                        the one this server is configured with. Its on-device model \
                        downloads automatically if not already installed.
                        """),
                    "character_offset": integer(
                        """
                        Number of characters of each transcript to skip. A result that does \
                        not hold all of a transcript says, in its first lines, the value to \
                        pass for the rest; pass it with only that recording's id.
                        """, range: Configuration.offsetRange, default: 0),
                    "max_characters": integer(
                        """
                        The most characters of each transcript to return. Without it, \
                        \(Configuration.defaultMaxCharacters) divided by the number of ids.
                        """, range: Configuration.maxCharactersRange),
                ],
                required: ["ids"]),
            annotations: .init(
                readOnlyHint: true, destructiveHint: false, idempotentHint: true,
                openWorldHint: false)
        )
    }

    static func export(_ configuration: Configuration) -> Tool {
        let root = configuration.exportRoot ?? "(not configured — every export is refused)"
        return Tool(
            name: exportName,
            title: "Export a recording's audio",
            description: """
                Copies the audio file of one recording into the configured export folder, \
                \(root). The original is not moved, renamed or changed, and an existing file \
                is never overwritten. 'destination' is relative to that folder.

                Refuses a 'destination' that leaves the export folder.
                """,
            inputSchema: object(
                properties: [
                    "id": string("Identifier of the recording to copy. \(idHelp)"),
                    "destination": string(
                        """
                        Path relative to the export folder, such as "meeting.m4a" or \
                        "2026/meeting.m4a". Missing sub-folders are created. Omit to reuse \
                        the recording's own file name.
                        """),
                ],
                required: ["id"]),
            annotations: .init(
                readOnlyHint: false, destructiveHint: false, idempotentHint: false,
                openWorldHint: false)
        )
    }
}
