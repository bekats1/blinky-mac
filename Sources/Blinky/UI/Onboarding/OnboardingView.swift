import BlinkyCore
import SwiftUI

/// Sizes of the first-run window, as drawn in Paper.
enum OnboardingStyle {
    static let padding: CGFloat = 8
    static let panel: CGFloat = 310
    static let corner: CGFloat = 28
    // Letter spacing: the system font has some built in for each size, which the drawing in Paper doesn't.
    static let titleTracking = -0.72, textTracking = 0.15, phraseTracking = 0.08
    /// Steps change calmly: the window stays, only words and his face change.
    static let change = Animation.easeInOut(duration: 0.28)
}

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var keys: APIKeyStore
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let page = model.page
        HStack(spacing: 0) {
            panel(page)
            VStack(alignment: .leading, spacing: 0) {
                OnboardingProgress(step: model.flow.step.number)
                words(page)
                    .id(page.title)
                    .transition(.opacity)
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    ForEach(page.answers, id: \.label) { answer in
                        OnboardingAnswer(answer: answer, isOnly: page.answers.count == 1) { model.press(answer.action) }
                    }
                }
            }
            .padding(EdgeInsets(top: 28, leading: 36, bottom: 24, trailing: 24))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(OnboardingStyle.padding)
        .frame(width: OnboardingWindowController.size.width, height: OnboardingWindowController.size.height)
        .background(BlinkyTheme.page)
        .clipShape(RoundedRectangle(cornerRadius: OnboardingStyle.corner, style: .circular))
        .overlay(RoundedRectangle(cornerRadius: OnboardingStyle.corner, style: .circular).strokeBorder(OnboardingColor.edge))
        .ignoresSafeArea()
        .animation(OnboardingStyle.change, value: page)
        .blinkyTheme()
        .onChange(of: page.title) { AccessibilityNotification.Announcement("\(page.title) \(page.text)").post() }
    }

    // MARK: - Blinky's side

    private func panel(_ page: OnboardingPage) -> some View {
        ZStack {
            if model.isAtLastStep {
                OnboardingKeys(keys: settings.hotKey.keyCaps).transition(.opacity)
            } else {
                // Up to the notch, where he is from now on.
                BlinkyView(performer: model.blinky, size: OnboardingStyle.panel, isPaused: !model.isVisible)
                    .overlay { if page.hasPointer { OnboardingPointer().transition(.opacity) } }
                    .accessibilityElement()
                    .accessibilityLabel("Blinky")
                    .transition(reduceMotion ? .opacity : .offset(y: -230).combined(with: .scale(scale: 0.3)).combined(with: .opacity))
            }
        }
        .frame(width: OnboardingStyle.panel)
        .frame(maxHeight: .infinity)
        .background(BlinkyTheme.card)
        .overlay(alignment: .topLeading) { OnboardingWindowButtons(onClose: onClose).padding(14) }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .circular))
    }

    // MARK: - His words

    private func words(_ page: OnboardingPage) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text(page.title)
                    .font(.system(size: 36, weight: .bold, design: .rounded)).tracking(OnboardingStyle.titleTracking)
                    .fixedSize()
                    .frame(height: 42)
                    .accessibilityAddTraits(.isHeader)
                Text(page.text)
                    .font(.system(size: 16)).tracking(OnboardingStyle.textTracking).lineSpacing(5)
                    .foregroundStyle(BlinkyTheme.secondary)
                    .frame(maxWidth: 372, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 44)
            below(page).padding(.top, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func below(_ page: OnboardingPage) -> some View {
        switch page.below {
        case .nothing: EmptyView()
        case let .choices(isReady):
            HStack(spacing: 8) {
                OnboardingChoice(name: "Claude", detail: isReady ? "Found on this Mac" : "Looking…", isSelected: isReady) {}
                OnboardingChoice(name: "Another AI", detail: "With your own key", isSelected: false) { model.chooseOtherAI() }
            }
        case let .commands(commands):
            VStack(spacing: 8) { ForEach(commands, id: \.self) { OnboardingCommand(command: $0) } }
        case .otherAI: OnboardingOtherAI(model: model)
        case .hint: OnboardingHint()
        case .voice: OnboardingVoiceBars(voice: model.voice, problem: model.voiceProblem)
        case let .phrases(phrases):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(phrases, id: \.self) { phrase in
                    Text(phrase).font(.system(size: 15, weight: .medium)).tracking(OnboardingStyle.phraseTracking)
                        .padding(.horizontal, 18).frame(height: 40)
                        .background(BlinkyTheme.card, in: Capsule(style: .circular))
                }
            }
        }
    }
}

