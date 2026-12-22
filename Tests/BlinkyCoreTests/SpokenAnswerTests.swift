@testable import BlinkyCore
import XCTest

final class SpokenAnswerTests: XCTestCase {
    private let send = "Send the email to Sam?", georgianSend = "გავუგზავნო ეს წერილი ნინოს?"
    private let delete = "Delete what's selected in Figma?", georgianDelete = "წავშალო მონიშნული? პროგრამა: Figma."

    private func check(_ words: [String], to question: String, _ expected: SpokenAnswer?, line: UInt = #line) {
        for text in words { XCTAssertEqual(SpokenAnswer.of(text, to: question), expected, "“\(text)” to “\(question)”", line: line) }
    }

    func testYes() {
        check(["Yes.", "yeah", "Yes, send it.", "Send it", "Okay", "Yes please, Blinky", "Go ahead.", "Yes, yes.", "Yes, send it to Sam", "Send the email to Sam.",
               "Yes, thank you!", "OK, send it now", "I'm sure", "კი"], to: send, .yes)
        check(["კი", "კი, გაუგზავნე", "კარგი, გაუგზავნე", "გააგზავნე.", "დიახ", "ხო, გაუგზავნე ნინოს", "კი ბატონო", "კარგი", "მიდი", "რა თქმა უნდა", "Yes"], to: georgianSend, .yes)
        check(["Delete it", "Yes, remove it", "Sure"], to: delete, .yes)
        check(["წაშალე", "კი, წაშალე"], to: georgianDelete, .yes)
    }

    func testNo() {
        check(["No.", "Nope", "No, don't send it", "Don't send it.", "No thanks", "Not now", "Never mind", "Cancel", "Okay, no"], to: send, .no)
        check(["არა", "არა, არ გაუგზავნო", "არ გინდა", "ნუ გაუგზავნი", "არა მადლობა", "კარგი, არ გინდა", "ჯერ არა"], to: georgianSend, .no)
        check(["არ წაშალო", "არა"], to: georgianDelete, .no)
    }

    func testAnythingElseIsNoApproval() {
        check(["Yes, but make it shorter", "Send it to Nino", "Delete it", "No, the other one", "Yes no", "Yes, don't", "Open Safari", "Why not", "Not sure",
               "I'm not sure", "Send it?", "Okay, send it?", "Sam", "Yes, and delete the draft", "yesterday", "No problem"], to: send, nil)
        check(["კი, ოღონდ შეამოკლე", "წაშალე", "ნინოს", "გავუგზავნო?", "არა, გიორგის გაუგზავნე"], to: georgianSend, nil)
        check(["Send it", "Yes, send it"], to: delete, nil)
        check(["Don't save"], to: "Click “Don't Save” in Pages?", nil)
        check([""], to: send, nil)
    }

    func testTheQuestionStaysForWordsThatSayNothing() {
        check(["Hmm", "Thank you", "um"], to: send, .nothing)
        check(["მადლობა", "აუ"], to: georgianSend, .nothing)
    }

    func testAnswersWhileHeStillReadsTheQuestion() {
        func check(_ words: [String], over question: String, _ expected: SpokenAnswer?, line: UInt = #line) {
            for text in words { XCTAssertEqual(SpokenAnswer.over(text, question: question), expected, "“\(text)” over “\(question)”", line: line) }
        }
        let quit = "Quit TextEdit (⌘Q)?", notes = "Press Return in Notes? It sends the message."
        check(["Yes.", "Send the yes", "Send the email yes to Sam", "Send the email to Sam? Yes, send it", "yes please"], over: send, .yes)
        check(["Quit text edit command Q yes", "Quit TextEdit, go ahead"], over: quit, .yes)
        check(["No", "Send the email no", "Send the email to, no, don't"], over: send, .no)
        check(["Press return in notes. No", "Press return, nope"], over: notes, .no)
        check(["Yes, do it", "Press return yes do it sends the message"], over: notes, .yes)
        check(["კი", "გავუგზავნო ეს კი", "გავუგზავნო ეს წერილი ნინოს დიახ"], over: georgianSend, .yes)
        check(["არა", "გავუგზავნო ეს არა"], over: georgianSend, .no)
        // Nobody but Blinky, also misheard.
        check(["Send the email to Sam?", "Send it", "Send the mail to some", ""], over: send, nil)
        check(["Press return in no", "Press"], over: notes, nil)
        check(["Click yes in pages"], over: "Click “Yes” in Pages?", nil)
        check(["Click don't save"], over: "Click “Don't Save” in Pages?", nil)
        check(["Sure", "Click sure", "okay"], over: "Click “Share” in Photos?", nil)
        // More than an answer.
        check(["Send the email yes but make it shorter", "Send the no yes", "Send the not sure yes", "I think we should, yes"], over: send, nil)
    }

    func testTheDeleteKeyAsksUnlessItOnlyEditsText() {
        for combo in [KeyCombo(key: "delete"), KeyCombo(modifiers: [.command], key: "delete"), KeyCombo(key: "forwarddelete")] {
            XCTAssertTrue(LiveKeyCheck.deletes(combo))
        }
        XCTAssertFalse(LiveKeyCheck.deletes(KeyCombo(key: "return")))
        XCTAssertTrue(LiveKeyCheck.editsText(role: "AXTextArea", length: 12))
        XCTAssertTrue(LiveKeyCheck.editsText(role: "AXTextField", length: nil))
        XCTAssertFalse(LiveKeyCheck.editsText(role: "AXTextArea", length: 0), "the hidden field of a canvas")
        XCTAssertFalse(LiveKeyCheck.editsText(role: "AXWebArea", length: nil))
        XCTAssertFalse(LiveKeyCheck.editsText(role: nil, length: nil))

        let question = LiveKeyCheck.deletionQuestion(appName: "Figma")
        XCTAssertEqual(question.text, delete)
        XCTAssertEqual(GeorgianQuestion.text(for: question.text), georgianDelete)
        for confirm in ["Delete the frame “Card”?", "წავშალო ფრეიმი „Card“?", "წაიშალოს Card?", delete] { XCTAssertTrue(question.isCovered(byConfirm: confirm), confirm) }
        for confirm in ["Open settings?", "გავაგზავნო?"] { XCTAssertFalse(question.isCovered(byConfirm: confirm), confirm) }
    }
}
