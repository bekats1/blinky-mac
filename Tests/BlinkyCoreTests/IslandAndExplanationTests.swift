import XCTest
@testable import BlinkyCore

final class IslandLayoutTests: XCTestCase {
    private let notch = IslandNotch(size: CGSize(width: 185, height: 32), isReal: true)

    func testHiddenIslandIsExactlyTheNotch() {
        XCTAssertEqual(IslandLayout(.hidden, notch: notch).size, notch.size)
        XCTAssertEqual(IslandLayout(.hidden, notch: .pretend).size.height, 0)
    }

    func testBlinkyStaysInsideAndClearOfTheCamera() {
        for notch in [notch, .pretend] {
            for stage in [IslandStage.face(controls: 0), .face(controls: 2), .face(controls: 3),
                          .open(contentHeight: 200, hasWords: true), .open(contentHeight: 20, hasWords: true),
                          .open(contentHeight: 120, hasWords: false), .open(contentHeight: 0, hasWords: false, fieldHeight: 36),
                          .open(contentHeight: 70, hasWords: true, fieldHeight: 36)] {
                let layout = IslandLayout(stage, notch: notch)
                let body = layout.blinkySize * 0.33 // half of his body
                XCTAssertLessThanOrEqual(abs(layout.blinkyCenter.x) + body, layout.size.width / 2, "\(stage)")
                XCTAssertGreaterThanOrEqual(layout.size.height - layout.blinkyCenter.y - body, 19, "room below him, \(stage)")
                let isUnderCamera = abs(layout.blinkyCenter.x) - body < notch.size.width / 2 && layout.blinkyCenter.y - body < notch.size.height - 1
                XCTAssertFalse(isUnderCamera, "\(stage)")
            }
        }
    }

    func testHeLooksOutFromBehindTheNotch() {
        for notch in [notch, .pretend] {
            let peek = IslandLayout(.peek, notch: notch), face = IslandLayout(.face(controls: 0), notch: notch)
            let body = peek.blinkySize * 0.33
            XCTAssertLessThan(peek.blinkyCenter.y - body, notch.size.height, "the top of his head is still behind it")
            XCTAssertGreaterThan(peek.blinkyCenter.y, notch.size.height + 5, "his eyes are not")
            XCTAssertGreaterThanOrEqual(peek.size.height - peek.blinkyCenter.y - body, 8, "room below him")
            XCTAssertLessThan(peek.size.height, face.size.height, "less than when he is out")
            XCTAssertTrue(peek.contains(CGPoint(x: 0, y: 5)), "stays while the pointer is on the notch")
        }
    }

    /// Only the notch itself calls him: the menu bar beside and below it belongs to other apps.
    func testThePointerOnTheNotchBringsHim() {
        XCTAssertTrue(notch.isUnder(CGPoint(x: 0, y: 0)))
        XCTAssertTrue(notch.isUnder(CGPoint(x: notch.size.width / 2 - 1, y: notch.size.height - 1)))
        XCTAssertFalse(notch.isUnder(CGPoint(x: notch.size.width / 2 + 4, y: 5)))
        XCTAssertFalse(notch.isUnder(CGPoint(x: 0, y: notch.size.height + 2)))
        XCTAssertTrue(IslandNotch.pretend.isUnder(CGPoint(x: 10, y: 0)))
        XCTAssertFalse(IslandNotch.pretend.isUnder(CGPoint(x: 10, y: 12)), "a menu bar without a notch")
    }

    func testGrowsWithWhatHeHasToSay() {
        let short = IslandLayout(.open(contentHeight: 20, hasWords: true), notch: notch)
        let long = IslandLayout(.open(contentHeight: 220, hasWords: true), notch: notch)
        XCTAssertGreaterThanOrEqual(short.size.height, 32 + 66)
        XCTAssertEqual(long.size.height, 32 + 6 + 220 + 14)
        XCTAssertTrue(long.contains(CGPoint(x: 190, y: 200)))
        XCTAssertFalse(short.contains(CGPoint(x: 0, y: 200)))
        XCTAssertFalse(IslandLayout(.hidden, notch: .pretend).contains(CGPoint(x: 0, y: 0)))
    }
}

