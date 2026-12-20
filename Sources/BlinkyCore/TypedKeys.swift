import Foundation

/// What Return and Escape do while the user types to Blinky in the island.
public enum TypedKeys {
    public enum Return: Equatable, Sendable {
        case nothing
        /// Only spaces: take them away.
        case clear
        /// `declines`: a question was waiting, and these words are no answer to it.
        case send(String, declines: Bool)
        case approve
        case decline
    }

    public enum Escape: Equatable, Sendable {
        case decline
        case clear
        /// Put the field away; he carries on with his work.
        case closeField
        case leave
    }

    /// A Return this soon after a question appeared was already on its way: it approves nothing.
    public static let approvalDelay: TimeInterval = 0.4

    /// `askedFor`: how long `question` has been waiting, nil without one.
    public static func onReturn(draft: String, askedFor: TimeInterval?, question: String = "") -> Return {
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.isEmpty else {
            guard let askedFor else { return .send(words, declines: false) }
            switch SpokenAnswer.of(words, to: question) {
            case .yes: return askedFor >= approvalDelay ? .approve : .nothing
            case .no: return .decline
            case .nothing: return .clear
            case nil: return .send(words, declines: true)
            }
        }
        guard draft.isEmpty else { return .clear }
        return askedFor.map { $0 >= approvalDelay } == true ? .approve : .nothing
    }

    /// Two presses within a second stop the task wherever the keyboard is (`UserActivityMonitor`), so one press never does.
    public static func onEscape(draft: String, isAsking: Bool, isBusy: Bool) -> Escape {
        if isAsking { return .decline }
        if !draft.isEmpty { return .clear }
        return isBusy ? .closeField : .leave
    }
}
