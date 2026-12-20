import BlinkyCore
import XCTest
@testable import Blinky

final class OnboardingFlowTests: XCTestCase {
    private typealias Facts = OnboardingFlow.Facts
    private let hearing: Set<PermissionKind> = [.microphone, .speechRecognition]
    private let needed: Set<PermissionKind> = [.screenRecording, .accessibility]

    private func steps(_ facts: Facts, from saved: String = "", hasCompleted: Bool = false) -> [OnboardingFlow.Step] {
        var flow = OnboardingFlow(saved: saved, hasCompleted: hasCompleted, facts: facts), steps = [flow.step]
        while flow.step != .request {
            flow.next(facts)
            steps.append(flow.step)
        }
        return steps
    }

    func testGoesThroughAllSixStepsTheFirstTime() {
        XCTAssertEqual(steps(Facts()), OnboardingFlow.Step.allCases)
        XCTAssertEqual(OnboardingFlow.Step.allCases.map(\.number), [1, 2, 3, 4, 5, 6])
    }

    func testDoesNotAskForWhatIsAllowedAlready() {
        XCTAssertEqual(steps(Facts(granted: [.screenRecording])), [.hello, .brain, .hands, .ears, .request])
        XCTAssertEqual(steps(Facts(granted: needed.union(hearing))), [.hello, .brain, .request])
        // Half of hearing is not enough, unless ElevenLabs does the other half.
        XCTAssertTrue(steps(Facts(granted: [.microphone])).contains(.ears))
        XCTAssertFalse(steps(Facts(granted: [.microphone], hearing: [.microphone])).contains(.ears))
    }

    func testOpenedAgainForOneMissingPermission() {
        XCTAssertEqual(steps(Facts(granted: [.screenRecording]), hasCompleted: true), [.hands, .request])
        XCTAssertEqual(steps(Facts(), hasCompleted: true), [.eyes, .hands, .request])
        // From the menu, with everything in place: from the beginning.
        XCTAssertEqual(OnboardingFlow(hasCompleted: true, facts: Facts(granted: needed)).step, .hello)
    }

    func testOpensByItselfOnlyWhenNeeded() {
        let all = Facts(granted: needed)
        XCTAssertFalse(OnboardingFlow.isNeeded(saved: "", hasCompleted: true, facts: all))
        XCTAssertTrue(OnboardingFlow.isNeeded(saved: "", hasCompleted: false, facts: all))
        XCTAssertTrue(OnboardingFlow.isNeeded(saved: "", hasCompleted: true, facts: Facts(granted: [.accessibility])))
        XCTAssertTrue(OnboardingFlow.isNeeded(saved: "eyes waiting", hasCompleted: true, facts: all))
    }

    func testCarriesOnAfterMacOSRestartsTheApp() {
        for hasCompleted in [false, true] {
            var flow = OnboardingFlow(saved: "eyes", hasCompleted: hasCompleted, facts: Facts())
            flow.wait()
            let saved = flow.saved(hasCompleted: hasCompleted)
            let after = OnboardingFlow(saved: saved, hasCompleted: hasCompleted, facts: Facts(granted: [.screenRecording]))
            XCTAssertEqual(after.step, .eyes)
            XCTAssertEqual(after.moment, .awake)
            // Restarted without having been turned on: he asks again.
            let without = OnboardingFlow(saved: saved, hasCompleted: hasCompleted, facts: Facts())
            XCTAssertEqual(without.step, .eyes)
            XCTAssertEqual(without.moment, .asking)
        }
    }

    func testCarriesOnWhereItWasClosed() {
        XCTAssertEqual(OnboardingFlow(saved: "ears", facts: Facts(granted: needed)).step, .ears)
        // Allowed in System Settings meanwhile.
        XCTAssertEqual(OnboardingFlow(saved: "eyes", facts: Facts(granted: [.screenRecording])).step, .hands)
        XCTAssertEqual(OnboardingFlow(saved: "nonsense", facts: Facts()).step, .hello)
        // Once everything was set up, an old place means nothing.
        XCTAssertEqual(OnboardingFlow(saved: "ears", hasCompleted: true, facts: Facts(granted: needed)).step, .hello)
    }

