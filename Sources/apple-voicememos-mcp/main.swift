import Foundation
import VoiceMemosMCPCore

await VoiceMemosMCPServer.run(
    configuration: Configuration.parse(Array(CommandLine.arguments.dropFirst())))
