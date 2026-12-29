import Foundation

/// One item of the camera's own menu with the choices it offers. The camera lists them itself, so the set differs
/// from one model to the next.
public struct CameraSetting: Identifiable, Hashable, Sendable {
    public struct Option: Hashable, Sendable {
        /// What the command takes as its parameter.
        public let index: Int
        /// The camera's word for the choice: `3MIN`, `ON`, `+1.0`, `UHD P30`.
        public let name: String
        /// Of a movie size only: `3840*2160`.
        public let frameSize: String?
        /// Of a movie size only: frames per second.
        public let frameRate: Int?

        public init(index: Int, name: String, frameSize: String? = nil, frameRate: Int? = nil) {
            self.index = index
            self.name = name
            self.frameSize = frameSize
            self.frameRate = frameRate
        }
    }

    /// The name given here to the movie size list, which the camera sends apart from its menu and without a name.
    public static let movieSizeName = "MOVIE_SIZE"

    public let command: NovatekCommand
    /// The camera's name of the item: `MOVIE_CYCLIC_REC`.
    public let name: String
    public let options: [Option]
    /// The index of the choice in force; nil when the camera did not report one.
    public var selected: Int?

    public init(command: NovatekCommand, name: String, options: [Option], selected: Int? = nil) {
        self.command = command
        self.name = name
        self.options = options
        self.selected = selected
    }

    public var id: Int { command.rawValue }

    public var selectedOption: Option? {
        options.first { $0.index == selected }
    }

    /// The indexes of `OFF` and `ON` when these two are all the item offers.
    public var switchIndexes: (off: Int, on: Int)? {
        guard options.count == 2,
              let off = options.first(where: { $0.name.uppercased() == "OFF" }),
              let on = options.first(where: { $0.name.uppercased() == "ON" })
        else { return nil }
        return (off.index, on.index)
    }
}

enum CameraMenu {
    /// Items of a `cmd=3031` reply, in the camera's order.
    static func items(_ data: Data) throws -> [CameraSetting] {
        let scanner = TagScanner(data)
        let items = scanner.contents(of: "Item", in: scanner.all).compactMap { block -> CameraSetting? in
            guard let number = scanner.text(of: "Cmd", in: block).flatMap({ Int($0) }),
                  let name = scanner.text(of: "Name", in: block), !name.isEmpty
            else { return nil }
            let options = scanner.contents(of: "Option", in: block).compactMap { option -> CameraSetting.Option? in
                guard let index = scanner.text(of: "Index", in: option).flatMap({ Int($0) }),
                      let id = scanner.text(of: "Id", in: option)
                else { return nil }
                return CameraSetting.Option(index: index, name: id)
            }
            guard !options.isEmpty else { return nil }
            return CameraSetting(command: NovatekCommand(rawValue: number), name: name, options: options)
        }
        if items.isEmpty {
            try CommandReply.explainEmptyList(data, command: .menuItems)
        }
        return items
    }

    /// The sizes of a `cmd=3030` reply as one setting; nil when the camera lists none.
    static func movieSizes(_ data: Data) throws -> CameraSetting? {
        let scanner = TagScanner(data)
        let options = scanner.contents(of: "Item", in: scanner.all).compactMap { block -> CameraSetting.Option? in
            guard let index = scanner.text(of: "Index", in: block).flatMap({ Int($0) }),
                  let name = scanner.text(of: "Name", in: block), !name.isEmpty
            else { return nil }
            return CameraSetting.Option(
                index: index,
                name: name,
                frameSize: scanner.text(of: "Size", in: block),
                frameRate: scanner.text(of: "FrameRate", in: block).flatMap { Int($0) }
            )
        }
        guard !options.isEmpty else {
            try CommandReply.explainEmptyList(data, command: .movieSizes)
            return nil
        }
        return CameraSetting(command: .movieSize, name: CameraSetting.movieSizeName, options: options)
    }

    /// The choice in force per command, from a `cmd=3014` reply. It is one `<Function>` holding a run of `<Cmd>`
    /// and `<Status>` pairs, where the status is the index and not a result.
    static func currentValues(_ data: Data) throws -> [NovatekCommand: Int] {
        let scanner = TagScanner(data)
        guard let function = scanner.firstContent(of: "Function", in: scanner.all) else {
            throw CameraError.unreadableReply
        }
        let commands = scanner.contents(of: "Cmd", in: function).map { Int(scanner.text($0)) }
        let values = scanner.contents(of: "Status", in: function).map { Int(scanner.text($0)) }
        guard !commands.isEmpty, commands.count == values.count else { throw CameraError.unreadableReply }
        if commands.count == 1, commands[0] == NovatekCommand.currentSettings.rawValue {
            throw CameraError.rejected(command: .currentSettings, status: values[0] ?? NovatekStatus.commandNotFound)
        }
        var current: [NovatekCommand: Int] = [:]
        for (command, value) in zip(commands, values) {
            if let command, let value {
                current[NovatekCommand(rawValue: command)] = value
            }
        }
        return current
    }
}
