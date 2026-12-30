import AppKit
import SwiftUI

@MainActor
final class ScratchpadStore: ObservableObject {
    static let shared = ScratchpadStore()

    @Published var text: String {
        didSet {
            guard text != oldValue else { return }
            hasChanges = true
            scheduleSave()
        }
    }

    private let url: URL
    private var saveWork: DispatchWorkItem?
    private var hasChanges = false

    init(url: URL = Storage.directory.appendingPathComponent("scratchpad.md")) {
        self.url = url
        text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    func save() {
        saveWork?.cancel()
        saveWork = nil
        guard hasChanges else { return }
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            hasChanges = false
        } catch {
            // Keep the note in memory so the next save can retry.
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}

/// A note that stays open when the launcher or another app takes focus.
@MainActor
final class ScratchpadWindowController: NSObject, NSWindowDelegate {
    static let shared = ScratchpadWindowController()
    private var panel: NSPanel?
    private let state = ScratchpadWindowState()

    func show() {
        let panel = self.panel ?? makePanel()
        panel.makeKeyAndOrderFront(nil)
        state.focusRequest += 1
    }

    func windowWillClose(_ notification: Notification) {
        ScratchpadStore.shared.save()
    }

    func saveIfCreated() {
        if panel != nil { ScratchpadStore.shared.save() }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 390, height: 420),
                            styleMask: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Scratchpad"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 280, height: 240)
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: ScratchpadView(store: .shared, state: state))
        if !panel.setFrameUsingName("Scratchpad") { panel.center() }
        panel.setFrameAutosaveName("Scratchpad")
        self.panel = panel
        return panel
    }
}

@MainActor
private final class ScratchpadWindowState: ObservableObject {
    @Published var focusRequest = 0
}

private struct ScratchpadView: View {
    @ObservedObject var store: ScratchpadStore
    @ObservedObject var state: ScratchpadWindowState
    @FocusState private var focused: Bool

    private let ink = Color(red: 0.30, green: 0.25, blue: 0.16)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Text("SCRATCHPAD")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.3)
                    .foregroundStyle(ink.opacity(0.5))
                Spacer()
            }
            .frame(height: 42)

            ZStack(alignment: .topLeading) {
                if store.text.isEmpty {
                    Text("Start writing…")
                        .foregroundStyle(ink.opacity(0.38))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 8)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $store.text)
                    .scrollContentBackground(.hidden)
                    .foregroundStyle(ink)
                    .focused($focused)
            }
            .font(.system(size: 16))
            .padding(.horizontal, 22)
            .padding(.bottom, 22)
        }
        .background(Color(red: 1.0, green: 0.96, blue: 0.78))
        .preferredColorScheme(.light)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: state.focusRequest) { _, _ in
            focused = false
            DispatchQueue.main.async { focused = true }
        }
    }
}
