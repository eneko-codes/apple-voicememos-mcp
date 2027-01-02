import AVFoundation
import Darwin
import Foundation
import UniformTypeIdentifiers

public struct SystemRecordingStore: RecordingStore {
    static let groupContainer = "Library/Group Containers/group.com.apple.VoiceMemos.shared"

    private let home: URL
    public let folders: ChosenFolders

    private var fileManager: FileManager { .default }

    public init(home: URL = UserHome.url, folders: ChosenFolders = .shared) {
        self.home = home
        self.folders = folders
    }

    private var libraryFolder: URL {
        home.appendingPathComponent("\(Self.groupContainer)/Recordings", isDirectory: true)
    }


    public func library() -> LibraryLocation {
        LibraryLocation(path: libraryFolder.path, state: Self.statState(libraryFolder.path))
    }

    public func openLibrary() -> LibraryLocation {
        let path = libraryFolder.path
        guard Self.statState(path) == .present else {
            return LibraryLocation(path: path, state: Self.statState(path))
        }
        guard let directory = opendir(path) else {
            return LibraryLocation(path: path, state: .refused)
        }
        closedir(directory)
        return LibraryLocation(path: path, state: .readable)
    }

    private static func statState(_ path: String) -> LibraryState {
        var info = stat()
        guard path.withCString({ stat($0, &info) }) == 0 else {
            switch errno {
            case ENOENT, ENOTDIR: return .missing
            default: return .refused
            }
        }
        return (info.st_mode & S_IFMT) == S_IFDIR ? .present : .missing
    }

    private func libraryRoot() throws -> URL {
        let location = openLibrary()
        guard location.isUsable else { throw ToolError.libraryUnreachable(location) }
        return libraryFolder
    }

    enum ScanStop: Equatable {
        case ceiling
        case time
    }

