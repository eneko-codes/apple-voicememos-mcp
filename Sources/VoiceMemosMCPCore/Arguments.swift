import Foundation

public final class Arguments {
    private let values: [String: Value]
    private let calendar: Calendar

    public private(set) var notices: [String] = []

    public init(_ values: [String: Value]?, calendar: Calendar, allowed: [String]) throws {
        self.values = values ?? [:]
        self.calendar = calendar
        let unknown = self.values.keys.filter { !allowed.contains($0) }.sorted()
        if !unknown.isEmpty { throw ToolError.unknownArguments(unknown, allowed: allowed) }
    }

    private func given(_ name: String) -> Value? {
        guard let raw = values[name], !raw.isNull else { return nil }
        return raw
    }

    public func optionalString(_ name: String) throws -> String? {
        guard let raw = given(name) else { return nil }
        guard let text = raw.stringValue else {
            throw ToolError.badArgument(name: name, reason: "text was expected")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    public func int(_ name: String, default fallback: Int, in range: ClosedRange<Int>) throws
        -> Int
    {
        guard let raw = given(name) else { return fallback }
        guard let number = raw.intValue else {
            throw ToolError.badArgument(name: name, reason: "a whole number was expected")
        }
        return ToolStandard.clamp(number, to: range, argument: name, notices: &notices)
    }

    public func page(defaultLimit: Int, limits: ClosedRange<Int>) throws -> (limit: Int, offset: Int) {
        (
            try int("limit", default: defaultLimit, in: limits),
            try int("offset", default: 0, in: Configuration.offsetRange)
        )
    }

    public func stringArray(_ name: String) throws -> [String] {
        guard let raw = given(name) else { return [] }
        if let single = raw.stringValue { return [single] }
        guard let entries = raw.arrayValue else {
            throw ToolError.badArgument(name: name, reason: "an array of strings was expected")
        }
        let texts = entries.compactMap(\.stringValue)
        guard texts.count == entries.count else {
            throw ToolError.badArgument(name: name, reason: "an array of strings was expected")
        }
        return texts
    }

    public func uniqueIdentifiers(_ name: String, count: ClosedRange<Int>) throws -> [String] {
        let raw = try stringArray(name).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !raw.isEmpty else { throw ToolError.missingArgument(name) }

        var seen = Set<String>()
        let unique = raw.filter { seen.insert($0).inserted }
        guard count.contains(unique.count) else {
            throw ToolError.tooManyIDs(asked: unique.count, maximum: count.upperBound)
        }
        return unique
    }


    public func optionalDate(_ name: String) throws -> ParsedDate? {
        guard let text = try optionalString(name) else { return nil }
        return try DateParsing.parse(text, argument: name, calendar: calendar)
    }
}
