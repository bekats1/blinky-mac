import Foundation
import BlinkyCore

/// Where the first-run window is, and where it goes next. Only decides: the model asks for permissions and keeps the facts.
struct OnboardingFlow: Equatable {
    enum Step: String, CaseIterable {
        case hello, brain, eyes, hands, ears, request

        /// Which of the six marks is the long one.
        var number: Int { Self.allCases.firstIndex(of: self)! + 1 }
        /// What he can't work without, for the steps that ask for it.
        var permission: PermissionKind? { self == .eyes ? .screenRecording : self == .hands ? .accessibility : nil }
    }

    enum Moment: Equatable {
        case asking
        /// The user is in System Settings, looking for the switch.
        case waiting
        /// The permission has just arrived.
        case awake
        /// Choosing something other than Claude to think with.
        case otherAI
        /// The microphone is on, to try it out.
        case listening
    }

    enum Claude: Equatable { case unknown, missing, signedOut, ready }

    /// How things are on this Mac right now.
    struct Facts: Equatable {
        var claude = Claude.unknown
        var usesOtherAI = false
        var granted: Set<PermissionKind> = []
        /// What hearing the user takes: ElevenLabs needs no speech recognition from Apple.
        var hearing: [PermissionKind] = [.microphone, .speechRecognition]

        var canHear: Bool { hearing.allSatisfy(granted.contains) }
        var missingStep: Step? { Step.allCases.first { $0.permission.map { !granted.contains($0) } ?? false } }
    }

    private(set) var step: Step
    private(set) var moment: Moment
    /// "I'd rather type".
    private(set) var prefersTyping = false
    /// Opened again because a permission is missing: only that is asked for.
    private(set) var isRepair: Bool

    /// `saved`: the place it was at when it closed, or when macOS restarted the app ("" when there is none).
    init(saved: String = "", hasCompleted: Bool = false, facts: Facts) {
        let place = Self.place(saved)
        let wasWaiting = place?.wasWaiting ?? false
        isRepair = hasCompleted && (wasWaiting || facts.missingStep != nil)
        (step, moment) = (.hello, .asking)
        if let place, !hasCompleted || wasWaiting {
            step = place.step
            if let permission = step.permission, facts.granted.contains(permission) {
                if wasWaiting { moment = .awake } else { next(facts) }
            }
        } else if hasCompleted, let missing = facts.missingStep {
            step = missing
        }
        if step == .brain, facts.usesOtherAI { moment = .otherAI }
    }

    /// Whether it has to open by itself when the app starts.
    static func isNeeded(saved: String, hasCompleted: Bool, facts: Facts) -> Bool {
        !hasCompleted || facts.missingStep != nil || place(saved)?.wasWaiting == true
    }

    /// The place to remember. When everything was set up before, only a restart in the middle is worth coming back for.
    func saved(hasCompleted: Bool) -> String {
        let isWaiting = moment == .waiting || moment == .awake
        if hasCompleted, !isWaiting { return "" }
        return step.rawValue + (isWaiting ? Self.waitingMark : "")
    }

    private static let waitingMark = " waiting"

    private static func place(_ saved: String) -> (step: Step, wasWaiting: Bool)? {
        let wasWaiting = saved.hasSuffix(waitingMark)
        return Step(rawValue: wasWaiting ? String(saved.dropLast(waitingMark.count)) : saved).map { ($0, wasWaiting) }
    }

    // MARK: - Moving on

    /// To the next step that has something to ask. What is allowed already isn't asked for again.
    mutating func next(_ facts: Facts) {
        let later = Step.allCases.drop { $0 != step }.dropFirst()
        step = later.first { step in
            if let permission = step.permission { return !facts.granted.contains(permission) }
            return step != .ears || !(isRepair || facts.canHear)
        } ?? .request
        moment = step == .brain && facts.usesOtherAI ? .otherAI : .asking
    }

