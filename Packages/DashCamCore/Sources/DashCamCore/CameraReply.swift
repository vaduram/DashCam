import Foundation

public enum CameraError: Error, Equatable, Sendable {
    /// Nothing answered: the phone is not on the camera's Wi-Fi, the camera is off, or the request timed out.
    case unreachable
    case http(status: Int)
    case unreadableReply
    /// The camera answered with a non-zero `<Status>`.
    case rejected(command: NovatekCommand, status: Int)
}

/// `<Function><Cmd>…</Cmd><Status>…</Status>[<Value>…</Value>][<String>…</String>]</Function>`
struct CommandReply: Equatable {
    let status: Int
    let value: String?
    let string: String?

    init?(_ data: Data) {
        let scanner = TagScanner(data)
        guard let function = scanner.firstContent(of: "Function", in: scanner.all),
              let statusText = scanner.text(of: "Status", in: function),
              let status = Int(statusText.filter { !$0.isWhitespace })
        else { return nil }
        self.status = status
        value = scanner.text(of: "Value", in: function)
        string = scanner.text(of: "String", in: function)
    }

    /// For a list reply that held no entry: throws what the camera sent in the list's place, and returns when
    /// the list is simply empty.
    static func explainEmptyList(_ data: Data, command: NovatekCommand) throws {
        if let reply = CommandReply(data), reply.status != NovatekStatus.ok {
            throw CameraError.rejected(command: command, status: reply.status)
        }
        guard TagScanner(data).mentions("LIST") else { throw CameraError.unreadableReply }
    }
}
