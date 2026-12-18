import Foundation

public enum LibraryState: Sendable, Equatable {
    case missing
    case present
    case refused
    case readable
}

public struct LibraryLocation: Sendable, Equatable {
    public let path: String
    public let state: LibraryState

    public init(path: String, state: LibraryState) {
        self.path = path
        self.state = state
    }

    public var exists: Bool { state != .missing }
    public var isUsable: Bool { state == .readable }
}

public struct RecordingQuery: Sendable, Equatable {
    public var fileNameContains: String?
    public var folder: String?
    public var createdAtOrAfter: Date?
    public var createdBefore: Date?
    public var limit: Int
    public var offset: Int
    public var scanLimit: Int
    public var scanTime: Duration

    public init(
        fileNameContains: String? = nil, folder: String? = nil,
        createdAtOrAfter: Date? = nil, createdBefore: Date? = nil,
        limit: Int = Configuration.defaultListLimit, offset: Int = 0,
        scanLimit: Int = Configuration.scanLimit, scanTime: Duration = Configuration.scanTime
    ) {
        self.fileNameContains = fileNameContains
        self.folder = folder
        self.createdAtOrAfter = createdAtOrAfter
        self.createdBefore = createdBefore
        self.limit = limit
        self.offset = offset
        self.scanLimit = scanLimit
        self.scanTime = scanTime
    }
}

public struct RecordingSummary: Sendable, Equatable {
    public let id: String
    public let name: String
    public let created: Date
    public let duration: TimeInterval
    public let folder: String

    public init(id: String, name: String, created: Date, duration: TimeInterval, folder: String) {
        self.id = id
        self.name = name
        self.created = created
        self.duration = duration
        self.folder = folder
    }
}

public struct RecordingPage: Sendable, Equatable {
    public let results: [RecordingSummary]
    public let total: Int
    public let libraryPath: String
    public let scanStoppedAfter: Int?

    public init(
        results: [RecordingSummary], total: Int, libraryPath: String, scanStoppedAfter: Int? = nil
    ) {
        self.results = results
        self.total = total
        self.libraryPath = libraryPath
        self.scanStoppedAfter = scanStoppedAfter
    }
}

public struct RecordingDetail: Sendable, Equatable {
    public let id: String
    public let name: String
    public let fileName: String
    public let path: String
    public let folder: String
    public let created: Date
    public let modified: Date
    public let duration: TimeInterval
    public let byteSize: Int
    public let typeIdentifier: String?

    public init(
        id: String, name: String, fileName: String, path: String, folder: String,
        created: Date, modified: Date, duration: TimeInterval, byteSize: Int,
        typeIdentifier: String?
    ) {
        self.id = id
        self.name = name
        self.fileName = fileName
        self.path = path
        self.folder = folder
        self.created = created
        self.modified = modified
        self.duration = duration
        self.byteSize = byteSize
        self.typeIdentifier = typeIdentifier
    }
}

public struct ExportedFile: Sendable, Equatable {
    public let recordingID: String
    public let sourcePath: String
    public let destinationPath: String
    public let byteSize: Int

    public init(recordingID: String, sourcePath: String, destinationPath: String, byteSize: Int) {
        self.recordingID = recordingID
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.byteSize = byteSize
    }
}

public struct ExportFailure: Sendable, Equatable {
    public let id: String
    public let name: String
    public let reason: String

    public init(id: String, name: String, reason: String) {
        self.id = id
        self.name = name
        self.reason = reason
    }
}