    func testMovesOnWhenThePermissionArrives() {
        var flow = OnboardingFlow(saved: "eyes", facts: Facts())
        flow.wait()
        XCTAssertFalse(flow.update(Facts(granted: [.accessibility])))
        XCTAssertEqual(flow.moment, .waiting)
        XCTAssertTrue(flow.update(Facts(granted: [.screenRecording])))
        XCTAssertEqual(flow.moment, .awake)
        XCTAssertFalse(flow.update(Facts(granted: [.screenRecording])))
        flow.next(Facts(granted: [.screenRecording]))
        XCTAssertEqual(flow.step, .hands)
        XCTAssertEqual(flow.moment, .asking)
    }

    func testEarsNeedBothPermissionsBeforeTheMicrophoneGoesOn() {
        var flow = OnboardingFlow(saved: "ears", facts: Facts(granted: needed))
        // Granted behind his back: the microphone doesn't go on by itself.
        XCTAssertFalse(flow.update(Facts(granted: needed.union(hearing))))
        flow.wait()
        XCTAssertFalse(flow.update(Facts(granted: needed.union([.microphone]))))
        XCTAssertTrue(flow.update(Facts(granted: needed.union(hearing))))
        XCTAssertEqual(flow.moment, .listening)
    }

    func testTypingChangesTheLastWords() {
        let facts = Facts(granted: needed.union(hearing))
        var flow = OnboardingFlow(saved: "ears", facts: facts)
        flow.preferTyping(facts)
        XCTAssertEqual(flow.step, .request)
        XCTAssertTrue(OnboardingPage(flow, facts).text.contains("and type one of these"))
        let talking = OnboardingFlow(saved: "request", facts: facts)
        XCTAssertTrue(OnboardingPage(talking, facts).text.contains("I come out"))
        // He can't hear, so there is no point in telling the user to talk.
        XCTAssertTrue(talking.isAboutTyping(Facts(granted: needed)))
    }

    func testBrainFollowsClaude() {
        let flow = OnboardingFlow(saved: "brain", facts: Facts())
        func below(_ claude: OnboardingFlow.Claude) -> OnboardingPage.Below { OnboardingPage(flow, Facts(claude: claude)).below }
        XCTAssertEqual(below(.missing), .commands([OnboardingPage.install, OnboardingPage.signIn]))
        XCTAssertEqual(below(.signedOut), .commands([OnboardingPage.signIn]))
        XCTAssertEqual(below(.ready), .choices(isReady: true))
        XCTAssertEqual(OnboardingPage(flow, Facts()).answers.map(\.isEnabled), [false])
        XCTAssertEqual(OnboardingFlow(saved: "brain", facts: Facts(usesOtherAI: true)).moment, .otherAI)
    }

    func testEveryPageHasOneMainAnswerAtMost() {
        for step in OnboardingFlow.Step.allCases {
            let page = OnboardingPage(OnboardingFlow(saved: step.rawValue, facts: Facts()), Facts())
            XCTAssertLessThanOrEqual(page.answers.filter(\.isMain).count, 1, step.rawValue)
            XCTAssertFalse(page.answers.isEmpty, step.rawValue)
        }
    }

    func testKeysComeFromTheUsersShortcut() {
        XCTAssertEqual(HotKeyPreset.controlOptionSpace.keyCaps.map(\.name), ["control", "option", ""])
        XCTAssertEqual(HotKeyPreset.commandShiftSpace.keyCaps.map(\.sign), ["⇧", "⌘", "Space"])
        for preset in HotKeyPreset.allCases {
            XCTAssertEqual(preset.keyCaps.map(\.sign).joined(), preset.displayName)
        }
    }
}

