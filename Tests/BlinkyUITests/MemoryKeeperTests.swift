import BlinkyCore
import XCTest
@testable import Blinky

@MainActor
final class MemoryKeeperTests: XCTestCase {
    private let suite = "app.blinky.tests.memory"
    private var settings: AppSettings!
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("AboutYou.json") }
    private var asked: [String] = []
    private var answer: String? = "add people sure \"Brother is Luka\""

    override func setUp() async throws {
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        settings = AppSettings(defaults: defaults)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        try FileManager.default.removeItem(at: folder)
    }

    private func keeper() -> MemoryKeeper {
        let keeper = MemoryKeeper(settings: settings, file: file) { [unowned self] _, text in asked.append(text); return answer }
        keeper.quiet = .milliseconds(10)
        keeper.pause = 0
        return keeper
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    func testLearnsAfterwardsAndKeepsItInAPrivateFile() async throws {
        let first = keeper()
        first.taskEnded(["text my brother Luka that I'm late"])
        await wait { first.memory.facts.count == 1 }
        XCTAssertTrue(asked[0].contains("my brother Luka"))
        XCTAssertEqual(keeper().memory, first.memory)
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        XCTAssertEqual(permissions, 0o600)
    }

    func testNotWhenTurnedOffOrAskedToForget() async {
        let keeper = keeper()
        keeper.forget(UUID(), inTask: true)
        keeper.taskEnded(["forget that my brother is Luka please"])
        settings.learnsAboutUser = false
        keeper.taskEnded(["my brother is Luka you know"])
        keeper.cameToFront("Figma", now: Date() - 600)
        keeper.cameToFront("Safari")
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(asked, [])
        XCTAssertTrue(keeper.memory.isEmpty)
    }

    func testStopAndYesAreNotWorthAQuestion() async {
        let keeper = keeper()
        keeper.taskEnded(["yes"])
        keeper.taskEnded(["stop"])
        try? await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(asked, [])
    }

    func testNothingIsLostWhenTheNextRequestComesOrTheModelFails() async {
        var calls: [String] = []
        let keeper = MemoryKeeper(settings: settings, file: nil) { _, text in
            calls.append(text)
            let call = calls.count
            if call == 1 { try? await Task.sleep(for: .milliseconds(60)) }
            return call == 2 ? nil : "add people sure \"Person \(call)\""
        }
        keeper.quiet = .milliseconds(10)
        keeper.pause = 0
        keeper.taskEnded(["my brother is called Luka"])
        await wait { calls.count == 1 }
        keeper.taskEnded(["my sister is called Elene"])
        await wait { calls.count == 2 && keeper.memory.facts.count == 1 }
        try? await Task.sleep(for: .milliseconds(30))
        keeper.taskEnded(["thanks"])
        await wait { calls.count == 3 }
        XCTAssertTrue(calls[2].contains("Elene"))
    }

    func testAnUnreadableFileIsSetAside() throws {
        try Data("not json".utf8).write(to: file)
        let keeper = keeper()
        _ = keeper.add("Brother is Luka", kind: .people)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.contains("unreadable") })
    }

    func testAppsAndName() {
        let keeper = keeper()
        keeper.learnName("Ana Example")
        XCTAssertEqual(keeper.memory.facts.map(\.text), ["Name: Ana Example"])
        let start = Date()
        keeper.cameToFront("Figma", now: start)
        keeper.cameToFront("Safari", now: start + 25 * 60)
        keeper.cameToFront(nil, now: start + 25 * 60 + 10)
        XCTAssertEqual(keeper.memory.topApps, ["Figma"])
    }
}
