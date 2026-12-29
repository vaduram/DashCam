import Foundation

/// A camera that lives in memory, for the app's demo mode and for tests. It keeps the rules of the command set:
/// files and thumbnails are served only in playback mode, nothing records outside movie mode or without live
/// view, a read-only file is not deleted, and the menu changes only in movie mode with recording and live view
/// stopped. Of the files themselves it hands out the photos, each as the same small picture.
public actor DemoCamera: CameraTransport {
    public struct File: Sendable {
        public var path: String
        public var size: Int64
        /// As the camera prints it: `2026/12/28 17:45:12`.
        public var time: String
        public var attributes: Int

        public init(path: String, size: Int64, time: String, attributes: Int = 0x20) {
            self.path = path
            self.size = size
            self.time = time
            self.attributes = attributes
        }
    }

    public struct MenuItem: Sendable {
        public var command: Int
        public var name: String
        public var options: [String]
        public var selected: Int

        public init(command: Int, name: String, options: [String], selected: Int) {
            self.command = command
            self.name = name
            self.options = options
            self.selected = selected
        }
    }

    public struct MovieSize: Sendable {
        public var name: String
        public var frameSize: String
        public var frameRate: Int

        public init(name: String, frameSize: String, frameRate: Int) {
            self.name = name
            self.frameSize = frameSize
            self.frameRate = frameRate
        }
    }

    public static let sampleMenu: [MenuItem] = [
        MenuItem(command: 2003, name: "MOVIE_CYCLIC_REC", options: ["OFF", "3MIN", "5MIN", "10MIN"], selected: 1),
        MenuItem(command: 2004, name: "MOVIE_WDR", options: ["OFF", "ON"], selected: 1),
        MenuItem(
            command: 2005,
            name: "EV",
            options: ["+2.0", "+1.6", "+1.3", "+1.0", "+0.6", "+0.3", "+0.0", "-0.3", "-0.6", "-1.0", "-1.3", "-1.6", "-2.0"],
            selected: 6
        ),
        MenuItem(command: 2006, name: "MOVIE_MOTION_DET", options: ["OFF", "ON"], selected: 0),
        MenuItem(command: 2007, name: "MOVIE_AUDIO", options: ["OFF", "ON"], selected: 1),
        MenuItem(command: 2008, name: "MOVIE_DATEIMPRINT", options: ["OFF", "ON"], selected: 1),
        MenuItem(command: 2011, name: "GSENSOR", options: ["OFF", "LOW", "MED", "HIGH"], selected: 2),
        MenuItem(command: 3007, name: "AUTO_POWER_OFF", options: ["OFF", "1MIN", "3MIN", "5MIN"], selected: 2),
    ]

    public static let sampleMovieSizes: [MovieSize] = [
        MovieSize(name: "UHD P30", frameSize: "3840*2160", frameRate: 30),
        MovieSize(name: "QHD P30", frameSize: "2560*1440", frameRate: 30),
        MovieSize(name: "FHD P60", frameSize: "1920*1080", frameRate: 60),
        MovieSize(name: "FHD P30", frameSize: "1920*1080", frameRate: 30),
    ]

    public static let sampleFiles: [File] = [
        File(path: #"A:\CARDV\MOVIE\2026_1227_081503_001.MOV"#, size: 291_504_128, time: "2026/12/27 08:18:03"),
        File(path: #"A:\CARDV\MOVIE\2026_1227_081803_002.MOV"#, size: 290_193_408, time: "2026/12/27 08:21:03"),
        File(path: #"A:\CARDV\PARKING\2026_1228_031204_000.MOV"#, size: 48_234_496, time: "2026/12/28 03:12:34", attributes: 0x21),
        File(path: #"A:\CARDV\MOVIE\2026_1228_173912_003.MOV"#, size: 295_976_740, time: "2026/12/28 17:42:12"),
        File(path: #"A:\CARDV\MOVIE\2026_1228_174212_004.MOV"#, size: 295_911_204, time: "2026/12/28 17:45:12"),
        File(path: #"A:\CARDV\RO\2026_1228_174512_005.MOV"#, size: 118_489_088, time: "2026/12/28 17:46:20", attributes: 0x21),
        File(path: #"A:\CARDV\MOVIE\2026_1228_174620_006.MOV"#, size: 296_107_812, time: "2026/12/28 17:49:20"),
        File(path: #"A:\CARDV\PHOTO\2026_1228_175001_007.JPG"#, size: 2_794_693, time: "2026/12/28 17:50:01"),
    ]

    public private(set) var mode: CameraMode = .movie
    public private(set) var isRecording: Bool
    public private(set) var isLiveViewOn = true
    public private(set) var files: [File]
    public private(set) var menu: [MenuItem]
    public private(set) var movieSize = 0
    /// What the last `cmd=3005` and `cmd=3006` carried.
    public private(set) var clockDate: String?
    public private(set) var clockTime: String?
    /// Every request received, oldest first.
    public private(set) var requests: [URL] = []

    private static let wrongState = -13

    public init(files: [File] = DemoCamera.sampleFiles, menu: [MenuItem] = DemoCamera.sampleMenu, isRecording: Bool = true) {
        self.files = files
        self.menu = menu
        self.isRecording = isRecording
    }

    public func get(_ url: URL) async throws -> Data {
        requests.append(url)
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if items.isEmpty, files.contains(where: { Self.servedPath($0.path) == url.path && $0.path.uppercased().hasSuffix(".JPG") }) {
            return Self.thumbnail
        }
        guard items.first?.name == "custom", let number = value("cmd").flatMap({ Int($0) }) else {
            throw CameraError.http(status: 404)
        }
        let par = value("par").flatMap { Int($0) }
        switch NovatekCommand(rawValue: number) {
        case .heartbeat:
            return Self.reply(number)
        case .recordingTime:
            return Self.reply(number, extra: "<Value>\(isRecording ? 42 : 0)</Value>")
        case .record:
            guard let par, mode == .movie, par == 0 || isLiveViewOn else { return Self.reply(number, status: Self.wrongState) }
            isRecording = par == 1
            return Self.reply(number)
        case .liveView:
            guard let par, mode == .movie, !isRecording else { return Self.reply(number, status: Self.wrongState) }
            isLiveViewOn = par == 1
            return Self.reply(number)
        case .changeMode:
            guard let newMode = par.flatMap({ CameraMode(rawValue: $0) }) else {
                return Self.reply(number, status: NovatekStatus.parameterError)
            }
            mode = newMode
            isRecording = false
            isLiveViewOn = newMode == .movie
            return Self.reply(number)
        case .thumbnail:
            guard mode == .playback else { return Self.reply(number, status: NovatekStatus.noBuffer) }
            guard files.contains(where: { Self.servedPath($0.path) == url.path }) else {
                return Self.reply(number, status: NovatekStatus.noFile)
            }
            return Self.thumbnail
        case .menuItems:
            return menuListing
        case .movieSizes:
            return movieSizeListing
        case .currentSettings:
            return currentSettings
        case .saveSettings:
            return Self.reply(number)
        case .setDate:
            clockDate = value("str")
            return Self.reply(number)
        case .setTime:
            clockTime = value("str")
            return Self.reply(number)
        case .fileList:
            guard mode == .playback else { return Self.reply(number, status: NovatekStatus.noBuffer) }
            return listing
        case .deleteFile:
            guard let index = files.firstIndex(where: { $0.path == value("str") }) else {
                return Self.reply(number, status: NovatekStatus.noFile)
            }
            guard files[index].attributes & 0x01 == 0 else {
                return Self.reply(number, status: NovatekStatus.fileLocked)
            }
            files.remove(at: index)
            return Self.reply(number)
        case .freeSpace:
            return Self.reply(number, extra: "<Value>5159288832</Value>")
        case .firmwareVersion:
            return Self.reply(number, extra: "<String>DEMO.2026.12.28</String>")
        default:
            return choose(number, par)
        }
    }

    private func choose(_ number: Int, _ par: Int?) -> Data {
        let item = menu.firstIndex { $0.command == number }
        let isMovieSize = number == NovatekCommand.movieSize.rawValue
        guard isMovieSize || item != nil else { return Self.reply(number, status: NovatekStatus.commandNotFound) }
        guard mode == .movie, !isRecording, !isLiveViewOn else { return Self.reply(number, status: Self.wrongState) }
        let count = item.map { menu[$0].options.count } ?? Self.sampleMovieSizes.count
        guard let par, (0..<count).contains(par) else { return Self.reply(number, status: NovatekStatus.parameterError) }
        if let item {
            menu[item].selected = par
        } else {
            movieSize = par
        }
        return Self.reply(number)
    }

    private static func servedPath(_ path: String) -> String {
        var parts = path.split(separator: "\\").map(String.init)
        if let first = parts.first, first.hasSuffix(":") {
            parts.removeFirst()
        }
        return "/" + parts.joined(separator: "/")
    }

    private var menuListing: Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<LIST>\n"
        for item in menu {
            xml += "<Item>\n<Cmd>\(item.command)</Cmd>\n<Name>\(item.name)</Name>\n<MenuList>\n"
            for (index, option) in item.options.enumerated() {
                xml += "<Option>\n<Index>\(index)</Index>\n<Id>\(option)</Id>\n</Option>\n"
            }
            xml += "</MenuList>\n</Item>\n"
        }
        return Data((xml + "</LIST>\n").utf8)
    }

    private var movieSizeListing: Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<LIST>\n"
        for (index, size) in Self.sampleMovieSizes.enumerated() {
            xml += """
                <Item>
                <Name>\(size.name)</Name>
                <Index>\(index)</Index>
                <Size>\(size.frameSize)</Size>
                <FrameRate>\(size.frameRate)</FrameRate>
                <Type>4</Type>
                </Item>

                """
        }
        return Data((xml + "</LIST>\n").utf8)
    }

    private var currentSettings: Data {
        var pairs = [(NovatekCommand.recordingTime.rawValue, 0), (NovatekCommand.movieSize.rawValue, movieSize)]
        pairs += menu.map { ($0.command, $0.selected) }
        let body = pairs.map { "<Cmd>\($0.0)</Cmd>\n<Status>\($0.1)</Status>\n" }.joined()
        return Data("<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<Function>\n\(body)</Function>\n".utf8)
    }

    /// A dark 64 by 36 JPEG.
    private static let thumbnail = Data(base64Encoded: """
        /9j/4AAQSkZJRgABAgAAAQABAAD//gAQTGF2YzYzLjE0LjEwMAD/2wBDAAgYGBwYHCEhISEhISckJygoKCcnJycoKCgrKyszMzMrKysoKCsrMDAzMzc5\
        NzQ0MzQ5OTw8PEhIRUVUVFdnZ3z/xABRAAEBAQEAAAAAAAAAAAAAAAAABQcEAQEBAQEAAAAAAAAAAAAAAAAAAgQBEAEBAAAAAAAAAAAAAAAAAAAAEhEB\
        AAAAAAAAAAAAAAAAAAAAAP/AABEIACQAQAMBEgACEgADEgD/2gAMAwEAAhEDEQA/AMalVloSgSpVZUkEqVWVJBKlVlSQSpVZUkEqVWVJBKlVlSQSpVZU\
        kHcJHAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAB/9k=
        """)!

    private var listing: Data {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<LIST>\n"
        for file in files {
            let name = file.path.split(separator: "\\").last.map(String.init) ?? file.path
            xml += """
                <ALLFile><File>
                <NAME>\(name)</NAME>
                <FPATH>\(file.path)</FPATH>
                <SIZE>\(file.size)</SIZE>
                <TIMECODE>0</TIMECODE>
                <TIME>\(file.time)</TIME>
                <ATTR>\(file.attributes)</ATTR>
                </File></ALLFile>

                """
        }
        return Data((xml + "</LIST>\n").utf8)
    }

    private static func reply(_ command: Int, status: Int = NovatekStatus.ok, extra: String = "") -> Data {
        Data("""
            <?xml version="1.0" encoding="UTF-8" ?>
            <Function>
            <Cmd>\(command)</Cmd>
            <Status>\(status)</Status>
            \(extra)
            </Function>
            """.utf8)
    }
}