    func walk(
        _ root: URL, limit: Int, budget: Duration, stopAfter: Int? = nil,
        include: (_ relativePath: String, _ created: Date) -> Bool
    ) throws -> (entries: [(url: URL, relativePath: String, created: Date)], stop: ScanStop?) {
        let keys: [URLResourceKey] = [
            .isRegularFileKey, .contentTypeKey, .creationDateKey, .contentModificationDateKey,
        ]
        guard
            let enumerator = fileManager.enumerator(
                at: root, includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { throw ToolError.libraryUnreachable(openLibrary()) }

        let rootPath = root.standardizedFileURL.path
        let deadline = ContinuousClock.now + budget
        var found: [(url: URL, relativePath: String, created: Date)] = []
        var stop: ScanStop?
        for case let url as URL in enumerator {
            if ContinuousClock.now >= deadline {
                stop = .time
                break
            }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                values.isRegularFile == true, values.contentType?.conforms(to: .audio) == true
            else { continue }

            let path = url.standardizedFileURL.path
            guard path.hasPrefix(rootPath + "/") else { continue }
            let relative = String(path.dropFirst(rootPath.count + 1))

            let created = values.creationDate ?? values.contentModificationDate ?? Date.distantPast
            guard include(relative, created) else { continue }
            if found.count == limit {
                stop = .ceiling
                break
            }
            found.append((url, relative, created))
            if found.count == stopAfter { break }
        }
        found.sort { $0.created == $1.created ? $0.relativePath < $1.relativePath : $0.created > $1.created }
        return (found, stop)
    }

    public func list(_ query: RecordingQuery) async throws -> RecordingPage {
        let root = try libraryRoot()
        let wantedFolder = query.folder.map { $0 == "(root)" ? "" : $0 }
        let needle = query.fileNameContains.flatMap { $0.isEmpty ? nil : $0 }
        let walked = try walk(root, limit: query.scanLimit, budget: query.scanTime) { relative, created in
            if let wantedFolder, Self.folder(of: relative) != wantedFolder { return false }
            if let needle, !Self.fileName(of: relative).localizedCaseInsensitiveContains(needle) {
                return false
            }
            if let start = query.createdAtOrAfter, created < start { return false }
            if let end = query.createdBefore, created >= end { return false }
            return true
        }
        let matches = walked.entries

        var results: [RecordingSummary] = []
        for entry in matches.dropFirst(query.offset).prefix(query.limit) {
            results.append(
                RecordingSummary(
                    id: entry.relativePath,
                    name: await Self.displayName(of: entry.url, relativePath: entry.relativePath),
                    created: entry.created,
                    duration: await Self.duration(of: entry.url),
                    folder: Self.folder(of: entry.relativePath)))
        }
        return RecordingPage(
            results: results, total: matches.count, libraryPath: root.path,
            scanStoppedAfter: walked.stop == nil ? nil : matches.count)
    }

    public func fetch(ids: [String]) async throws -> [RecordingDetail] {
        let root = try libraryRoot()
        let wanted = Set(ids)
        let walked = try walk(
            root, limit: .max, budget: Configuration.scanTime, stopAfter: wanted.count
        ) { relative, _ in wanted.contains(relative) }
        if walked.stop == .time && walked.entries.count < wanted.count {
            throw ToolError.libraryScanTimedOut
        }
        let byID = Dictionary(
            walked.entries.map { ($0.relativePath, $0) }, uniquingKeysWith: { first, _ in first })

        var details: [RecordingDetail] = []
        for id in ids {
            guard let entry = byID[id] else { continue }
            let values = try entry.url.resourceValues(forKeys: [
                .contentModificationDateKey, .fileSizeKey, .contentTypeKey,
            ])
            details.append(
                RecordingDetail(
                    id: entry.relativePath,
                    name: await Self.displayName(of: entry.url, relativePath: entry.relativePath),
                    fileName: entry.url.lastPathComponent,
                    path: entry.url.path,
                    folder: Self.folder(of: entry.relativePath),
                    created: entry.created,
                    modified: values.contentModificationDate ?? entry.created,
                    duration: await Self.duration(of: entry.url),
                    byteSize: values.fileSize ?? 0,
                    typeIdentifier: values.contentType?.identifier))
        }
        return details
    }


    public func export(_ recording: RecordingDetail, into folder: URL) async throws -> ExportedFile {
        let source = URL(fileURLWithPath: recording.path)
        let expected = try fileManager.attributesOfItem(atPath: source.path)[.size] as? NSNumber
        let destination = try copyToFreeName(
            source, in: folder, expectedBytes: expected?.intValue ?? 0)
        let copied = try fileManager.attributesOfItem(atPath: destination.path)
        return ExportedFile(
            recordingID: recording.id, sourcePath: recording.path,
            destinationPath: destination.path,
            byteSize: (copied[.size] as? NSNumber)?.intValue ?? 0)
    }

    enum ExportError: Error, Equatable {
        case incomplete(copied: Int, expected: Int)
    }

    func copyToFreeName(
        _ source: URL, in folder: URL, expectedBytes: Int, afterStaging: () -> Void = {}
    ) throws -> URL {
        let staging = folder.appendingPathComponent(
            ".voicememos-export-\(UUID().uuidString)", isDirectory: false)
        defer { try? fileManager.removeItem(at: staging) }
        let status = copyfile(
            source.path, staging.path, nil, copyfile_flags_t(COPYFILE_ALL | COPYFILE_EXCL))
        guard status == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let copied =
            (try fileManager.attributesOfItem(atPath: staging.path)[.size] as? NSNumber)?.intValue ?? 0
        guard copied == expectedBytes else {
            throw ExportError.incomplete(copied: copied, expected: expectedBytes)
        }
        afterStaging()
        var number = 1
        while true {
            let destination = folder.appendingPathComponent(
                Self.numbered(source.lastPathComponent, number), isDirectory: false)
            do {
                try fileManager.moveItem(at: staging, to: destination)
                return destination
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                number += 1
            }
        }
    }

    static func numbered(_ fileName: String, _ number: Int) -> String {
        guard number > 1 else { return fileName }
        let name = fileName as NSString
        let stem = "\(name.deletingPathExtension) \(number)"
        return name.pathExtension.isEmpty ? stem : "\(stem).\(name.pathExtension)"
    }


    static func folder(of relativePath: String) -> String {
        let parts = relativePath.split(separator: "/")
        return parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
    }

    static func fileName(of relativePath: String) -> String {
        (relativePath as NSString).lastPathComponent
    }

    static func displayName(of url: URL, relativePath: String) async -> String {
        let fallback = (fileName(of: relativePath) as NSString).deletingPathExtension
        let asset = AVURLAsset(url: url)
        guard let metadata = try? await asset.load(.commonMetadata) else { return fallback }
        let titles = AVMetadataItem.metadataItems(
            from: metadata, filteredByIdentifier: .commonIdentifierTitle)
        guard let value = try? await titles.first?.load(.stringValue) else { return fallback }
        let title = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return fallback }
        return title
    }

    static func duration(of url: URL) async -> TimeInterval {
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration) else { return 0 }
        let seconds = CMTimeGetSeconds(duration)
        return seconds.isFinite && seconds > 0 ? seconds : 0
    }
}
