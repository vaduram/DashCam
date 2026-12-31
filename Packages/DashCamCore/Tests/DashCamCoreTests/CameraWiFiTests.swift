import DashCamCore
import Testing

struct CameraWiFiTests {
    @Test func theNameLosesTheBlanksAroundIt() {
        let wifi = CameraWiFi(name: " LAMAX_T10 \n", password: "12345678")
        #expect(wifi.name == "LAMAX_T10")
        #expect(wifi.isUsable)
    }

    @Test func thePasswordKeepsItsBlanks() {
        #expect(CameraWiFi(name: "camera", password: " 1234567").password == " 1234567")
    }

    @Test func aNameNeedsOneToThirtyTwoBytes() {
        #expect(!CameraWiFi(name: "  ", password: "12345678").isUsable)
        #expect(CameraWiFi(name: String(repeating: "a", count: 32), password: "12345678").isUsable)
        #expect(!CameraWiFi(name: String(repeating: "a", count: 33), password: "12345678").isUsable)
        // Sixteen letters of two bytes each fill the name; one more byte is too much.
        #expect(CameraWiFi(name: String(repeating: "č", count: 16), password: "12345678").isUsable)
        #expect(!CameraWiFi(name: String(repeating: "č", count: 16) + "a", password: "12345678").isUsable)
    }

    @Test func aPasswordNeedsEightToSixtyThreeCharacters() {
        #expect(!CameraWiFi(name: "camera", password: "1234567").isUsable)
        #expect(CameraWiFi(name: "camera", password: "12345678").isUsable)
        #expect(CameraWiFi(name: "camera", password: String(repeating: "1", count: 63)).isUsable)
        #expect(!CameraWiFi(name: "camera", password: String(repeating: "1", count: 64)).isUsable)
    }
}
