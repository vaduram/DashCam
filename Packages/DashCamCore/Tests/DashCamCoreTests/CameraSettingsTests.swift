@testable import DashCamCore
import Foundation
import Testing

/// Answers each command with the reply given for its number.
private struct ScriptedCamera: CameraTransport {
    let replies: [Int: Data]

    func get(_ url: URL) async throws -> Data {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let number = items.first { $0.name == "cmd" }?.value.flatMap { Int($0) }
        guard let reply = number.flatMap({ replies[$0] }) else { throw CameraError.unreachable }
        return reply
    }
}

struct CameraSettingsTests {
    /// The sample reply of the NT9666x Wi-Fi Command User Guide, section 5.3.31, shortened to two items.
    private let guideMenu = Data("""
        <?xml version="1.0" encoding="UTF-8" ?>
        <LIST>
        <Item>
          <Cmd>1002</Cmd>
          <Name>PHOTO_SIZE</Name>
          <MenuList>
            <Option><Index>0</Index><Id>12M</Id></Option>
            <Option><Index>1</Index><Id>10M</Id></Option>
          </MenuList>
        </Item>
        <Item>
          <Cmd>2003</Cmd>
          <Name>MOVIE_CYCLIC_REC</Name>
          <MenuList>
            <Option><Index>0</Index><Id>OFF</Id></Option>
            <Option><Index>1</Index><Id>3MIN</Id></Option>
            <Option><Index>2</Index><Id>5MIN</Id></Option>
            <Option><Index>3</Index><Id>10MIN</Id></Option>
          </MenuList>
        </Item>
        </LIST>
        """.utf8)

    /// Section 5.3.30 of the guide, shortened: the indexes are not consecutive.
    private let guideSizes = Data("""
        <?xml version="1.0" encoding="UTF-8" ?>
        <LIST>
        <Item><Name>UHD P24</Name><Index>0</Index><Size>2880*2160</Size><FrameRate>24</FrameRate><Type>1</Type></Item>
        <Item><Name>FHD P60</Name><Index>4</Index><Size>1920*1080</Size><FrameRate>60</FrameRate><Type>4</Type></Item>
        </LIST>
        """.utf8)

