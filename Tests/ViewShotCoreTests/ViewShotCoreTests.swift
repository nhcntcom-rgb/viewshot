import XCTest
@testable import ViewShotCore

final class GeometryTests: XCTestCase {
    func testRectFromAnyDirection() {
        XCTAssertEqual(Geometry.rect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 2, y: 5)), CGRect(x: 2, y: 5, width: 8, height: 15))
    }

    func testGlobalToScreenLocalOnSecondaryScreenAbove() {
        // Primary 1440x900; secondary 1920x1080 sitting above it (Cocoa y = 900).
        let local = Geometry.globalToScreenLocal(CGRect(x: 100, y: -1000, width: 50, height: 50),
                                                 screenFrame: CGRect(x: 0, y: 900, width: 1920, height: 1080), primaryHeight: 900)
        XCTAssertEqual(local, CGRect(x: 100, y: 80, width: 50, height: 50))
    }

    func testClampMove() {
        let r = Geometry.clampMove(CGRect(x: 90, y: -5, width: 20, height: 10), into: CGRect(x: 0, y: 0, width: 100, height: 100))
        XCTAssertEqual(r, CGRect(x: 80, y: 0, width: 20, height: 10))
    }

    func testPixelRectRoundsOutward() {
        XCTAssertEqual(Geometry.pixelRect(CGRect(x: 0.3, y: 0.3, width: 1, height: 1), scale: 2), CGRect(x: 0, y: 0, width: 3, height: 3))
    }

    func testResizeAcrossFlipsNormalizes() {
        let r = Geometry.resize(CGRect(x: 10, y: 10, width: 10, height: 10), handle: .left, to: CGPoint(x: 30, y: 0))
        XCTAssertEqual(r, CGRect(x: 20, y: 10, width: 10, height: 10))
    }

    func testHitHandle() {
        let r = CGRect(x: 0, y: 0, width: 100, height: 50)
        XCTAssertEqual(Geometry.hitHandle(r, at: CGPoint(x: 99, y: 48)), .bottomRight)
        XCTAssertNil(Geometry.hitHandle(r, at: CGPoint(x: 50, y: 25)))
    }

    func testCandidatesSmallestFirstScreenLast() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let big = CGRect(x: 0, y: 0, width: 600, height: 600), small = CGRect(x: 50, y: 50, width: 100, height: 100)
        let far = CGRect(x: 700, y: 700, width: 50, height: 50)
        XCTAssertEqual(Geometry.candidates(at: CGPoint(x: 60, y: 60), windows: [big, small, far], screen: screen), [small, big, screen])
    }
}

final class FileNamerTests: XCTestCase {
    func testPatterns() {
        let d = Date(timeIntervalSince1970: 0)
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(FileNamer.baseName(pattern: .dateTime, date: d, timeZone: utc), "viewshot_1970-01-01_00-00-00")
        XCTAssertEqual(FileNamer.baseName(pattern: .compact, date: d, timeZone: utc), "viewshot_19700101_000000")
        XCTAssertEqual(FileNamer.baseName(pattern: .screenshot, date: d, timeZone: utc), "Screenshot 1970-01-01 at 00.00.00")
    }

    func testUniqueURL() {
        let folder = URL(fileURLWithPath: "/tmp/x")
        let taken: Set<String> = ["/tmp/x/a.png", "/tmp/x/a (2).png"]
        XCTAssertEqual(FileNamer.uniqueURL(in: folder, base: "a", ext: "png", exists: { taken.contains($0.path) }).lastPathComponent, "a (3).png")
    }
}

final class TextLayoutTests: XCTestCase {
    private func box(_ t: String, _ x: CGFloat, _ y: CGFloat, w: CGFloat = 0.1) -> TextBox {
        TextBox(text: t, box: CGRect(x: x, y: y, width: w, height: 0.04))
    }

    func testReadingOrderAndTabs() {
        let boxes = [box("B2", 0.5, 0.21), box("A1", 0.1, 0.1), box("B1", 0.1, 0.2), box("A2", 0.5, 0.1)]
        XCTAssertEqual(TextLayout.plainText(boxes), "A1\tA2\nB1\tB2")
        XCTAssertEqual(TextLayout.plainText(boxes, tabs: false), "A1 A2\nB1 B2")
    }

    func testCloseWordsJoinWithSpace() {
        XCTAssertEqual(TextLayout.plainText([box("Xin", 0.1, 0.1), box("chào", 0.21, 0.1)]), "Xin chào")
    }

    func testMarkdownTable() {
        let boxes = [box("Ten", 0.1, 0.1), box("Gia", 0.5, 0.1), box("C9200", 0.1, 0.2), box("1|2", 0.5, 0.2)]
        XCTAssertEqual(TextLayout.markdownTable(boxes), "| Ten | Gia |\n| --- | --- |\n| C9200 | 1\\|2 |")
        XCTAssertNil(TextLayout.markdownTable([box("one line", 0.1, 0.1)]))
    }
}