// MARK: - Another AI

private struct OnboardingOtherAI: View {
    @ObservedObject var model: OnboardingModel
    @FocusState private var focused: Field?
    private enum Field { case url, model, key }

    var body: some View {
        let other = model.other, isFromMore = !OnboardingModel.firstChoices.contains(other)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(OnboardingModel.firstChoices) { preset in
                    OnboardingChoice(name: preset.shortName ?? preset.title, isSelected: preset == other) { model.choose(preset) }
                }
                Menu {
                    ForEach(OnboardingModel.moreChoices) { preset in Button(preset.title) { model.choose(preset) } }
                } label: {
                    OnboardingChoiceLabel(name: isFromMore ? other.shortName ?? "Other" : "More…", isSelected: isFromMore)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .accessibilityLabel(isFromMore ? "\(other.title), more" : "More")
            }
            if model.showsURL { field("Server address, https://…", text: $model.urlDraft, as: .url) }
            if model.showsModel || model.showsKey {
                HStack(spacing: 8) {
                    if model.showsModel { field("Model", text: $model.modelDraft, as: .model) }
                    if model.showsKey { keyField }
                }
            }
            if model.keyProblem {
                note("Your Keychain didn’t take the key. Try again.").foregroundStyle(BlinkyTheme.red)
            } else if other.isLocal || other.backend == .openCode {
                note(other.setupNote).foregroundStyle(BlinkyTheme.secondary)
            }
        }
        .onAppear { focusField() }
        .onChange(of: other) { focusField() }
    }

    private func focusField() {
        // The field may only just be appearing.
        DispatchQueue.main.async { focused = model.showsURL ? .url : model.showsModel ? .model : model.showsKey ? .key : nil }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 13)).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
    }

    private var keyPrompt: String {
        if model.hasSavedKey { return "Saved in your Keychain" }
        return model.showsURL ? "Key" : "Paste your \(model.other.shortName ?? "") key"
    }

    private var keyField: some View {
        HStack(spacing: 12) {
            SecureField("", text: $model.keyDraft)
                .textFieldStyle(.plain).font(.system(size: 15))
                .background(alignment: .leading) { prompt(keyPrompt, for: model.keyDraft) }
                .focused($focused, equals: .key)
                .onSubmit { model.press(.useOtherAI) }
                .accessibilityLabel("\(model.other.title) key")
            if let url = model.other.keyHelpURL, !model.hasSavedKey {
                Link(destination: url) {
                    Text("Get a key").font(.system(size: 12, weight: .medium)).foregroundStyle(BlinkyTheme.text)
                        .padding(.horizontal, 10).frame(height: 24).background(BlinkyTheme.control, in: Capsule(style: .circular))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 18).padding(.trailing, 11)
        .modifier(OnboardingFieldFrame())
    }

    /// The system's own prompt turns a much lighter gray while the field has the keyboard.
    @ViewBuilder
    private func prompt(_ words: String, for text: String) -> some View {
        if text.isEmpty { Text(words).font(.system(size: 15)).foregroundStyle(BlinkyTheme.secondary).lineLimit(1).accessibilityHidden(true) }
    }

    private func field(_ words: String, text: Binding<String>, as field: Field) -> some View {
        TextField("", text: text)
            .textFieldStyle(.plain).font(.system(size: 15)).autocorrectionDisabled()
            .background(alignment: .leading) { prompt(words, for: text.wrappedValue) }
            .focused($focused, equals: field)
            .onSubmit { model.press(.useOtherAI) }
            .accessibilityLabel(field == .url ? "Server address" : "Model")
            .padding(.horizontal, 18)
            .modifier(OnboardingFieldFrame())
    }
}

private struct OnboardingFieldFrame: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(height: 46).overlay(Capsule(style: .circular).strokeBorder(OnboardingColor.field))
    }
}
