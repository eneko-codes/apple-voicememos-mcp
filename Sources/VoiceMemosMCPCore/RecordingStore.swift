import Foundation

public protocol RecordingStore: Sendable {
    var folders: ChosenFolders { get }

    func library() -> LibraryLocation

    func openLibrary() -> LibraryLocation

    func list(_ query: RecordingQuery) async throws -> RecordingPage

    func fetch(ids: [String]) async throws -> [RecordingDetail]

    func export(_ recording: RecordingDetail, into folder: URL) async throws -> ExportedFile
}
