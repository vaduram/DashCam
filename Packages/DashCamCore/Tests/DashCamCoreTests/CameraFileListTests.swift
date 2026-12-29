@testable import DashCamCore
import Foundation
import Testing

struct CameraFileListTests {
    private let zone = TimeZone(secondsFromGMT: 3600)!

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    /// The sample reply of the NT9666x Wi-Fi Command User Guide, section 5.3.15, shortened to three files.
    private let guideSample = Data(#"""
        <xml version="1.0" encoding="UTF-8" ?>
        <LIST>
        <ALLFile>
        <File>
        <NAME>2000_0101_002223_001.JPG</NAME>
        <FPATH>A:\NOVATEK\PHOTO\2000_0101_002223_001.JPG</FPATH>
        <SIZE>2794693</SIZE>
        <TIMECODE>673252044</TIMECODE>
        <TIME>2000/01/01 00:22:24</TIME>
        <ATTR>32</ATTR>
        </File>
        </ALLFile>
        <ALLFile>
        <File>
        <NAME>2014_0516_115639_041.MOV</NAME>
        <FPATH>A:\NOVATEK\MOVIE\2014_0516_115639_041.MOV</FPATH>
        <SIZE>295976740</SIZE>
        <TIMECODE>1152409459</TIMECODE>
        <TIME>2014/05/16 11:59:38</TIME>
        <ATTR>33</ATTR>
        </File>
        </ALLFile>
        <ALLFile>
        <File>
        <NAME>2014_0516_120239_043.MOV</NAME>
        <FPATH>A:\NOVATEK\MOVIE\2014_0516_120239_043.MOV</FPATH>
        <SIZE>295911204</SIZE>
        <TIMECODE>1152409779</TIMECODE>
        <TIME>2014/05/16 12:05:38</TIME>
        <ATTR>32</ATTR>
        </File>
        </ALLFile>
        </LIST>
        """#.utf8)

    @Test func readsTheGuideSampleNewestFirst() throws {
        let files = try CameraFileList.parse(guideSample, timeZone: zone)
        #expect(files.map(\.name) == ["2014_0516_120239_043.MOV", "2014_0516_115639_041.MOV", "2000_0101_002223_001.JPG"])
        let newest = try #require(files.first)
        #expect(newest.path == #"A:\NOVATEK\MOVIE\2014_0516_120239_043.MOV"#)
        #expect(newest.size == 295_911_204)
        #expect(newest.recordedAt == date(2014, 5, 16, 12, 5, 38))
        #expect(newest.kind == .video)
        #expect(!newest.isReadOnly)
        #expect(files[1].isReadOnly)
        #expect(files[2].kind == .photo)
    }

    @Test func aClipStartsAtTheTimeInItsName() throws {
        let files = try CameraFileList.parse(guideSample, timeZone: zone)
        #expect(files[0].startedAt == date(2014, 5, 16, 12, 2, 39))
        #expect(files[0].duration == 179)
        #expect(files[2].duration == nil)
    }

    @Test func aNameWithoutATimeGivesNoLength() {
        let closed = date(2026, 12, 28, 17, 45, 12)
        let clip = CameraFile(name: "clip.MOV", path: #"A:\CARDV\MOVIE\clip.MOV"#, size: 1, recordedAt: closed, attributes: 0x20)
        #expect(clip.startedAt == closed)
        #expect(clip.duration == nil)
    }

    @Test func protectedClipsAreReadOnlyOrInAFolderForThem() {
        func clip(_ path: String, attributes: Int = 0x20) -> CameraFile {
            CameraFile(name: "a.MOV", path: path, size: 1, recordedAt: nil, attributes: attributes)
        }
        #expect(clip(#"A:\CARDV\MOVIE\a.MOV"#).isProtected == false)
        #expect(clip(#"A:\CARDV\MOVIE\a.MOV"#, attributes: 0x21).isProtected)
        #expect(clip(#"A:\CARDV\RO\a.MOV"#).isProtected)
        #expect(clip(#"A:\CARDV\RO\a.MOV"#).isParking == false)
        #expect(clip(#"A:\CARDV\Movie\Parking\a.MOV"#).isParking)
        #expect(clip(#"A:\CARDV\Movie\Parking\a.MOV"#).isProtected)
        #expect(clip(#"A:\CARDV\MOVIE\PARKING"#).isParking == false)
    }

    @Test func filtersCountTheDemoCard() async throws {
        let client = CameraClient(transport: DemoCamera())
        try await client.setMode(.playback)
        let files = try await client.files()
        let counts = ClipFilter.allCases.map { filter in files.filter(filter.matches).count }
        #expect(counts == [8, 2, 1, 1])
    }

    @Test func tagNamesMatchInAnyCase() throws {
        let data = Data(#"<list><allfile><file><name>a.mp4</name><fpath>A:\X\a.mp4</fpath><size>7</size></file></allfile></list>"#.utf8)
        let file = try #require(try CameraFileList.parse(data, timeZone: zone).first)
        #expect(file.name == "a.mp4")
        #expect(file.size == 7)
        #expect(file.attributes == 0)
    }

    @Test func timeFallsBackToTheFileName() throws {
        let data = Data(#"<LIST><ALLFile><File><FPATH>A:\CARDV\MOVIE\20260901194216_000002.TS</FPATH></File></ALLFile></LIST>"#.utf8)
        let file = try #require(try CameraFileList.parse(data, timeZone: zone).first)
        #expect(file.name == "20260901194216_000002.TS")
        #expect(file.recordedAt == date(2026, 9, 1, 19, 42, 16))
    }

    @Test func impossibleTimeIsNoTime() throws {
        let data = Data(#"<LIST><ALLFile><File><NAME>clip.MOV</NAME><FPATH>A:\clip.MOV</FPATH><TIME>2026/13/40 25:61:61</TIME></File></ALLFile></LIST>"#.utf8)
        let file = try #require(try CameraFileList.parse(data, timeZone: zone).first)
        #expect(file.recordedAt == nil)
    }

    @Test func filesWithoutATimeComeLast() throws {
        let data = Data(#"""
            <LIST>
            <ALLFile><File><NAME>b.MOV</NAME><FPATH>A:\b.MOV</FPATH></File></ALLFile>
            <ALLFile><File><NAME>a.MOV</NAME><FPATH>A:\a.MOV</FPATH><TIME>2026/01/02 03:04:05</TIME></File></ALLFile>
            <ALLFile><File><NAME>c.MOV</NAME><FPATH>A:\c.MOV</FPATH></File></ALLFile>
            </LIST>
            """#.utf8)
        #expect(try CameraFileList.parse(data, timeZone: zone).map(\.name) == ["a.MOV", "c.MOV", "b.MOV"])
    }

    @Test func emptyCardIsAnEmptyList() throws {
        #expect(try CameraFileList.parse(Data("<?xml version=\"1.0\" ?><LIST></LIST>".utf8), timeZone: zone).isEmpty)
        #expect(try CameraFileList.parse(Data("<LIST/>".utf8), timeZone: zone).isEmpty)
    }

    @Test func refusalCarriesTheStatus() {
        let data = Data("<Function><Cmd>3015</Cmd><Status>-3</Status></Function>".utf8)
        #expect(throws: CameraError.rejected(command: .fileList, status: -3)) {
            try CameraFileList.parse(data, timeZone: zone)
        }
    }

    @Test func anythingElseIsUnreadable() {
        #expect(throws: CameraError.unreadableReply) {
            try CameraFileList.parse(Data("<html><body>404</body></html>".utf8), timeZone: zone)
        }
    }

    @Test func pathComponentsDropTheDrive() {
        let file = CameraFile(name: "x.MOV", path: #"A:\CARDV\MOVIE\x.MOV"#, size: 0, recordedAt: nil, attributes: 0)
        #expect(file.pathComponents == ["CARDV", "MOVIE", "x.MOV"])
    }

    @Test func entitiesInNamesAreDecoded() throws {
        let data = Data(#"<LIST><ALLFile><File><NAME>a&amp;b.MOV</NAME><FPATH>A:\a&amp;b.MOV</FPATH></File></ALLFile></LIST>"#.utf8)
        #expect(try CameraFileList.parse(data, timeZone: zone).first?.path == #"A:\a&b.MOV"#)
    }
}
