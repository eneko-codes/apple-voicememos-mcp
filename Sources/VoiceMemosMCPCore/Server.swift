import Foundation

public enum VoiceMemosMCPServer {

    public static let name = "apple-voicememos-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Voice recordings of the Voice Memos app on this Mac: list them, read their records and \
        export copies of their audio into ~/Downloads. The source is the app's private library \
        folder, whose layout Apple does not document; macOS protects it, and a refusal says how \
        to allow it. There is no transcription: pass the path of an exported copy to a speech \
        server. Each tool's description and arguments hold the details.
        """

    public static func run(
        store: (any RecordingStore)? = nil,
        configuration: Configuration = Configuration()
    ) async {
        let tools = VoiceMemosTools(
            store: store ?? SystemRecordingStore(),
            configuration: configuration)
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: tools, configuration: configuration, log: CallLog(server: name).append))
    }

    public static func handler(
        tools: VoiceMemosTools, configuration: Configuration = Configuration(),
        log: @escaping @Sendable (String) -> Void
    ) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(configuration), tools: tools, log: log)
    }
}