    mutating func wait() { moment = .waiting }
    mutating func listen() { if step == .ears { moment = .listening } }
    mutating func chooseOtherAI() { if step == .brain { moment = .otherAI } }
    mutating func backToClaude() { if step == .brain { moment = .asking } }

    mutating func preferTyping(_ facts: Facts) {
        prefersTyping = true
        next(facts)
    }

    /// A permission may have arrived. True when he had been waiting for it, or it was the one he was asking for.
    mutating func update(_ facts: Facts) -> Bool {
        guard moment == .asking || moment == .waiting else { return false }
        if let permission = step.permission, facts.granted.contains(permission) {
            moment = .awake
            return true
        }
        if step == .ears, moment == .waiting, facts.canHear {
            moment = .listening
            return true
        }
        return false
    }

    /// The last step is about typing when he can't hear.
    func isAboutTyping(_ facts: Facts) -> Bool { prefersTyping || !facts.canHear }
}

/// What the window shows: Blinky's words, his face, and the answers to choose from.
struct OnboardingPage: Equatable {
    enum Action: Equatable {
        case next, skip, allow, openSettings, openTerminal, otherAI, backToClaude, useOtherAI, preferTyping, talk, finish
    }

    struct Answer: Equatable {
        let label: String
        let action: Action
        var isMain = true
        /// Takes the rest of the row.
        var grows = true
        var isEnabled = true
    }

    enum Below: Equatable {
        case nothing, choices(isReady: Bool), commands([String]), otherAI, hint, voice, phrases([String])
    }

    var title: String
    var text: String
    var emotion: BlinkyEmotion
    /// Where he looks when there is nothing to follow (each axis -1...1, y downward).
    var look = SIMD2(0.0, 0.0)
    var below = Below.nothing
    var answers: [Answer]
    /// The pointer he can't move yet.
    var hasPointer = false
}

extension OnboardingPage {
    /// What he needs to know beside the facts.
    struct Details: Equatable {
        /// The AI he thinks with, as in "Think with Gemini". nil: one that runs on this Mac.
        var thinker: String? = "Claude"
        /// The AI being chosen.
        var otherName = "Gemini"
        var otherIsLocal = false
        var otherNeedsKey = true
        var otherIsReady = false
        var keyCount = 3
        /// The user came back from System Settings without having turned him on.
        var cameBack = false
    }

    static let install = "curl -fsSL https://claude.ai/install.sh | bash"
    static let signIn = "claude"

