import XCTest
@testable import DownloadsCore

final class SupportedHostTests: XCTestCase {
    func testDetectsKnownHosts() {
        XCTAssertEqual(SupportedHost.detect(from: "https://gofile.io/d/abc123"), .gofile)
        XCTAssertEqual(SupportedHost.detect(from: "https://pixeldrain.com/u/xyz789"), .pixeldrain)
        XCTAssertEqual(SupportedHost.detect(from: "https://mega.nz/file/abc#key"), .mega)
        XCTAssertEqual(SupportedHost.detect(from: "https://huggingface.co/org/model/resolve/main/file.bin"), .huggingface)
        XCTAssertEqual(SupportedHost.detect(from: "https://github.com/passs0/downloads/releases/latest"), .github)
        XCTAssertEqual(SupportedHost.detect(from: "https://dropdrive.org/d/abc123"), .dropdrive)
        XCTAssertEqual(SupportedHost.detect(from: "https://example.com/file.zip"), .unknown)
    }

    func testRecommendedThreadsWithinBounds() {
        XCTAssertEqual(SupportedHost.fichier.recommendedThreads, 1)
        XCTAssertEqual(SupportedHost.mega.recommendedThreads, 1)
        XCTAssertEqual(SupportedHost.internetArchive.recommendedThreads, 16)
    }
}
