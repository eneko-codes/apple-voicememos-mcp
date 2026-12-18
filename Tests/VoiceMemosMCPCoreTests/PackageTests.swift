import Foundation
import Testing

@testable import VoiceMemosMCPCore

@Suite("Package")
struct PackageTests {

    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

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

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        #expect(try manifest()["version"] as? String == VoiceMemosMCPServer.version)
        #expect(try infoPlist()["CFBundleShortVersionString"] as? String == VoiceMemosMCPServer.version)
    }

    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        #expect(listed.compactMap { $0["name"] as? String } == ToolCatalog.all().map(\.name))
        for tool in listed {
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(VoiceMemosMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == VoiceMemosMCPServer.name)
        let script = try packScript()
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(VoiceMemosMCPServer.name)\""))
    }

    @Test("The Info.plist asks for Downloads and for no other permission")
    func infoPlistAsksForDownloadsOnly() throws {
        #expect(
            Set(try infoPlist().keys) == [
                "CFBundleName", "CFBundleIdentifier", "CFBundleShortVersionString", "CFBundleVersion",
                "NSDownloadsFolderUsageDescription",
            ])
    }

    @Test("The Downloads usage description is present and pack.sh checks for it")
    func usageDescriptionIsPresent() throws {
        let key = "NSDownloadsFolderUsageDescription"
        #expect((try infoPlist()[key] as? String)?.isEmpty == false)
        #expect(try packScript().contains("grep -q \"\(key)\""))
    }

    private func entitlements() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.root.appending(path: "Resources/entitlements.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The sandbox reads only the Recordings folder, writes only Downloads and the log folder")
    func entitlementsAreNarrow() throws {
        let entitlements = try entitlements()
        let exception = "com.apple.security.temporary-exception.files.home-relative-path"
        #expect(entitlements["com.apple.security.app-sandbox"] as? Bool == true)
        #expect(
            entitlements["\(exception).read-only"] as? [String] == [
                "/Library/Group Containers/group.com.apple.VoiceMemos.shared/Recordings/"
            ])
        #expect(entitlements["\(exception).read-write"] as? [String] == ["/Library/Logs/codes.eneko.mcp/"])
        #expect(entitlements["com.apple.security.files.downloads.read-write"] as? Bool == true)
        #expect(
            Set(entitlements.keys) == [
                "com.apple.security.app-sandbox",
                "com.apple.security.files.downloads.read-write",
                "\(exception).read-only", "\(exception).read-write",
            ])
    }

    @Test("The read-only exception is the folder the store opens")
    func entitlementMatchesTheStore() throws {
        let folder = SystemRecordingStore(home: URL(fileURLWithPath: "/home")).library().path
        let granted = try #require(
            try entitlements()[
                "com.apple.security.temporary-exception.files.home-relative-path.read-only"]
                as? [String]
        ).first
        #expect(folder + "/" == "/home" + (granted ?? ""))
    }

    @Test("pack.sh prepares the icon, and checks the sandbox and the tools after signing")
    func packScriptChecks() throws {
        let script = try packScript()
        #expect(script.contains("scripts/prepare-icon.sh\" Resources/icon.png"))
        #expect(script.contains("/System/Applications/VoiceMemos.app"))
        let signed = try #require(script.range(of: "codesign \"${SIGN_ARGS[@]}\""))
        let sandbox = try #require(script.range(of: "scripts/check-sandbox.sh"))
        let tools = try #require(script.range(of: "scripts/check-tools.sh"))
        #expect(signed.upperBound < sandbox.lowerBound && signed.upperBound < tools.lowerBound)
    }

    @Test("No Swift, shell, YAML or property list file of the repository holds a comment")
    func noComments() throws {
        let folders = ["Sources", "Tests", "scripts", ".github", "Resources"]
        let files = ["Package.swift"]
        var found: [String] = []
        let enumerator = FileManager.default.enumerator(at: Self.root, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            let relative = String(url.path.dropFirst(Self.root.path.count + 1))
            guard files.contains(relative) || folders.contains(where: { relative.hasPrefix($0 + "/") }),
                ["swift", "sh", "yml", "plist"].contains(url.pathExtension),
                let text = try? String(contentsOf: url, encoding: .utf8)
            else { continue }
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                let isDirective =
                    trimmed.hasPrefix("#!") || trimmed.hasPrefix("// swift-tools-version")
                let isComment =
                    trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("<!--")
                    || (trimmed.hasPrefix("#") && url.pathExtension != "swift")
                if isComment && !isDirective && relative != "Tests/VoiceMemosMCPCoreTests/PackageTests.swift" {
                    found.append("\(relative):\(index + 1)")
                }
            }
        }
        #expect(found.isEmpty, "comments at \(found)")
    }

    @Test("The manifest has no library or export folder setting and passes only the page size")
    func manifestSettings() throws {
        let manifest = try manifest()
        let settings = try #require(manifest["user_config"] as? [String: Any])
        #expect(Set(settings.keys) == ["list_limit"])
        let server = try #require(manifest["server"] as? [String: Any])
        let config = try #require(server["mcp_config"] as? [String: Any])
        #expect(config["args"] as? [String] == ["--list-limit", "${user_config.list_limit}"])
    }

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.root.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }
}
