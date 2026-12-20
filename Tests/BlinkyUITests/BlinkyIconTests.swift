import XCTest
@testable import Blinky

final class BlinkyIconTests: XCTestCase {
    func testEveryIconCanBeReadAndStaysOnItsGrid() throws {
        for name in BlinkyIcon.Name.allCases {
            let drawing = name.drawing
            let lines = [drawing.first, drawing.second].compactMap { $0 }
            XCTAssertFalse(lines.isEmpty, name.rawValue)
            for line in lines {
                let path = try XCTUnwrap(SVGPath.parse(line), name.rawValue)
                XCTAssertTrue(drawing.box.contains(path.boundingBoxOfPath), "\(name.rawValue) \(path.boundingBoxOfPath)")
            }
        }
    }

    func testReadsNumbersWithoutSpaces() throws {
        let path = try XCTUnwrap(SVGPath.parse("M1 2c.5.5.5 1-1-.5"))
        XCTAssertEqual(path.currentPoint.x, 0, accuracy: 1e-9)
        XCTAssertEqual(path.currentPoint.y, 1.5, accuracy: 1e-9)
    }

    func testArcsGoTheSideTheyAreToldTo() throws {
        let over = try XCTUnwrap(SVGPath.parse("M0 0A5 5 0 0 1 10 0")).boundingBoxOfPath
        XCTAssertEqual(over.minY, -5, accuracy: 0.01)
        let under = try XCTUnwrap(SVGPath.parse("M0 0A5 5 0 0 0 10 0")).boundingBoxOfPath
        XCTAssertEqual(under.maxY, 5, accuracy: 0.01)
        let large = try XCTUnwrap(SVGPath.parse("M0 0A5 5 0 1 1 5 5")).boundingBoxOfPath
        XCTAssertGreaterThan(large.width, 9)
    }

    func testRefusesWhatItCannotRead() {
        XCTAssertNil(SVGPath.parse("M1 2Q3 4 5 6"))
        XCTAssertNil(SVGPath.parse("M1"))
    }
}
