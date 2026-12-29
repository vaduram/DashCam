/// A command of the Novatek Wi-Fi command set, sent as `http://<camera>/?custom=1&cmd=<number>`. The camera names
/// further commands in its menu list, so any number can be one.
public struct NovatekCommand: RawRepresentable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let record = NovatekCommand(rawValue: 2001)
    public static let movieSize = NovatekCommand(rawValue: 2002)
    public static let liveView = NovatekCommand(rawValue: 2015)
    public static let recordingTime = NovatekCommand(rawValue: 2016)
    public static let changeMode = NovatekCommand(rawValue: 3001)
    public static let setDate = NovatekCommand(rawValue: 3005)
    public static let setTime = NovatekCommand(rawValue: 3006)
    public static let firmwareVersion = NovatekCommand(rawValue: 3012)
    public static let currentSettings = NovatekCommand(rawValue: 3014)
    public static let fileList = NovatekCommand(rawValue: 3015)
    public static let heartbeat = NovatekCommand(rawValue: 3016)
    public static let freeSpace = NovatekCommand(rawValue: 3017)
    public static let saveSettings = NovatekCommand(rawValue: 3021)
    public static let movieSizes = NovatekCommand(rawValue: 3030)
    public static let menuItems = NovatekCommand(rawValue: 3031)
    public static let thumbnail = NovatekCommand(rawValue: 4001)
    public static let deleteFile = NovatekCommand(rawValue: 4003)
}

public enum CameraMode: Int, Sendable {
    case photo = 0
    case movie = 1
    case playback = 2
}

/// Values of `<Status>` in a reply; zero is success.
public enum NovatekStatus {
    public static let ok = 0
    public static let noFile = -1
    public static let noBuffer = -3
    public static let fileLocked = -4
    public static let fileError = -5
    public static let deleteFailed = -6
    public static let parameterError = -21
    public static let commandNotFound = -256
}
