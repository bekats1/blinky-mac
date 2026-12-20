import BlinkyCore
import SwiftUI

/// Everything Blinky knows about the user: to read, correct and delete.
struct MemoryPage: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var keeper: MemoryKeeper
    @State private var newText = ""
    @State private var newKind = UserMemory.Kind.people
    @State private var asksToForget = false

    var body: some View {
        SettingCard(note: "Kept on this Mac and sent to your AI model with requests. Never from your screen, and never passwords or codes.") {
            SettingToggle(title: "Learn about me", detail: "You, your people, your work and the apps you use.",
                          isOn: $settings.learnsAboutUser)
        }
        if keeper.memory.facts.isEmpty {
            SettingCard { SettingNote(settings.learnsAboutUser ? "Nothing yet. Try “Remember that I live in Tbilisi.”" : "Nothing saved.") }
        }
        ForEach(UserMemory.Kind.allCases, id: \.self) { kind in
            let facts = keeper.memory.facts.filter { $0.kind == kind && $0.isSure }
            if !facts.isEmpty { SettingCard(title: kind.title) { ForEach(facts) { FactRow(fact: $0, keeper: keeper) } } }
        }
        let guesses = keeper.memory.facts.filter { !$0.isSure }
        if !guesses.isEmpty {
            SettingCard(title: "Not sure yet", note: "Not used until you confirm them or they come up again.") {
                ForEach(guesses) { FactRow(fact: $0, keeper: keeper) }
            }
        }
        SettingCard(title: "Tell him something") {
            HStack(spacing: 8) {
                TextField("New fact", text: $newText, prompt: Text("")).labelsHidden().prompt(newKind.example, for: newText).onSubmit(add)
                SettingMenu(title: "What it is about", current: newKind.title) {
                    Picker("What it is about", selection: $newKind) { ForEach(UserMemory.Kind.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .pickerStyle(.inline).labelsHidden()
                }
                Button("Add", action: add).disabled(newText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        let apps = keeper.memory.topApps
        if !apps.isEmpty {
            SettingCard(title: "Apps you use most", note: "Only app names and minutes, counted on this Mac.") {
                ForEach(apps, id: \.self) { app in
                    HStack(spacing: 8) {
                        Text(app).font(.system(size: 13.5)).frame(maxWidth: .infinity, alignment: .leading)
                        RemoveButton(name: app) { keeper.removeApp(app) }
                    }
                }
            }
        }
        SettingCard(title: "In your own words", note: "Blinky always follows this, and never changes it.") {
            TextEditor(text: $settings.customInstructions)
                .font(.system(size: 13.5))
                .lineSpacing(2)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .padding(.horizontal, -5) // The editor's own margin, so that its text lines up with the rest.
                .frame(height: 96)
                .overlay(alignment: .topLeading) {
                    if settings.customInstructions.isEmpty {
                        Text("For example: keep emails short.")
                            .font(.system(size: 13.5)).foregroundStyle(BlinkyTheme.secondary).allowsHitTesting(false)
                    }
                }
                .accessibilityLabel("In your own words")
        }
        if !keeper.memory.isEmpty {
            HStack(spacing: 8) {
                if asksToForget {
                    Text("This can't be undone.").font(.system(size: 13)).foregroundStyle(BlinkyTheme.secondary).padding(.leading, SettingsStyle.inset)
                    Button("Forget everything") {
                        keeper.forgetEverything()
                        onForgetEverything()
                        asksToForget = false
                    }
                    Button("Keep") { asksToForget = false }
                } else {
                    Button("Forget everything…") { asksToForget = true }
                }
            }
        }
    }

    var onForgetEverything: () -> Void = {}

    private func add() {
        guard !newText.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        _ = keeper.add(newText, kind: newKind)
        newText = ""
    }
}

private struct FactRow: View {
    let fact: UserMemory.Fact
    let keeper: MemoryKeeper
    @State private var text = ""
    @FocusState private var isEditing: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Fact", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .lineLimit(1...4)
                .labelsHidden()
                .focused($isEditing)
                .onSubmit { isEditing = false }
                .onChange(of: isEditing) { _, isEditing in if !isEditing { save() } }
                .onChange(of: fact.text, initial: true) { _, new in text = new }
                .onDisappear(perform: save)
            if let until = fact.until {
                Text("until \(until.formatted(.dateTime.day().month()))").font(.system(size: 12)).foregroundStyle(BlinkyTheme.secondary).fixedSize()
            }
            if !fact.isSure { Button("That's right") { keeper.confirm(fact.id) }.buttonStyle(QuietLinkStyle()) }
            RemoveButton(name: fact.text) { keeper.forget(fact.id) }
        }
    }

    private func save() { if !text.isEmpty, text != fact.text { keeper.change(fact.id, to: text) } }
}

private struct RemoveButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { BlinkyIcon(.close, size: 9) }
            .buttonStyle(RoundIconStyle())
            .help("Forget this")
            .accessibilityLabel("Forget \(name)")
    }
}

private struct RoundIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.foregroundStyle(BlinkyTheme.secondary).frame(width: 24, height: 24).modifier(PillBackground(isPressed: configuration.isPressed))
    }
}

extension UserMemory.Kind {
    var title: String {
        switch self {
        case .you: return "You"
        case .people: return "Your people"
        case .work: return "Work"
        case .tools: return "What you use"
        case .likes: return "How you like things"
        case .style: return "How you write and talk"
        case .now: return "Going on now"
        }
    }

    var example: String {
        switch self {
        case .you: return "I live in Tbilisi"
        case .people: return "My brother is Luka"
        case .work: return "I'm a designer"
        case .tools: return "I draw in Figma"
        case .likes: return "Keep emails short"
        case .style: return "No emoji with clients"
        case .now: return "Moving house in May"
        }
    }
}
