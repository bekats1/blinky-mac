import XCTest
@testable import BlinkyCore

/// What is typed while the user dictates.
final class LiveDictationTests: XCTestCase {
    private typealias Edit = LiveDictation.Edit

    /// Types the edits into a text, as the keyboard would.
    private func apply(_ edit: Edit, to text: inout String) {
        text.removeLast(edit.delete)
        text += edit.insert
    }

    func testTypesTheWordsThatComeAfterTheOnesTheModelSaw() {
        var dictation = LiveDictation(after: "open notes and write down milk", lead: "milk")
        var text = "milk"
        // The newest word may still change.
        apply(dictation.hear("open notes and write down milk paper", isSteady: false), to: &text)
        XCTAssertEqual(text, "milk")
        apply(dictation.hear("Open Notes and write down milk, paper, scissors", isSteady: false), to: &text)
        XCTAssertEqual(text, "milk, paper")
        apply(dictation.hear("Open Notes and write down milk, paper, scissors", isSteady: true), to: &text)
        XCTAssertEqual(text, "milk, paper, scissors")
        XCTAssertEqual(dictation.text, "milk, paper, scissors")
        XCTAssertTrue(dictation.finish("Open Notes and write down milk, paper, scissors.").isEmpty, "a list gets no full stop")
    }

    func testTakingBackReachesIntoWhatTheModelTyped() {
        var dictation = LiveDictation(after: "write eggs and cheese in", lead: "eggs and cheese in")
        XCTAssertEqual(dictation.finish("Write eggs and cheese in it."), LiveDictation.Edit(delete: 0, insert: " it"))
        XCTAssertEqual(dictation.takeBack(" in it"), LiveDictation.Edit(delete: 6, insert: ""))
        XCTAssertEqual(dictation.text, "eggs and cheese")
        XCTAssertNil(dictation.takeBack("milk"))
        XCTAssertEqual(dictation.takeBack("eggs and cheese"), LiveDictation.Edit(delete: 15, insert: ""))
        XCTAssertEqual(dictation.text, "")
    }

    func testWordsAfterAJointTheModelSawAreHeldToo() {
        var dictation = LiveDictation(after: "call it shopping and", lead: "shopping")
        XCTAssertTrue(dictation.hear("call it shopping and write eggs", isSteady: true).isEmpty)
        XCTAssertEqual(dictation.held, "write eggs")
        XCTAssertTrue(dictation.finish("Call it shopping and write eggs.").isEmpty)
        XCTAssertEqual(dictation.text, "shopping")
    }

    func testGeorgian() {
        var dictation = LiveDictation(after: "გახსენი ნოუთსი და ჩაწერე", lead: "")
        var text = ""
        apply(dictation.hear("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი", isSteady: false), to: &text)
        XCTAssertEqual(text, "რძე")
        apply(dictation.finish("გახსენი ნოუთსი და ჩაწერე რძე, ქაღალდი, მაკრატელი."), to: &text)
        XCTAssertEqual(text, "რძე, ქაღალდი, მაკრატელი")
    }

    func testStartsWithNoTextYet() {
        var dictation = LiveDictation(after: "search for", lead: "")
        XCTAssertEqual(dictation.hear("search for the weather in", isSteady: false), Edit(insert: "the weather"))
        XCTAssertEqual(dictation.hear("search for the weather in Tbilisi", isSteady: true), Edit(insert: " in Tbilisi"))
    }

    func testAWordThatWasCorrectedIsTypedAgainOnceItIsSteady() {
        var dictation = LiveDictation(after: "write", lead: "")
        var text = ""
        apply(dictation.hear("write I will be there at ten", isSteady: true), to: &text)
        XCTAssertEqual(text, "I will be there at ten")
        XCTAssertTrue(dictation.hear("write I will be there at tent today", isSteady: false).isEmpty, "may change again")
        XCTAssertEqual(text, "I will be there at ten")
        apply(dictation.hear("write I will be there at 10 today", isSteady: true), to: &text)
        XCTAssertEqual(text, "I will be there at 10 today")
    }

    func testPunctuationThatArrivesLaterIsPutIn() {
        var dictation = LiveDictation(after: "write down", lead: "")
        var text = ""
        apply(dictation.hear("write down milk paper scissors", isSteady: true), to: &text)
        XCTAssertEqual(text, "milk paper scissors")
        apply(dictation.finish("Write down milk, paper, scissors."), to: &text)
        XCTAssertEqual(text, "milk, paper, scissors")
    }

    func testWordsAfterAJointWaitForTheModel() {
        var dictation = LiveDictation(after: "write Nino that", lead: "")
        var text = ""
        apply(dictation.hear("write Nino that I will be late and send it", isSteady: true), to: &text)
        XCTAssertEqual(text, "I will be late")
        XCTAssertEqual(dictation.held, "and send it")
        apply(dictation.finish("Write Nino that I will be late and send it."), to: &text)
        XCTAssertEqual(text, "I will be late")
        XCTAssertEqual(dictation.held, "and send it")
        // Georgian.
        var georgian = LiveDictation(after: "მისწერე ნინოს რომ", lead: "")
        XCTAssertEqual(georgian.hear("მისწერე ნინოს რომ დავაგვიანებ და გაუგზავნე", isSteady: true), Edit(insert: "დავაგვიანებ"))
        XCTAssertEqual(georgian.held, "და გაუგზავნე")
    }

    func testTheWordsItBeganAfterMayBeCorrected() {
        var dictation = LiveDictation(after: "open notes and right down", lead: "")
        // The recognizer puts it right, and joins two words.
        XCTAssertEqual(dictation.hear("Open Notes and write down milk paper", isSteady: true), Edit(insert: "milk paper"))
        // They are gone for a moment: nothing is taken back.
        XCTAssertTrue(dictation.hear("Open Notes", isSteady: true).isEmpty)
        XCTAssertEqual(dictation.typed, "milk paper")
    }

    func testAFullStopStaysInSeveralSentences() {
        var dictation = LiveDictation(after: "write", lead: "")
        XCTAssertEqual(dictation.finish("Write I am late. Start without me.").insert, "I am late. Start without me.")
    }

    func testTakesBackWordsThatWereNotText() {
        var dictation = LiveDictation(after: "write down", lead: "")
        var text = ""
        apply(dictation.finish("Write down milk, paper, scissors. Save the note"), to: &text)
        XCTAssertEqual(text, "milk, paper, scissors. Save the note")
        guard let edit = dictation.takeBack("save the note") else { return XCTFail("should take it back") }
        apply(edit, to: &text)
        XCTAssertEqual(text, "milk, paper, scissors", "a list again: no full stop")
        XCTAssertNil(dictation.takeBack("something else"))
        var message = LiveDictation(after: "write", lead: "")
        _ = message.finish("Write I am late. Start without me. Send it")
        XCTAssertEqual(message.takeBack("Send it"), Edit(delete: 8))
        XCTAssertEqual(message.typed, "I am late. Start without me.")
    }

    func testTheModelsOwnTextComesFirst() {
        var dictation = LiveDictation(after: "new note called shopping write eggs", lead: "- eggs")
        XCTAssertEqual(dictation.hear("new note called shopping write eggs cheese butter", isSteady: true), Edit(insert: " cheese butter"))
        XCTAssertEqual(dictation.text, "- eggs cheese butter")
        var onNewLine = LiveDictation(after: "title shopping then write", lead: "Shopping\n")
        XCTAssertEqual(onNewLine.hear("title shopping then write, eggs", isSteady: true), Edit(insert: "eggs"))
    }
}
