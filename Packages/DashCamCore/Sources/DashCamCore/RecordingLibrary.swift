import Foundation

/// A recording that was downloaded to the phone.
public struct StoredRecording: Identifiable, Hashable, Sendable {
    public let fileName: String
    public let size: Int64
    /// The file's modification time, which a download sets to the time the camera closed the clip.
    public let recordedAt: Date?
    /// When the clip began: the time in its name read in `timeZone`, or `recordedAt` for a name without one.
    public let startedAt: Date?

    public init(fileName: String, size: Int64, recordedAt: Date?, timeZone: TimeZone = .current) {
        self.fileName = fileName
        self.size = size
        self.recordedAt = recordedAt
        startedAt = CameraClock.date(fromDigitsOf: fileName, timeZone: timeZone) ?? recordedAt
    }

    public var id: String { fileName }
    public var kind: CameraFile.Kind { CameraFile.Kind(fileName: fileName) }
    public var duration: TimeInterval? { CameraClock.length(of: kind, from: startedAt, to: recordedAt) }
}

/// The folder of downloaded recordings. The files are the whole record: there is no index beside them, so a file
/// added or removed by another app shows up as it is.
public struct RecordingLibrary: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// Videos and photos in the folder, newest first.
    public func recordings() throws -> [StoredRecording] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: directory.path) else { return [] }
        let found = try manager.contentsOfDirectory(atPath: directory.path).compactMap { name -> StoredRecording? in
            guard !name.hasPrefix("."), CameraFile.Kind(fileName: name) != .other else { return nil }
            let attributes = try manager.attributesOfItem(atPath: directory.appendingPathComponent(name).path)
            guard attributes[.type] as? FileAttributeType == .typeRegular else { return nil }
            return StoredRecording(
                fileName: name,
                size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
                recordedAt: attributes[.modificationDate] as? Date
            )
        }
        return found.sorted {
            let (a, b) = ($0.recordedAt ?? .distantPast, $1.recordedAt ?? .distantPast)
            return a != b ? a > b : $0.fileName > $1.fileName
        }
    }

    public func url(of recording: StoredRecording) -> URL {
        directory.appendingPathComponent(recording.fileName)
    }

    /// Whether the folder already holds `file`: same name, and no fewer bytes than the camera reported.
    public func holds(_ file: CameraFile, among recordings: [StoredRecording]) -> Bool {
        recordings.contains { $0.fileName == file.name && $0.size >= file.size }
    }

    /// Moves a finished download into the folder under the camera's file name, replacing an earlier copy, and
    /// stamps it with the time the camera recorded it.
    @discardableResult
    public func add(fileAt source: URL, from file: CameraFile) throws -> StoredRecording {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(file.name)
        if manager.fileExists(atPath: destination.path) {
            try manager.removeItem(at: destination)
        }
        try manager.moveItem(at: source, to: destination)
        if let recordedAt = file.recordedAt {
            try manager.setAttributes([.modificationDate: recordedAt], ofItemAtPath: destination.path)
        }
        let attributes = try manager.attributesOfItem(atPath: destination.path)
        return StoredRecording(
            fileName: file.name,
            size: (attributes[.size] as? NSNumber)?.int64Value ?? 0,
            recordedAt: attributes[.modificationDate] as? Date
        )
    }

    public func remove(_ recording: StoredRecording) throws {
        try FileManager.default.removeItem(at: url(of: recording))
    }
}
