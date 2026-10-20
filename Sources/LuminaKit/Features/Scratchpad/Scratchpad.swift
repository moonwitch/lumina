import SwiftUI

@MainActor
final class ScratchpadStore: ObservableObject {
    static let shared = ScratchpadStore()

    @Published var text: String {
        didSet { scheduleSave() }
    }

    private let url = Storage.directory.appendingPathComponent("scratchpad.md")
    private var saveWork: DispatchWorkItem?

    private init() {
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [url, text] in
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

@MainActor
final class ScratchpadMode: LauncherMode {
    let title = "Scratchpad"
    let symbol = "note.text"

    func makeView(launcher: Launcher) -> AnyView? {
        AnyView(ScratchpadView(store: .shared))
    }
}

private struct ScratchpadView: View {
    @ObservedObject var store: ScratchpadStore
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $store.text)
            .font(.system(size: 14))
            .scrollContentBackground(.hidden)
            .focused($focused)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .onAppear {
                DispatchQueue.main.async { focused = true }
            }
    }
}
