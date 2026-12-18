import XCTest
@testable import MonoClone

final class LocalServerConfigTests: XCTestCase {
    func testParsesKeysCommentsAndQuotes() {
        let v = LocalServerConfig.parse("# note\nMONOCLONE_SERVER_HOST = box.local\n\nMONOCLONE_SERVER_USER=\"sam\"\nbad line\n")
        XCTAssertEqual(v["MONOCLONE_SERVER_HOST"], "box.local")
        XCTAssertEqual(v["MONOCLONE_SERVER_USER"], "sam")
        XCTAssertEqual(v.count, 2)
    }

    func testDefaultsAreNeutralWithoutAFile() {
        XCTAssertEqual(LocalServerConfig.defaultURL([:]), "http://your-server.local:8787")
        XCTAssertEqual(LocalServerConfig.serverHome([:]), "/home/user")
    }

    func testBuildsAddressAndHomeFromValues() {
        let v = ["MONOCLONE_SERVER_HOST": "box.local", "MONOCLONE_SERVER_PORT": "9000", "MONOCLONE_SERVER_USER": "sam"]
        XCTAssertEqual(LocalServerConfig.defaultURL(v), "http://box.local:9000")
        XCTAssertEqual(LocalServerConfig.serverHome(v), "/home/sam")
        XCTAssertEqual(LocalServerConfig.serverHome(["MONOCLONE_SERVER_HOME": "/srv/mc/"]), "/srv/mc")
        XCTAssertEqual(LocalServerConfig.defaultURL(["MONOCLONE_SERVER_URL": "https://x.example"]), "https://x.example")
    }
}
