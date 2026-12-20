import XCTest
@testable import BlinkyCore

final class PetTests: XCTestCase {
    // MARK: Character

    func testEveryEmotionHasAFullOutlineInsideItsSpace() {
        for emotion in BlinkyEmotion.allCases {
            let look = BlinkyLook.of(emotion)
            XCTAssertEqual(look.points.count, BlinkyShape.pointCount, emotion.rawValue)
            for point in look.points {
                XCTAssertTrue((0...512).contains(point.x) && (0...512).contains(point.y), "\(emotion): \(point)")
                let offset = point - look.centre
                XCTAssertGreaterThan((offset * offset).sum().squareRoot(), 40, emotion.rawValue) // The notch of the heart comes closest.
            }
        }
    }

    func testOutlinesStartAtTheTopSoShapesMorphWithoutTwisting() {
        for emotion in BlinkyEmotion.allCases {
            let look = BlinkyLook.of(emotion)
            XCTAssertEqual(look.points[0].x, look.centre.x, accuracy: 0.001, emotion.rawValue)
            XCTAssertLessThan(look.points[0].y, look.centre.y, emotion.rawValue)
        }
    }

    func testAnInterruptedMorphContinuesFromWhereItWas() {
        var blinky = BlinkyAnimator()
        blinky.change(to: .thoughtful, at: 10)
        let before = blinky.look(at: 10.12, lively: false)
        blinky.change(to: .skeptical, at: 10.12)
        let after = blinky.look(at: 10.12, lively: false)
        XCTAssertEqual(before.points[40].x, after.points[40].x, accuracy: 1e-9)
        XCTAssertEqual(before.top.x, after.top.x, accuracy: 1e-9)
        XCTAssertEqual(before.yaw, after.yaw, accuracy: 1e-9)

        let settled = blinky.look(at: 12, lively: false)
        XCTAssertEqual(settled.points[40].x, BlinkyLook.of(.skeptical).points[40].x, accuracy: 1e-9)
        XCTAssertNil(settled.extras[.thought])
    }

    func testHisEyesFollowThePointer() {
        var blinky = BlinkyAnimator()
        func settle(_ offset: SIMD2<Double>?) -> BlinkyLook {
            for _ in 0..<60 { blinky.follow(offset.map(BlinkyAnimator.direction(toward:)), elapsed: 1.0 / 60) }
            return blinky.look(at: 1, lively: false)
        }
        let farRight = settle(SIMD2(3000, 0))
        XCTAssertEqual(farRight.yaw, 0.42, accuracy: 0.01)
        XCTAssertEqual(farRight.pitch, 0, accuracy: 0.001)
        let upLeft = settle(SIMD2(-900, -900))
        XCTAssertLessThan(upLeft.yaw, -0.25)
        XCTAssertLessThan(upLeft.pitch, -0.2)
        // On top of him they come to rest in the middle, without a jump on the way.
        XCTAssertEqual(settle(SIMD2(0, 0)).yaw, 0, accuracy: 0.001)
        XCTAssertLessThan(abs(BlinkyAnimator.direction(toward: SIMD2(4, 0)).x), 0.03)
    }

    func testHisEyesGlideToThePointer() {
        var blinky = BlinkyAnimator()
        blinky.follow(SIMD2(1, 0), elapsed: 1.0 / 60)
        let first = blinky.look(at: 1, lively: false).yaw
        XCTAssertGreaterThan(first, 0.03)
        XCTAssertLessThan(first, 0.15)
    }

    func testAtWorkHeKeepsHisEyesOnTheScreen() {
        var blinky = BlinkyAnimator(.working)
        for _ in 0..<60 { blinky.follow(SIMD2(-1, -1), elapsed: 1.0 / 60) }
        XCTAssertGreaterThan(blinky.look(at: 1, lively: false).yaw, 0.4)
        for emotion in BlinkyEmotion.allCases {
            XCTAssertEqual(BlinkyLook.of(emotion).gear, emotion == .working ? 1 : 0, emotion.rawValue)
        }
    }

