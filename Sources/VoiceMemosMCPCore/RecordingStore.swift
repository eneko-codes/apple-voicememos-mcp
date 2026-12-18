import Foundation

public protocol RecordingStore: Sendable {
    var exportFolder: URL { get }

    func library() -> LibraryLocation

    func openLibrary() -> LibraryLocation

    func list(_ query: RecordingQuery) async throws -> RecordingPage

    func fetch(ids: [String]) async throws -> [RecordingDetail]

    func export(_ recording: RecordingDetail) async throws -> ExportedFile
}