extension IslandLayoutTests {
    func testTheFieldIsAlwaysAtTheBottom() throws {
        for notch in [notch, .pretend] {
            for fieldHeight in [CGFloat(36), 110] {
                for (contentHeight, hasWords) in [(CGFloat(0), false), (20, true), (90, true), (200, false)] {
                    let layout = IslandLayout(.open(contentHeight: contentHeight, hasWords: hasWords, fieldHeight: fieldHeight), notch: notch)
                    let field = try XCTUnwrap(layout.field)
                    XCTAssertEqual(field.midX, 0)
                    XCTAssertEqual(field.maxY + IslandLayout.edge, layout.size.height)
                    XCTAssertGreaterThan(field.minY, layout.contentTop + contentHeight)
                    XCTAssertGreaterThan(field.minY, layout.blinkyCenter.y + layout.blinkySize * 0.33 + 8, "room below him")
                }
            }
        }
        XCTAssertNil(IslandLayout(.open(contentHeight: 90, hasWords: true), notch: notch).field)
    }

    func testThereIsRoomForHisButtons() {
        func wing(_ stage: IslandStage) -> CGFloat { (IslandLayout(stage, notch: notch).size.width - notch.size.width) / 2 }
        for count in [2, 3] { XCTAssertGreaterThanOrEqual(wing(.face(controls: count)), CGFloat(count) * 32 + 4) }
        XCTAssertGreaterThanOrEqual(wing(.open(contentHeight: 70, hasWords: true)), 3 * 32 + 4)
        let cards = IslandLayout(.open(contentHeight: 120, hasWords: false), notch: notch)
        XCTAssertTrue(cards.blinkyIsBesideNotch)
        XCTAssertLessThan(cards.blinkyCenter.x + cards.blinkySize * 0.33, -notch.size.width / 2 - (4 + 30 + 2 + 30), "two buttons beside him, 30 wide and 2 apart")
        for stage in [IslandStage.hidden, .peek, .face(controls: 2), .open(contentHeight: 70, hasWords: true), .open(contentHeight: 0, hasWords: false, fieldHeight: 36)] {
            XCTAssertFalse(IslandLayout(stage, notch: notch).blinkyIsBesideNotch, "\(stage)")
        }
    }

    func testBlinkyStaysWhereHeIsWhenTheFieldOpens() {
        let face = IslandLayout(.face(controls: 3), notch: notch)
        let typing = IslandLayout(.open(contentHeight: 0, hasWords: false, fieldHeight: 36), notch: notch)
        XCTAssertEqual(typing.blinkyCenter, face.blinkyCenter)
        XCTAssertEqual(typing.blinkySize, face.blinkySize)
    }
}

