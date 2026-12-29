@testable import DashCamCore
import Foundation
import Testing

struct CameraEndpointTests {
    private let endpoint = CameraEndpoint.standard
    private let clip = CameraFile(
        name: "2026_1228_174512_001.MOV",
        path: #"A:\CARDV\MOVIE\2026_1228_174512_001.MOV"#,
        size: 1,
        recordedAt: nil,
        attributes: 0x20
    )

    @Test func commandStartsWithCustom() {
        #expect(endpoint.commandURL(.fileList).absoluteString == "http://192.168.1.254/?custom=1&cmd=3015")
        #expect(endpoint.commandURL(.changeMode, par: 2).absoluteString == "http://192.168.1.254/?custom=1&cmd=3001&par=2")
    }

    @Test func deletePathKeepsTheDriveColonAndEscapesBackslashes() {
        let url = endpoint.commandURL(.deleteFile, str: clip.path)
        #expect(url.absoluteString
            == "http://192.168.1.254/?custom=1&cmd=4003&str=A:%5CCARDV%5CMOVIE%5C2026_1228_174512_001.MOV")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        #expect(items?.last?.value == clip.path)
    }

    @Test func fileIsServedBelowTheCardRoot() {
        #expect(endpoint.fileURL(clip).absoluteString == "http://192.168.1.254/CARDV/MOVIE/2026_1228_174512_001.MOV")
    }

    @Test func thumbnailIsTheFileWithACommand() {
        #expect(endpoint.thumbnailURL(clip).absoluteString
            == "http://192.168.1.254/CARDV/MOVIE/2026_1228_174512_001.MOV?custom=1&cmd=4001")
    }

    @Test func fileNameWithSpaceIsEscaped() {
        let odd = CameraFile(name: "my clip.MOV", path: #"A:\CARDV\MOVIE\my clip.MOV"#, size: 1, recordedAt: nil, attributes: 0)
        #expect(endpoint.fileURL(odd).absoluteString == "http://192.168.1.254/CARDV/MOVIE/my%20clip.MOV")
    }
}
