import Foundation

public struct Format: Sendable {
    let calendar: Calendar

    public init(calendar: Calendar) {
        self.calendar = calendar
    }


    static func pad(_ text: String, to width: Int) -> String {
        let shortfall = width - text.count
        return shortfall > 0 ? text + String(repeating: " ", count: shortfall) : text
    }

    static func block(_ rows: [(String, String?)]) -> String {
        let present = rows.compactMap { label, value -> (String, String)? in
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return nil }
            return (label, value)
        }
        guard let width = present.map(\.0.count).max() else { return "" }
        let indent = String(repeating: " ", count: width + 3)
        return present.map { label, value in
            let wrapped = value.split(separator: "\n", omittingEmptySubsequences: false)
                .joined(separator: "\n" + indent)
            return "  \(pad(label, to: width)) \(wrapped)"
        }.joined(separator: "\n")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let whole = max(Int(seconds.rounded()), 0)
        let hours = whole / 3600
        let minutes = (whole % 3600) / 60
        let remainder = whole % 60
        guard hours > 0 else { return String(format: "%d:%02d", minutes, remainder) }
        return String(format: "%d:%02d:%02d", hours, minutes, remainder)
    }

    static func size(_ bytes: Int) -> String {
        guard bytes >= 1_000_000 else { return "\(max(bytes, 0) / 1000) kB" }
        return String(format: "%.1f MB", Double(bytes) / 1_000_000)
    }

    static func folder(_ folder: String) -> String {
        folder.isEmpty ? "(root)" : folder
    }

    func timestamp(_ date: Date) -> String {
        "\(DateParsing.dayWithYear(date, calendar: calendar)) \(DateParsing.time(date, calendar: calendar))"
    }

    func personName(_ title: String, created: Date) -> String {
        "\(title) (\(timestamp(created)))"
    }


    public func status(
        _ library: LibraryLocation, folders: ChosenFolders, binaryPath: String,
        configuration: Configuration
    ) -> String {
        """
        Voice Memos server status

        \(Self.block([
            ("Recording library", library.path),
            ("Library access", library.accessLabel),
            ("Export folder", folders.destination?.path ?? "none chosen yet"),
            ("Recordings per page", "\(configuration.listLimit) by default, at most \(Configuration.listLimitRange.upperBound)"),
            ("Ids per call", "at most \(Configuration.maximumIDs)"),
            ("Time limit per call", "\(Configuration.timeout.components.seconds) seconds"),
            ("Binary", binaryPath),
        ]))

        \(folders.summary) Copies go into the folder chosen last. \(ToolCatalog.prefix)\(ChosenFolders.toolSuffix) lets the person choose one.

        \(statement(about: library))
        """
    }

    private func statement(about library: LibraryLocation) -> String {
        switch library.state {
        case .readable:
            return "The library can be read. It is Voice Memos' private storage, not a public interface."
        case .present:
            return """
                The folder exists. Whether this server may read it is not tried here: the first call \
                that reads a recording finds out, and is refused with these steps if macOS says no.

                \(ToolError.grantSteps)
                """
        case .missing, .refused:
            return ToolError.libraryMessage(library)
        }
    }

    static func clip(_ text: String, to width: Int) -> String {
        text.count > width ? String(text.prefix(width - 1)) + "…" : text
    }

    public func listing(
        _ shown: [RecordingSummary], total: Int, libraryPath: String, from: ParsedDate?,
        to: ParsedDate?
    ) -> String {
        let range: String
        switch (from, to) {
        case (nil, nil): range = "whole library"
        case (let start?, nil): range = "from \(echo(start)) onwards"
        case (nil, let end?): range = "up to \(echo(end))"
        case (let start?, let end?): range = "\(echo(start)) → \(echo(end))"
        }
        let header =
            "Library: \(libraryPath)\n\(total) recording\(total == 1 ? "" : "s") · \(range) · "
            + "\(calendar.timeZone.identifier) · newest first, then by id"

        guard total > 0 else { return header + "\nNo recordings match. Only file names, file dates and sub-folders were searched, not spoken words or Voice Memos' in-app folders." }
        guard !shown.isEmpty else { return header + "\n(nothing at this offset)" }

        let names = shown.map { Self.clip($0.name, to: Configuration.listNameWidth) }
        let idWidth = shown.map(\.id.count).max() ?? 0
        let nameWidth = names.map(\.count).max() ?? 0
        let lines = zip(shown, names).map { recording, name in
            "  \(Self.pad(recording.id, to: idWidth))  \(Self.pad(name, to: nameWidth))  "
                + "\(timestamp(recording.created))  \(Self.duration(recording.duration))  "
                + Self.folder(recording.folder)
        }
        return header + "\nid · name · recorded · duration · folder\n\n" + lines.joined(separator: "\n")
    }

    func echo(_ bound: ParsedDate) -> String {
        DateParsing.roundTrip(bound.date, isDateOnly: bound.isDateOnly, calendar: calendar)
    }

    public func details(_ recordings: [RecordingDetail], missing: [String]) -> String {
        let blocks = recordings.map { recording in
            Self.block([
                ("id", recording.id),
                ("name", recording.name),
                ("file", recording.fileName),
                ("path", recording.path),
                ("folder", Self.folder(recording.folder)),
                ("recorded", timestamp(recording.created)),
                ("modified", timestamp(recording.modified)),
                ("duration", Self.duration(recording.duration)),
                ("size", Self.size(recording.byteSize)),
                ("type", recording.typeIdentifier),
            ])
        }.joined(separator: "\n\n")

        guard !missing.isEmpty else { return blocks }
        let notFound = "Not found:\n\(ToolError.listed(missing))"
        return recordings.isEmpty ? notFound : "\(blocks)\n\n\(notFound)"
    }

    public func exported(
        _ files: [(recording: RecordingDetail, file: ExportedFile)], failures: [ExportFailure],
        missing: [String]
    ) -> String {
        var sections = [
            "Copied \(files.count) recording\(files.count == 1 ? "" : "s"). The originals are untouched."
        ]
        sections += files.map { recording, file in
            Self.block([
                ("recording", personName(recording.name, created: recording.created)),
                ("id", file.recordingID),
                ("from", file.sourcePath),
                ("to", file.destinationPath),
                ("size", Self.size(file.byteSize)),
            ])
        }
        if !failures.isEmpty {
            sections.append("Not copied:\n\(ToolError.listed(failures))")
        }
        if !missing.isEmpty {
            sections.append("Not found:\n\(ToolError.listed(missing))")
        }
        return sections.joined(separator: "\n\n")
    }
}

extension LibraryLocation {
    var accessLabel: String {
        switch state {
        case .missing: return "missing"
        case .present: return "present, access not tried"
        case .refused: return "refused by macOS (needs access, see below)"
        case .readable: return "readable"
        }
    }
}