final class ExplanationLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 33, width: 1512, height: 949)
    private let size = CGSize(width: 320, height: 90)

    func testWordsNeverCoverTheTargetOrLeaveTheScreen() {
        for x in stride(from: CGFloat(0), through: 1480, by: 148) {
            for y in stride(from: CGFloat(33), through: 950, by: 131) {
                let target = CGRect(x: x, y: y, width: 60, height: 24)
                let place = ExplanationLayout.place(size, near: target, gap: 60, avoiding: [], in: screen)
                XCTAssertFalse(place.coversTarget)
                XCTAssertFalse(place.frame.intersects(target), "\(target)")
                XCTAssertTrue(screen.contains(place.frame), "\(target)")
                XCTAssertLessThan(ExplanationLayout.distance(place.frame, target), 140, "stays close to \(target)")
            }
        }
    }

    func testStepsDoNotCoverEachOther() {
        // A sidebar: the targets are close together, their words are not.
        var taken: [CGRect] = []
        for row in 0..<6 {
            let target = CGRect(x: 40, y: 200 + CGFloat(row) * 34, width: 160, height: 28)
            let place = ExplanationLayout.place(size, near: target, gap: 60, avoiding: taken, in: screen)
            for other in taken { XCTAssertFalse(other.intersects(place.frame), "step \(row + 1)") }
            taken.append(place.frame)
        }
    }

    func testAWholeWindowGetsItsWordsOnTop() {
        let place = ExplanationLayout.place(size, near: screen.insetBy(dx: 4, dy: 4), gap: 60, avoiding: [], in: screen)
        XCTAssertTrue(place.coversTarget)
        XCTAssertTrue(screen.contains(place.frame))
    }

    func testArrowEndsJustOutsideTheTarget() throws {
        let target = CGRect(x: 700, y: 400, width: 80, height: 30)
        let words = ExplanationLayout.place(size, near: target, gap: 60, avoiding: [], in: screen).frame
        let arrow = try XCTUnwrap(ExplanationLayout.arrow(from: words, to: target))
        XCTAssertFalse(target.contains(arrow.end))
        XCTAssertLessThan(ExplanationLayout.distance(CGRect(origin: arrow.end, size: .zero), target), 12)
        XCTAssertFalse(words.contains(arrow.start))
        XCTAssertNil(ExplanationLayout.arrow(from: CGRect(x: 790, y: 400, width: 100, height: 30), to: target), "right next to it")
    }

    func testASidebarGetsItsWordsInAColumnInTheSameOrder() throws {
        let island = CGRect(x: 566, y: 0, width: 380, height: 129)
        for x in [CGFloat(20), 1200] { // Room on the right, or only on the left.
            let rows = (0..<6).map { CGRect(x: x, y: 200 + CGFloat($0) * 34, width: 200, height: 28) }
            let frames = try XCTUnwrap(ExplanationLayout.column(rows.map { _ in size }, beside: rows, avoiding: island, in: screen))
            for (index, frame) in frames.enumerated() {
                XCTAssertTrue(screen.contains(frame))
                XCTAssertFalse(rows.contains(where: frame.intersects))
                if index > 0 { XCTAssertGreaterThan(frame.minY, frames[index - 1].maxY) }
                let arrow = ExplanationLayout.sidewaysArrow(from: frame, to: rows[index])
                XCTAssertEqual(arrow.end.y, rows[index].midY)
                XCTAssertFalse(rows.contains { $0.contains(arrow.end) })
            }
        }
        let scattered = [CGRect(x: 0, y: 200, width: 50, height: 20), CGRect(x: 400, y: 300, width: 50, height: 20), CGRect(x: 900, y: 400, width: 50, height: 20)]
        XCTAssertNil(ExplanationLayout.column(scattered.map { _ in size }, beside: scattered, avoiding: island, in: screen))
    }

    func testReadingTimeGrowsWithTheText() {
        XCTAssertEqual(ExplanationLayout.readingTime("Open it"), 2.2)
        XCTAssertGreaterThan(ExplanationLayout.readingTime("This is where every sound that the Mac makes can be changed"), 4)
    }
}

final class ExplainCommandTests: XCTestCase {
    private func parse(_ line: String) -> Annotation? {
        if case let .action(.annotate(annotation))? = ActionParser.parse(line: line) { return annotation }
        return nil
    }

    func testTargetTitleAndText() {
        XCTAssertEqual(parse(#"explain #18 "Open Appearance" "How your Mac looks.""#),
                       Annotation(kind: .explain, target: .element(18), label: "Open Appearance", detail: "How your Mac looks."))
        XCTAssertEqual(parse(#"explain 40,90,260,700 "გვერდითი ზოლი" "აქ არის ყველა განყოფილება.""#),
                       Annotation(kind: .explain, rect: CGRect(x: 40, y: 90, width: 260, height: 700), label: "გვერდითი ზოლი", detail: "აქ არის ყველა განყოფილება."))
        XCTAssertEqual(parse(#"explain 640,400 "Here""#)?.target, .point(CGPoint(x: 640, y: 400)))
        XCTAssertEqual(parse(#"explain #3 "Click here" blue"#)?.color, "blue")
    }

    func testOneLongSentenceIsTheTextAndWordsCanStandAlone() {
        let only = parse(#"explain #3 "This button sends the message to everyone who is in the conversation.""#)
        XCTAssertNil(only?.label)
        XCTAssertNotNil(only?.detail)
        XCTAssertEqual(parse(#"explain "Not here" "It is in System Settings.""#)?.target, nil)
        XCTAssertNil(parse("Explain how this works"))
        XCTAssertNil(parse("explain #3"))
    }

    func testNarrationReadsLikeSentences() {
        XCTAssertEqual(Annotation(kind: .explain, label: "Open Sound", detail: "It is all here.").narration, "Open Sound. It is all here.")
        XCTAssertEqual(Annotation(kind: .explain, label: "Ready?", detail: "Click it.").narration, "Ready? Click it.")
        XCTAssertEqual(Annotation(kind: .explain, label: "Open Sound").narration, "Open Sound")
    }

    func testExplainingIsNotWorkingOnTheScreen() {
        XCTAssertFalse(Action.annotate(Annotation(kind: .explain, label: "x")).touchesUI)
    }
}
