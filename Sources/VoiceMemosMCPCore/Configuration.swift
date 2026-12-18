import Foundation

public struct Configuration: Sendable, Equatable {
    public var listLimit: Int = Configuration.defaultListLimit

    public init() {}

    public static let defaultListLimit = 50
    public static let listLimitRange = 1...100
    public static let listNameWidth = 80

    public static let maximumIDs = 10
    public static let idsRange = 1...maximumIDs

    public static let offsetRange = 0...10_000_000

    public static let scanLimit = 10_000
    public static let scanTime = Duration.seconds(20)

    public static let timeout = Duration.seconds(45)

    static func isPlaceholder(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("${") && trimmed.hasSuffix("}")
    }

    public static func parse(_ arguments: [String]) -> Configuration {
        var configuration = Configuration()
        guard let flag = arguments.firstIndex(of: "--list-limit"), flag + 1 < arguments.count,
            !isPlaceholder(arguments[flag + 1]), let asked = Int(arguments[flag + 1])
        else { return configuration }
        configuration.listLimit = min(
            max(asked, listLimitRange.lowerBound), listLimitRange.upperBound)
        return configuration
    }
}
