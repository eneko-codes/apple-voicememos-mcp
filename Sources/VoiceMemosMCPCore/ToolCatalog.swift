import Foundation

public enum ToolCatalog {

    static let prefix = "voicememos"

    public static let statusName = "voicememos_status"
    public static let listName = "voicememos_list"
    public static let getName = "voicememos_get"
    public static let exportName = "voicememos_export"

    public static func all(_ configuration: Configuration = Configuration()) -> [Tool] {
        [
            ChosenFolders.tool(prefix: prefix),
            status, list(configuration), get, export,
        ]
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

    private static let dateHelp = "ISO 8601 date, or date and time."

    private static let idHelp = "Recording identifier: the file's path relative to the library root."

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    static let status = Tool(
        name: statusName,
        title: "Voice Memos server status",
        description: "Reports whether the Voice Memos library can be read and where exported copies go.",
        inputSchema: object(properties: [:]),
        annotations: readOnly,
        effect: .read,
        on: "library"
    )

    static func list(_ configuration: Configuration) -> Tool {
        Tool(
            name: listName,
            title: "List recordings",
            description: "Lists Voice Memos recordings by creation date, file name and folder.",
            inputSchema: object(properties: [
                "file_name_contains": string("Text to find in the recording's file name, ignoring case."),
                "folder": string("Sub-folder under the library root; \"(root)\" for files in none."),
                "from_date": string("Earliest recording time to include. \(dateHelp)"),
                "to_date": string("Latest recording time to include. \(dateHelp)"),
                "limit": integer(
                    "Recordings to list.",
                    range: Configuration.listLimitRange, default: configuration.listLimit),
                "offset": integer(
                    "Recordings to skip, counted from the newest.",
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
        description: "Reads the stored details of recordings: name, path, dates, duration, size and type.",
        inputSchema: object(
            properties: [
                "ids": stringArray(idHelp, count: Configuration.idsRange)
            ],
            required: ["ids"]),
        annotations: readOnly,
        effect: .read,
        on: "recording"
    )

    static let export = Tool(
        name: exportName,
        title: "Export recordings' audio",
        description: "Copies the audio files of recordings into the chosen folder and leaves the originals untouched.",
        inputSchema: object(
            properties: [
                "ids": stringArray(idHelp, count: Configuration.idsRange)
            ],
            required: ["ids"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false),
        effect: .create,
        on: "recording copy"
    )
}