    func testHisHeadphonesAndLaptopFitInHisSpace() {
        let all = [BlinkyGear.nearBand, BlinkyGear.farBand, BlinkyGear.nearCushion, BlinkyGear.nearShell, BlinkyGear.nearFace, BlinkyGear.farCushion,
                   BlinkyGear.farShell, BlinkyGear.deckEdge, BlinkyGear.deckTop, BlinkyGear.keyboard, BlinkyGear.lidEdge, BlinkyGear.lidBack, BlinkyGear.logo]
        for (i, outline) in all.enumerated() {
            XCTAssertGreaterThan(outline.count, 8, "\(i)")
            for point in outline {
                XCTAssertTrue((20...492).contains(point.x) && (20...492).contains(point.y), "\(i): \(point)")
            }
        }
    }

    func testBlinksAreShortAndRegular() {
        let closed = stride(from: 0.0, to: 62, by: 0.01).filter { BlinkyAnimator.blink(at: $0) > 0 }
        XCTAssertEqual(Double(closed.count) * 0.01, 20 * 0.17, accuracy: 0.3)
    }

    // MARK: Mood

    private func emotion(_ change: (inout PetMood) -> Void) -> BlinkyEmotion {
        var mood = PetMood()
        change(&mood)
        return mood.emotion
    }

    func testEachMomentHasItsExpression() {
        XCTAssertEqual(emotion { _ in }, .idle)
        XCTAssertEqual(emotion { $0.isHearing = true }, .attentive)
        XCTAssertEqual(emotion { $0.isSettling = true }, .thoughtful)
        XCTAssertEqual(emotion { $0.phase = .thinking }, .thoughtful)
        XCTAssertEqual(emotion { $0.phase = .acting }, .working)
        XCTAssertEqual(emotion { $0.phase = .confirming }, .curious)
        XCTAssertEqual(emotion { $0.phase = .paused }, .surprised)
        XCTAssertEqual(emotion { $0.beat = .done }, .delighted)
        XCTAssertEqual(emotion { $0.beat = .doneAfterLongTask }, .excited)
        XCTAssertEqual(emotion { $0.problem = .task }, .sad)
        XCTAssertEqual(emotion { $0.problem = .voice }, .confused)
        XCTAssertEqual(emotion { $0.isReplying = true }, .talking)
        XCTAssertEqual(emotion { $0.isDrowsy = true }, .sleepy)
    }

    func testAQuestionWinsOverEverythingAndHearingWinsOverWork() {
        XCTAssertEqual(emotion { $0.phase = .confirming; $0.isHearing = true; $0.beat = .done; $0.isReplying = true }, .curious)
        XCTAssertEqual(emotion { $0.phase = .acting; $0.isHearing = true }, .attentive)
        XCTAssertEqual(emotion { $0.phase = .acting; $0.isReplying = true }, .talking)
    }

    func testHeStaysAtHisLaptopUntilTheTaskIsOver() {
        var mood = PetMood()
        mood.phase = .starting
        XCTAssertEqual(mood.emotion, .thoughtful)
        mood.phase = .thinking
        XCTAssertEqual(mood.emotion, .thoughtful)
        mood.phase = .acting
        mood.phase = .thinking
        XCTAssertEqual(mood.emotion, .working)
        XCTAssertEqual(mood.spokenState(isListening: true), "Blinky is working")
        // A question or the user's hands on the Mac interrupt him, and then he sits down again.
        mood.phase = .confirming
        XCTAssertEqual(mood.emotion, .curious)
        mood.phase = .paused
        XCTAssertEqual(mood.emotion, .surprised)
        mood.phase = .thinking
        XCTAssertEqual(mood.emotion, .working)
        mood.phase = .idle
        XCTAssertEqual(mood.emotion, .idle)
        mood.phase = .thinking
        XCTAssertEqual(mood.emotion, .thoughtful)
        mood.phase = .acting
        mood.phase = .error("")
        mood.phase = .thinking
        XCTAssertEqual(mood.emotion, .thoughtful)
    }

