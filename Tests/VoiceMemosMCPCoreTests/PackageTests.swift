import Foundation
import Testing

@testable import VoiceMemosMCPCore

@Suite("Package")
struct PackageTests {

    /// Found from this file rather than the working directory, which SwiftPM does not
    /// promise for a test run.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // VoiceMemosMCPCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // repository root

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: "Resources/Info.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    private func packScript() throws -> String {
        try String(contentsOf: Self.root.appending(path: "scripts/pack.sh"), encoding: .utf8)
    }

    /// The installer keys on the manifest version alone, so a build whose three version
    /// strings disagree describes a build nobody has.
    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        #expect(try manifest()["version"] as? String == VoiceMemosMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == VoiceMemosMCPServer.version)
    }

    /// A tool missing from the manifest has no permission switch at all, and the manifest
    /// is read before the server has ever run.
    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for tool in listed {
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    /// The identifier the designated requirement quotes. `pack.sh` pins the same string;
    /// if they ever disagree, TCC sees two different subjects.
    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(VoiceMemosMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == VoiceMemosMCPServer.name)
        let script = try packScript()
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(VoiceMemosMCPServer.name)\""))
    }

    /// The key macOS looks for, and the one `pack.sh` checks survived linking and signing.
    /// A wrong one means speech recognition is denied with no prompt at all.
    @Test("The Info.plist carries the speech recognition usage description pack.sh checks for")
    func usageDescriptionIsPresent() throws {
        let key = "NSSpeechRecognitionUsageDescription"
        #expect((try infoPlist()[key] as? String)?.isEmpty == false)
        #expect(try packScript().contains("grep -q \"\(key)\""))
    }

    /// The server is built from the system's own frameworks and nothing else. A dependency
    /// is a decision for the owner, so adding one has to break this test first.
    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }
}
