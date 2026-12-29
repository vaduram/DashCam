import Foundation

/// Builds the URLs the camera understands.
public struct CameraEndpoint: Hashable, Sendable {
    /// The address a Novatek camera has on the Wi-Fi network it creates.
    public static let standard = CameraEndpoint(host: "192.168.1.254")

    let host: String

    func commandURL(_ command: NovatekCommand, par: Int? = nil, str: String? = nil) -> URL {
        // `custom=1` leads the query: the camera ignores a command that starts with anything else.
        var query = "custom=1&cmd=\(command.rawValue)"
        if let par {
            query += "&par=\(par)"
        }
        if let str {
            query += "&str=\(Self.escaped(str, keeping: ":"))"
        }
        return URL(string: "http://\(host)/?\(query)")!
    }

    /// Where the camera's file server hands out `file`: the reported path without its drive letter.
    public func fileURL(_ file: CameraFile) -> URL {
        let path = file.pathComponents.map { Self.escaped($0, keeping: "") }.joined(separator: "/")
        return URL(string: "http://\(host)/\(path)")!
    }

    /// Where the camera hands out a small JPEG of `file`.
    func thumbnailURL(_ file: CameraFile) -> URL {
        URL(string: "\(fileURL(file).absoluteString)?custom=1&cmd=\(NovatekCommand.thumbnail.rawValue)")!
    }

    private static let unreserved = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)
    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    private static func escaped(_ text: String, keeping extra: String) -> String {
        let kept = unreserved.union(extra.utf8)
        var bytes: [UInt8] = []
        for byte in text.utf8 {
            if kept.contains(byte) {
                bytes.append(byte)
            } else {
                bytes.append(UInt8(ascii: "%"))
                bytes.append(hexDigits[Int(byte >> 4)])
                bytes.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}