    init(_ flow: OnboardingFlow, _ facts: OnboardingFlow.Facts, _ details: Details = Details()) {
        let notNow = Answer(label: "Not now", action: .skip, isMain: false, grows: false)
        if flow.moment == .waiting {
            let again = Answer(label: "Open System Settings again", action: .openSettings, isMain: false)
            self.init(title: "Turn me on in the list.", text: "System Settings is open. If macOS reopens me, I’ll carry on from here.",
                      emotion: Self.asking(flow.step), look: flow.step == .hands ? Self.towardPointer : [0, 0], below: .hint,
                      answers: details.cameBack ? [notNow, again] : [again], hasPointer: flow.step == .hands)
            return
        }
        switch flow.step {
        case .hello:
            self.init(title: "Hi, I’m Blinky.", text: "I live at the top of your screen and do things on your Mac while you watch.",
                      emotion: .idle, look: [0.3, 0], answers: [Answer(label: "Nice to meet you", action: .next)])
        case .brain where flow.moment == .otherAI:
            let goes = details.otherIsLocal ? "What I see on screen stays on this Mac." : "What I see on screen goes to the one you pick."
            let key = details.otherNeedsKey ? "Your key stays in your Keychain." : "This one needs no key."
            self.init(title: "Pick an AI.", text: "\(goes) \(key)", emotion: .thoughtful, look: [0.3, 0.3], below: .otherAI, answers: [
                Answer(label: "Back to Claude", action: .backToClaude, isMain: false, grows: false),
                Answer(label: "Think with \(details.otherName)", action: .useOtherAI, isEnabled: details.otherIsReady),
            ])
        case .brain where facts.claude == .missing || facts.claude == .signedOut:
            let isMissing = facts.claude == .missing
            self.init(title: "I need a brain.",
                      text: (isMissing ? "Paste these into Terminal, one after the other." : "Paste this into Terminal and sign in.")
                          + " I’ll notice when Claude is ready.",
                      emotion: .thoughtful, look: [0.3, 0.3], below: .commands(isMissing ? [Self.install, Self.signIn] : [Self.signIn]), answers: [
                          Answer(label: "Use another AI", action: .otherAI, isMain: false, grows: false),
                          Answer(label: "Open Terminal", action: .openTerminal),
                      ])
        case .brain:
            let isReady = facts.claude == .ready
            self.init(title: "What should I think with?",
                      text: isReady ? "I found Claude on this Mac. I can use the plan you already have." : "I’m looking for Claude on this Mac.",
                      emotion: .thoughtful, look: [0.3, 0.3], below: .choices(isReady: isReady),
                      answers: [Answer(label: "Think with Claude", action: .next, isEnabled: isReady)])
        case .eyes where flow.moment == .awake:
            self.init(title: "Oh, there you are!", text: "Now I can see what you see.", emotion: .surprised, look: [0.2, 0],
                      answers: [Answer(label: "Next", action: .next)])
        case .eyes:
            let goes = details.thinker.map { "goes to \($0)" } ?? "stays on this Mac"
            self.init(title: "I can’t see yet.", text: "Let me look at your screen while I help. What I see \(goes), and I keep no pictures.",
                      emotion: .sleepy, answers: [notNow, Answer(label: "Open your eyes", action: .allow)])
        case .hands where flow.moment == .awake:
            self.init(title: "Look, hands!", text: "Now I can click and type for you.", emotion: .delighted, look: [0.2, 0],
                      answers: [Answer(label: "Next", action: .next)])
        case .hands:
            self.init(title: "Can I lend a hand?", text: "I’ll click and type for you. Move the mouse, and I stop and wait.",
                      emotion: .skeptical, look: Self.towardPointer, answers: [notNow, Answer(label: "Yes, please", action: .allow)], hasPointer: true)
        case .ears where flow.moment == .listening:
            self.init(title: "Say hello.", text: "I’m all ears. The microphone turns off when you go on.", emotion: .attentive, look: [0.2, 0],
                      below: .voice, answers: [Answer(label: "Next", action: .next)])
        case .ears:
            self.init(title: "Want to talk to me?", text: "Say what you need, and I’ll answer. I listen only when you call me.",
                      emotion: .curious, answers: [
                          Answer(label: "I’d rather type", action: .preferTyping, isMain: false, grows: false),
                          Answer(label: "Let’s talk", action: .talk),
                      ])
        case .request:
            let types = flow.isAboutTyping(facts)
            let keys = "Press these \(details.keyCount == 2 ? "two" : "three") keys together, anywhere"
            let requests = ["What’s on my screen?", "Set a timer for five minutes", "Show me how to switch to dark mode"]
            self.init(title: "I’m up here now.",
                      text: keys + (types ? ", and type one of these." : ", and I come out. Then say one of these."),
                      emotion: .idle, below: .phrases(types ? requests : requests.map { "“\($0)\($0.hasSuffix("?") ? "" : ".")”" }),
                      answers: [Answer(label: "I’ll try later", action: .finish, isMain: false)])
        }
    }

    private static let towardPointer = SIMD2(0.91, 0.36)

    /// His face while something is still missing.
    private static func asking(_ step: OnboardingFlow.Step) -> BlinkyEmotion {
        step == .eyes ? .sleepy : step == .hands ? .skeptical : .curious
    }
}
