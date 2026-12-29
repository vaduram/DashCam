import Foundation

/// One entry of the camera's file list.
public struct CameraFile: Identifiable, Hashable, Sendable {
    public enum Kind: Sendable {
        case video
        case photo
        case other

        init(fileName: String) {
            switch fileName.split(separator: ".").last?.lowercased() {
            case "mov", "mp4", "ts", "avi": self = .video
            case "jpg", "jpeg": self = .photo
            default: self = .other
            }
        }
    }

    public let name: String
    /// The path as the camera reports it, e.g. `A:\CARDV\MOVIE\2026_1228_174512_001.MOV`; commands take it back verbatim.
    public let path: String
    public let size: Int64
    /// When the camera closed the file: the end of a clip.
    public let recordedAt: Date?
    /// When the clip began: the time in its name, or `recordedAt` for a name without one.
    public let startedAt: Date?
    /// FAT attribute bits.
    public let attributes: Int

    public init(name: String, path: String, size: Int64, recordedAt: Date?, startedAt: Date? = nil, attributes: Int) {
        self.name = name
        self.path = path
        self.size = size
        self.recordedAt = recordedAt
        self.startedAt = startedAt ?? recordedAt
        self.attributes = attributes
    }

    public var id: String { path }
    public var kind: Kind { Kind(fileName: name) }

    /// The camera refuses to delete a read-only file; it marks the clips it locked after an impact this way.
    public var isReadOnly: Bool { attributes & 0x01 != 0 }

    /// Seconds from the time in the name to the time the file was closed; nil for a photo and for times that
    /// give no believable length.
    public var duration: TimeInterval? {
        CameraClock.length(of: kind, from: startedAt, to: recordedAt)
    }

    /// The loop recording leaves the clip alone: it is read-only or lies in a folder for such clips.
    public var isProtected: Bool {
        isReadOnly || isParking || !Self.protectedFolders.isDisjoint(with: folders)
    }

    /// Recorded by the parking guard, as far as the folder tells.
    public var isParking: Bool {
        !Self.parkingFolders.isDisjoint(with: folders)
    }

    // Folder names differ between firmwares and no manual lists them; these are the common ones.
    private static let protectedFolders: Set<String> = ["RO", "EMR", "EVENT", "LOCK"]
    private static let parkingFolders: Set<String> = ["PARK", "PARKING"]

    private var folders: Set<String> {
        Set(pathComponents.dropLast().map { $0.uppercased() })
    }

    /// The path below the card's root: `["CARDV", "MOVIE", "2026_1228_174512_001.MOV"]`.
    var pathComponents: [String] {
        var parts = path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).map(String.init)
        if let first = parts.first, first.hasSuffix(":") {
            parts.removeFirst()
        }
        return parts
    }
}

/// The groups a list of the camera's files can be narrowed to.
public enum ClipFilter: CaseIterable, Hashable, Sendable {
    case all
    case protected
    case parking
    case photos

    public func matches(_ file: CameraFile) -> Bool {
        switch self {
        case .all: true
        case .protected: file.isProtected
        case .parking: file.isParking
        case .photos: file.kind == .photo
        }
    }
}

public enum CameraFileList {
    /// Files of a `cmd=3015` reply, newest first. `timeZone` is the one the camera's clock is set to.
    public static func parse(_ data: Data, timeZone: TimeZone) throws -> [CameraFile] {
        let scanner = TagScanner(data)
        let files = scanner.contents(of: "File", in: scanner.all).compactMap { block -> CameraFile? in
            guard let path = scanner.text(of: "FPATH", in: block), !path.isEmpty else { return nil }
            let name = scanner.text(of: "NAME", in: block)
                ?? path.split(whereSeparator: { $0 == "\\" || $0 == "/" }).last.map(String.init)
                ?? path
            let nameTime = CameraClock.date(fromDigitsOf: name, timeZone: timeZone)
            let recordedAt = scanner.text(of: "TIME", in: block).flatMap { CameraClock.date(fromDigitsOf: $0, timeZone: timeZone) }
                ?? nameTime
            return CameraFile(
                name: name,
                path: path,
                size: scanner.text(of: "SIZE", in: block).flatMap { Int64($0) } ?? 0,
                recordedAt: recordedAt,
                startedAt: nameTime,
                attributes: scanner.text(of: "ATTR", in: block).flatMap { Int($0) } ?? 0
            )
        }
        if files.isEmpty {
            try CommandReply.explainEmptyList(data, command: .fileList)
        }
        return files.sorted(by: isNewer)
    }

    private static func isNewer(_ a: CameraFile, _ b: CameraFile) -> Bool {
        switch (a.recordedAt, b.recordedAt) {
        case let (x?, y?) where x != y: x > y
        case (.some, nil): true
        case (nil, .some): false
        default: a.name > b.name
        }
    }
}

enum CameraClock {
    /// Seconds a clip ran; nil for a photo and for times that give no believable length.
    static func length(of kind: CameraFile.Kind, from start: Date?, to end: Date?) -> TimeInterval? {
        guard kind == .video, let start, let end else { return nil }
        let seconds = end.timeIntervalSince(start)
        return (1...3600).contains(seconds) ? seconds : nil
    }

    /// Reads year, month, day, hour, minute and second from the first fourteen digits of `text`, whatever separates
    /// them: `2026/12/28 17:45:12` and `2026_1228_174512_001.MOV` give the same moment.
    static func date(fromDigitsOf text: String, timeZone: TimeZone) -> Date? {
        let digits = text.unicodeScalars.filter { ("0"..."9").contains($0) }.prefix(14).map { Int($0.value) - 48 }
        guard digits.count == 14 else { return nil }
        func number(_ range: Range<Int>) -> Int { digits[range].reduce(0) { $0 * 10 + $1 } }
        var parts = DateComponents()
        parts.year = number(0..<4)
        parts.month = number(4..<6)
        parts.day = number(6..<8)
        parts.hour = number(8..<10)
        parts.minute = number(10..<12)
        parts.second = number(12..<14)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        guard parts.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: parts)
    }
}
