import Foundation

public enum VoiceMemosMCPServer {

    public static let name = "apple-voicememos-mcp"
    public static let version = "3.0.0"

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
            name: name, version: version,
            catalog: ToolCatalog.all(configuration), tools: FolderChoosing(tools, server: name), log: log)
    }
}