/// The model around the flow, with made-up permissions and no keys.
@MainActor
final class OnboardingModelTests: XCTestCase {
    private final class Permissions: PermissionsProviding {
        var granted: Set<PermissionKind> = [], opened: [PermissionKind] = []
        func state(_ kind: PermissionKind) -> PermissionState { granted.contains(kind) ? .granted : .denied }
        func request(_ kind: PermissionKind) async -> PermissionState { state(kind) }
        func openSystemSettings(_ kind: PermissionKind) { opened.append(kind) }
    }

    private final class Listener: SpeechListening {
        var isListening = false
        var onPartial: ((String) -> Void)?, onUtterance: ((String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
        func start() async throws { isListening = true }
        func stop() { isListening = false }
    }

    private let suite = "app.blinky.tests.onboarding"
    private let permissions = Permissions()
    private let listener = Listener()
    private var settings: AppSettings!

    override func setUp() async throws {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: defaults)
    }

    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    private func model(at place: String) -> OnboardingModel {
        settings.onboardingPlace = place
        var links = OnboardingLinks()
        links.makeListener = { [listener] in listener }
        links.openTerminal = {}
        let model = OnboardingModel(settings: settings, keys: .shared, claudeStatus: { ClaudeStatus(cliPath: "/claude", loggedIn: true) },
                                    permissions: permissions, links: links)
        model.isFrozen = true
        model.windowOpened()
        return model
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(80)) }

    func testRemembersWaitingBeforeMacOSIsAsked() {
        let model = model(at: "eyes")
        model.press(.allow)
        XCTAssertEqual(settings.onboardingPlace, "eyes waiting")
        model.windowClosed()
    }

    func testWakesUpWhenThePermissionArrives() async {
        let model = model(at: "hands")
        var attention = 0
        model.onNeedsAttention = { _ in attention += 1 }
        model.press(.allow)
        await settle()
        XCTAssertEqual(permissions.opened, [.accessibility])
        permissions.granted = [.accessibility]
        model.windowCameBack()
        XCTAssertEqual(model.flow.moment, .awake)
        XCTAssertEqual(attention, 1)
        model.windowClosed()
    }

    func testMicrophoneIsOffAfterTheTryOut() async {
        permissions.granted = [.microphone, .speechRecognition]
        for leaves in [{ (model: OnboardingModel) in model.press(.next) }, { $0.windowClosed() }, { $0.blinkyWasCalled() }] {
            let model = model(at: "ears")
            var isOn = false
            model.onListening = { isOn = $0 }
            model.press(.talk)
            await settle()
            XCTAssertTrue(listener.isListening)
            XCTAssertTrue(isOn)
            leaves(model)
            XCTAssertFalse(listener.isListening)
            XCTAssertFalse(isOn)
            XCTAssertFalse(model.isMicOn)
            model.windowClosed()
        }
    }

    func testAnotherAINeedsItsKey() {
        let model = model(at: "brain")
        model.chooseOtherAI()
        model.press(.useOtherAI)
        XCTAssertEqual(model.flow.step, .brain)
        XCTAssertEqual(model.page.answers.last?.label, "Think with Gemini")
        XCTAssertEqual(model.page.answers.last?.isEnabled, false)
        model.keyDraft = "made-up-key"
        XCTAssertEqual(model.page.answers.last?.isEnabled, true)
        // Nothing to paste for a model on this Mac.
        model.choose(.ollama)
        XCTAssertFalse(model.showsKey)
        XCTAssertEqual(model.page.answers.last?.isEnabled, true)
        model.press(.useOtherAI)
        XCTAssertEqual(settings.apiPreset, .ollama)
        XCTAssertTrue(model.page.text.contains("stays on this Mac"))
        model.windowClosed()
    }

    func testForgetsThePlaceOnceEverythingWasSetUp() {
        settings.hasCompletedOnboarding = true
        permissions.granted = [.screenRecording]
        let model = model(at: "eyes waiting")
        XCTAssertEqual(model.flow.moment, .awake)
        model.windowClosed()
        XCTAssertEqual(settings.onboardingPlace, "")
    }
}