    func testThinkingDoesntFlashByButOtherChangesAreImmediate() {
        XCTAssertGreaterThan(PetMood.minimumHold(from: .thoughtful, to: .working), 0.5)
        XCTAssertGreaterThan(PetMood.minimumHold(from: .working, to: .thoughtful), 0.5)
        XCTAssertEqual(PetMood.minimumHold(from: .working, to: .curious), 0)
        XCTAssertEqual(PetMood.minimumHold(from: .thoughtful, to: .attentive), 0)
    }

    func testHeGetsSleepyBeforeHeLeaves() {
        XCTAssertLessThan(PetTiming.drowsyAfter, PetTiming.leaveAfterSilence)
        XCTAssertEqual(PetTiming.talking(words: 1), 1.4)
        XCTAssertEqual(PetTiming.talking(words: 500), 6)
    }

    // MARK: Shortcut

    func testTheShortcutStartsAndStopsVoiceMode() {
        XCTAssertEqual(PetShortcut.action(isListening: false, petIsVisible: false), .listen)
        XCTAssertEqual(PetShortcut.action(isListening: false, petIsVisible: true), .listen)
        XCTAssertEqual(PetShortcut.action(isListening: true, petIsVisible: true), .stopListening)
    }

    func testWordsStayForAsLongAsReadingThemTakes() {
        XCTAssertEqual(PetTiming.reading(words: 0), 8)
        XCTAssertEqual(PetTiming.reading(words: 70), 20, accuracy: 0.001)
        XCTAssertEqual(PetTiming.reading(words: 500), 30)
        XCTAssertEqual(PetTiming.wordCount("Sunny on  Saturday,\naround 24°C."), 5)
    }

    // MARK: Typing

    func testReturnSendsWhatWasTyped() {
        XCTAssertEqual(TypedKeys.onReturn(draft: " open Safari\n", askedFor: nil), .send("open Safari", declines: false))
        XCTAssertEqual(TypedKeys.onReturn(draft: "", askedFor: nil), .nothing)
        XCTAssertEqual(TypedKeys.onReturn(draft: "  ", askedFor: nil), .clear)
    }

    func testReturnApprovesOnlyWithAnEmptyFieldAndNotByAccident() {
        XCTAssertEqual(TypedKeys.onReturn(draft: "", askedFor: 1), .approve)
        XCTAssertEqual(TypedKeys.onReturn(draft: "", askedFor: 0.2), .nothing, "that press was on its way already")
        XCTAssertEqual(TypedKeys.onReturn(draft: " ", askedFor: 1), .clear)
        XCTAssertEqual(TypedKeys.onReturn(draft: "yes", askedFor: 1, question: "Send it?"), .approve)
        XCTAssertEqual(TypedKeys.onReturn(draft: "yes", askedFor: 0.2, question: "Send it?"), .nothing)
        XCTAssertEqual(TypedKeys.onReturn(draft: "არა", askedFor: 1, question: "Send it?"), .decline)
        XCTAssertEqual(TypedKeys.onReturn(draft: "yes, but shorter", askedFor: 1, question: "Send it?"), .send("yes, but shorter", declines: true))
    }

    func testEscapeTakesOneStepAtATime() {
        XCTAssertEqual(TypedKeys.onEscape(draft: "x", isAsking: true, isBusy: true), .decline)
        XCTAssertEqual(TypedKeys.onEscape(draft: "x", isAsking: false, isBusy: true), .clear)
        XCTAssertEqual(TypedKeys.onEscape(draft: "", isAsking: false, isBusy: true), .closeField)
        XCTAssertEqual(TypedKeys.onEscape(draft: "", isAsking: false, isBusy: false), .leave)
    }
}
