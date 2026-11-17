import PhoneKeysShared

/// Manual Phase 1 tests: pick one from the menu, click into a text field,
/// and check that the result matches `expected`.
enum InjectionTest: String, CaseIterable, Identifiable {
    case mixedChunked
    case mixedPerCharacter
    case phoneLikeEdits
    case multiline

    var id: String { rawValue }

    static let sample = "سلام hello نیم‌فاصله 👋 ۱۲۳ test."

    var title: String {
        switch self {
        case .mixedChunked: "Mixed Persian/English (chunked)"
        case .mixedPerCharacter: "Mixed Persian/English (one char per event)"
        case .phoneLikeEdits: "Simulated phone typing + autocorrect"
        case .multiline: "Multiline text"
        }
    }

    /// What the text field should contain afterwards (for a field that was empty).
    var expected: String {
        switch self {
        case .mixedChunked, .mixedPerCharacter: Self.sample
        case .phoneLikeEdits: "hello world سلام دنیا"
        case .multiline: "line one\nخط دوم\n\tindented"
        }
    }

    @MainActor
    func run(on injector: TextInjector) async {
        let original = injector.planner
        defer { injector.planner = original }

        switch self {
        case .mixedChunked:
            injector.planner = KeystrokePlanner(maxChunkUTF16: 20)
            injector.type(Self.sample)

        case .mixedPerCharacter:
            injector.planner = KeystrokePlanner(maxChunkUTF16: 1)
            injector.type(Self.sample)

        case .phoneLikeEdits:
            // Exactly what the iPhone would send while typing, with autocorrect fixing words.
            let steps: [Message] = [
                .edit(delete: 0, insert: "h"), .edit(delete: 0, insert: "e"),
                .edit(delete: 0, insert: "l"), .edit(delete: 0, insert: "o"),
                .edit(delete: 4, insert: "hello"),          // autocorrect: "helo" → "hello"
                .edit(delete: 0, insert: " wrld"),
                .edit(delete: 4, insert: "world"),          // "wrld" → "world"
                .edit(delete: 0, insert: " سل"),
                .edit(delete: 0, insert: "م"),
                .edit(delete: 2, insert: "لام"),            // "سلم" → "سلام"
                .edit(delete: 0, insert: " دنیا"),
            ]
            for step in steps {
                injector.apply(step)
                try? await Task.sleep(for: .milliseconds(80))   // human-ish pace
            }

        case .multiline:
            injector.type("line one\nخط دوم\n\tindented")
        }
    }
}