    private func queries(_ camera: DemoCamera) async -> [String] {
        await camera.requests.map { URLComponents(url: $0, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? "" }
    }

    @Test func readsTheGuideMenu() throws {
        let items = try CameraMenu.items(guideMenu)
        #expect(items.map(\.name) == ["PHOTO_SIZE", "MOVIE_CYCLIC_REC"])
        #expect(items[1].command == NovatekCommand(rawValue: 2003))
        #expect(items[1].options.map(\.name) == ["OFF", "3MIN", "5MIN", "10MIN"])
        #expect(items[1].options.map(\.index) == [0, 1, 2, 3])
        #expect(items[1].selected == nil)
    }

    @Test func readsTheGuideMovieSizes() throws {
        let sizes = try #require(try CameraMenu.movieSizes(guideSizes))
        #expect(sizes.command == .movieSize)
        #expect(sizes.name == CameraSetting.movieSizeName)
        #expect(sizes.options.map(\.index) == [0, 4])
        #expect(sizes.options[1] == CameraSetting.Option(index: 4, name: "FHD P60", frameSize: "1920*1080", frameRate: 60))
    }

    @Test func currentValuesPairEachCommandWithItsIndex() throws {
        let reply = Data("<Function><Cmd>2016</Cmd><Status>0</Status><Cmd>2003</Cmd><Status>1</Status><Cmd>2005</Cmd><Status>6</Status></Function>".utf8)
        let current = try CameraMenu.currentValues(reply)
        #expect(current[NovatekCommand(rawValue: 2003)] == 1)
        #expect(current[NovatekCommand(rawValue: 2005)] == 6)
        #expect(current.count == 3)
    }

    @Test func aRefusedQueryCarriesTheStatus() {
        let refusal = Data("<Function><Cmd>3014</Cmd><Status>-256</Status></Function>".utf8)
        #expect(throws: CameraError.rejected(command: .currentSettings, status: -256)) {
            try CameraMenu.currentValues(refusal)
        }
        #expect(throws: CameraError.rejected(command: .menuItems, status: -256)) {
            try CameraMenu.items(Data("<Function><Cmd>3031</Cmd><Status>-256</Status></Function>".utf8))
        }
        #expect(throws: CameraError.unreadableReply) {
            try CameraMenu.items(Data("<html>hello</html>".utf8))
        }
    }

    @Test func anItemIsASwitchOnlyWithOffAndOn() {
        let option = { (index: Int, name: String) in CameraSetting.Option(index: index, name: name) }
        let wdr = CameraSetting(command: NovatekCommand(rawValue: 2004), name: "MOVIE_WDR", options: [option(0, "OFF"), option(1, "ON")])
        let reversed = CameraSetting(command: NovatekCommand(rawValue: 2004), name: "MOVIE_WDR", options: [option(0, "On"), option(1, "Off")])
        let sensor = CameraSetting(command: NovatekCommand(rawValue: 2011), name: "GSENSOR", options: [option(0, "OFF"), option(1, "LOW"), option(2, "HIGH")])
        #expect(wdr.switchIndexes?.off == 0)
        #expect(wdr.switchIndexes?.on == 1)
        #expect(reversed.switchIndexes?.on == 0)
        #expect(sensor.switchIndexes == nil)
    }

    @Test func settingsOfTheDemoCameraCarryTheChoiceInForce() async throws {
        let client = CameraClient(transport: DemoCamera())
        let settings = try await client.settings()
        #expect(settings.first?.name == CameraSetting.movieSizeName)
        #expect(settings.first?.selectedOption?.name == "UHD P30")
        #expect(settings.count == DemoCamera.sampleMenu.count + 1)
        let loop = try #require(settings.first { $0.name == "MOVIE_CYCLIC_REC" })
        #expect(loop.selectedOption?.name == "3MIN")
    }

    /// The LAMAX T10 names the movie size among its menu items and lists the sizes apart as well.
    @Test func aMovieSizeListedTwiceShowsOnce() async throws {
        let menu = Data("""
            <LIST>
            <Item><Cmd>2002</Cmd><Name>MOVIE_SIZE</Name><MenuList>
              <Option><Index>0</Index><Id>3840x2160P30</Id></Option>
              <Option><Index>1</Index><Id>2560x1440P30</Id></Option>
            </MenuList></Item>
            <Item><Cmd>2004</Cmd><Name>MOVIE_WDR</Name><MenuList>
              <Option><Index>0</Index><Id>OFF</Id></Option>
              <Option><Index>1</Index><Id>ON</Id></Option>
            </MenuList></Item>
            </LIST>
            """.utf8)
        let sizes = Data("""
            <LIST>
            <Item><Name>3840x2160P30</Name><Index>0</Index><Size>2160</Size><FrameRate>30</FrameRate><Type>1</Type></Item>
            <Item><Name>2560x1440P30</Name><Index>1</Index><Size>1440</Size><FrameRate>30</FrameRate><Type>1</Type></Item>
            </LIST>
            """.utf8)
        let current = Data("<Function><Cmd>2002</Cmd><Status>1</Status><Cmd>2004</Cmd><Status>1</Status></Function>".utf8)
        let client = CameraClient(transport: ScriptedCamera(replies: [3031: menu, 3030: sizes, 3014: current]))

        let settings = try await client.settings()

        #expect(settings.map(\.name) == ["MOVIE_SIZE", "MOVIE_WDR"])
        #expect(settings[0].selectedOption?.frameSize == "1440")
    }

    @Test func aChangeIsStoredByTheCamera() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.openMenu()
        let loop = try #require(try await session.client.settings().first { $0.name == "MOVIE_CYCLIC_REC" })

        try await session.client.change(loop, to: 2)

        #expect(await camera.menu.first { $0.command == 2003 }?.selected == 2)
        #expect(await queries(camera).suffix(2) == ["custom=1&cmd=2003&par=2", "custom=1&cmd=3021"])
        #expect(try await session.client.settings().first { $0.name == "MOVIE_CYCLIC_REC" }?.selected == 2)
    }

    @Test func theMovieSizeChangesLikeAnyItem() async throws {
        let camera = DemoCamera()
        let session = CameraSession(client: CameraClient(transport: camera))
        try await session.openMenu()
        let sizes = try #require(try await session.client.settings().first)
        try await session.client.change(sizes, to: 3)
        #expect(await camera.movieSize == 3)
    }

    @Test func aRecordingCameraRefusesAChange() async throws {
        let camera = DemoCamera()
        let client = CameraClient(transport: camera)
        let loop = try #require(try await client.settings().first { $0.name == "MOVIE_CYCLIC_REC" })
        await #expect(throws: CameraError.rejected(command: NovatekCommand(rawValue: 2003), status: -13)) {
            try await client.change(loop, to: 2)
        }
        #expect(await queries(camera).contains("custom=1&cmd=3021") == false)
    }

    @Test func theClockGoesAsDateAndTime() async throws {
        let camera = DemoCamera()
        let client = CameraClient(transport: camera)
        let zone = try #require(TimeZone(secondsFromGMT: 3600))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let moment = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 7, minute: 5, second: 9)))

        try await client.setClock(to: moment, timeZone: zone)

        #expect(await camera.clockDate == "2026-03-09")
        #expect(await camera.clockTime == "07:05:09")
        #expect(await camera.requests.last?.absoluteString == "http://192.168.1.254/?custom=1&cmd=3006&str=07:05:09")
    }
}
