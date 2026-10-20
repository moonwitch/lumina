import AppKit
import Carbon.HIToolbox
import SwiftUI

enum Layout {
    static let width: CGFloat = 720
    static let searchHeight: CGFloat = 56
    static let rowHeight: CGFloat = 42
    static let sectionHeight: CGFloat = 26
    static let footerHeight: CGFloat = 34
    static let listPadding: CGFloat = 6
    static let maxListHeight: CGFloat = 8 * rowHeight + sectionHeight + 2 * listPadding
    static let expandedHeight: CGFloat = 480
    static let actionRowHeight: CGFloat = 30
}

/// Owns the launcher panel and its state: query, results, selection and the mode stack.
@MainActor
final class Launcher: ObservableObject {
    static let shared = Launcher()

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            showActions = false
            search(resetSelection: true)
        }
    }
    @Published private(set) var items: [ResultItem] = [] {
        didSet { updatePanelSize() }
    }
    @Published var selection = 0
    @Published private(set) var modeStack: [LauncherMode] = []
    @Published private(set) var customView: AnyView?
    @Published var showActions = false {
        didSet {
            actionSelection = 0
            updatePanelSize()
        }
    }
    @Published var actionSelection = 0
    /// Bumped whenever the search field should take focus.
    @Published private(set) var focusRequest = 0

    let root = RootMode()
    var mode: LauncherMode { modeStack.last ?? root }
    var selectedItem: ResultItem? { items.indices.contains(selection) ? items[selection] : nil }
    var isVisible: Bool { panel.isVisible }

    private lazy var panel: LauncherPanel = {
        let panel = LauncherPanel(rootView: LauncherView(launcher: self))
        panel.onResignKey = { [weak self] in self?.hide(keepState: true) }
        return panel
    }()
    private var searchTask: Task<Void, Never>?
    private var keyMonitor: Any?
    private var panelTop: CGFloat = 0
    private var hiddenAt: Date?

    private init() {}

    // MARK: - Showing and hiding

    func toggle() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        guard !panel.isVisible else {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        // Like Spotlight, come back to a fresh search after being away for a while.
        if let hiddenAt, Date().timeIntervalSince(hiddenAt) > 30 { resetState() }
        AppIndex.shared.refreshIfNeeded()
        positionPanel()
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        focusRequest += 1
        search(resetSelection: false)
    }

    /// Hides the panel. Unless `keepState`, the next show starts at a fresh root search.
    func hide(keepState: Bool = false) {
        guard panel.isVisible else { return }
        showActions = false
        panel.orderOut(nil)
        removeKeyMonitor()
        hiddenAt = Date()
        if !keepState { resetState() }
    }

    private func resetState() {
        modeStack.removeAll()
        customView = nil
        setQuery("")
    }

    // MARK: - Modes

    func push(_ newMode: LauncherMode) {
        if !panel.isVisible { show() }
        showActions = false
        modeStack.append(newMode)
        customView = newMode.makeView(launcher: self)
        items = []
        setQuery("")
        focusRequest += 1
    }

    func pop() {
        guard !modeStack.isEmpty else { return }
        modeStack.removeLast()
        customView = mode.makeView(launcher: self)
        items = []
        setQuery("")
        focusRequest += 1
    }

    // MARK: - Searching

    func refresh() {
        search(resetSelection: false)
    }

    private func setQuery(_ newQuery: String) {
        if query == newQuery { search(resetSelection: true) } else { query = newQuery }
    }

    private func search(resetSelection: Bool) {
        searchTask?.cancel()
        let q = query
        let mode = self.mode
        if resetSelection { selection = 0 }
        guard customView == nil else {
            items = []
            return
        }
        searchTask = Task { [weak self] in
            await mode.search(q) { results in
                guard let self, !Task.isCancelled, self.mode === mode else { return }
                self.items = results
                if self.selection >= results.count { self.selection = max(0, results.count - 1) }
            }
        }
    }

    // MARK: - Actions

    func perform(_ item: ResultItem, actionIndex: Int = 0) {
        guard item.actions.indices.contains(actionIndex) else { return }
        if item.recordsUsage { Frecency.shared.record(item.id) }
        showActions = false
        item.actions[actionIndex].perform(self)
    }

    func performSelected(actionIndex: Int = 0) {
        guard let item = selectedItem else { return }
        perform(item, actionIndex: actionIndex)
    }

    func runCommand(_ id: String) {
        guard let command = CommandRegistry.command(id: id) else { return }
        Frecency.shared.record("cmd:" + id)
        command.run(self)
    }

    func copy(_ text: String, message: String = "Copied to Clipboard") {
        Pasteboard.copy(text)
        hide()
        HUD.shared.show(message)
    }

    func paste(_ text: String) {
        paste(recordInHistory: false) { $0.setString(text, forType: .string) }
    }

    func paste(recordInHistory: Bool, _ write: (NSPasteboard) -> Void) {
        Pasteboard.write(recordInHistory: recordInHistory, write)
        hide()
        Pasteboard.pasteIntoFrontApp()
    }

    // MARK: - Keyboard

    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                return self.handleKey(event)
            }
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    private func handleKey(_ event: NSEvent) -> NSEvent? {
        guard event.window === panel else { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)
        let control = flags.contains(.control)
        let keyCode = Int(event.keyCode)

        if keyCode == kVK_Escape {
            escape()
            return nil
        }
        if command, keyCode == kVK_ANSI_Comma {
            hide(keepState: true)
            SettingsWindowController.shared.show()
            return nil
        }
        if mode.handleKey(event, launcher: self) { return nil }
        // Custom views (scratchpad, output) handle their own keys.
        guard customView == nil else { return event }

        if showActions {
            let count = selectedItem?.actions.count ?? 0
            switch keyCode {
            case kVK_DownArrow: actionSelection = min(actionSelection + 1, max(count - 1, 0)); return nil
            case kVK_UpArrow: actionSelection = max(actionSelection - 1, 0); return nil
            case kVK_Return, kVK_ANSI_KeypadEnter: performSelected(actionIndex: actionSelection); return nil
            case kVK_ANSI_K where command: showActions = false; return nil
            default: break
            }
        }

        let down = keyCode == kVK_DownArrow || (control && (keyCode == kVK_ANSI_N || keyCode == kVK_ANSI_J))
        let up = keyCode == kVK_UpArrow || (control && keyCode == kVK_ANSI_P)
        if down || up {
            moveSelection(down ? 1 : -1)
            return nil
        }

        switch keyCode {
        case kVK_Return, kVK_ANSI_KeypadEnter:
            performSelected(actionIndex: command ? 1 : 0)
            return nil
        case kVK_ANSI_K where command:
            if (selectedItem?.actions.count ?? 0) > 0 { showActions.toggle() }
            return nil
        case kVK_Delete where query.isEmpty && !modeStack.isEmpty:
            pop()
            return nil
        default:
            break
        }

        if command, let digit = Self.digitKeys.firstIndex(of: keyCode), items.indices.contains(digit) {
            selection = digit
            performSelected()
            return nil
        }
        return event
    }

    private static let digitKeys = [kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5,
                                    kVK_ANSI_6, kVK_ANSI_7, kVK_ANSI_8, kVK_ANSI_9]

    private func escape() {
        if showActions {
            showActions = false
        } else if !query.isEmpty {
            query = ""
        } else if !modeStack.isEmpty {
            pop()
        } else {
            hide()
        }
    }

    private func moveSelection(_ delta: Int) {
        guard !items.isEmpty else { return }
        selection = (selection + delta + items.count) % items.count
    }

    /// Renders the panel's current contents, for the LUMINA_SNAPSHOT dev hook.
    func snapshot() -> NSBitmapImageRep? {
        guard let view = panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    // MARK: - Panel geometry

    private func positionPanel() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main ?? NSScreen.screens[0]
        let visible = screen.visibleFrame
        panelTop = visible.maxY - visible.height * 0.18
        let height = preferredHeight()
        panel.setFrame(NSRect(x: visible.midX - Layout.width / 2, y: panelTop - height, width: Layout.width, height: height), display: false)
    }

    private func preferredHeight() -> CGFloat {
        if customView != nil || mode.showsDetail { return Layout.expandedHeight }
        var height = Layout.searchHeight + Layout.footerHeight
        if !items.isEmpty {
            var sections = 0
            var last: String?
            for item in items.prefix(30) where item.section != nil && item.section != last {
                sections += 1
                last = item.section
            }
            let list = CGFloat(items.count) * Layout.rowHeight + CGFloat(sections) * Layout.sectionHeight + 2 * Layout.listPadding
            height += min(Layout.maxListHeight, list) + 1
        }
        if showActions, let count = selectedItem?.actions.count {
            height = max(height, Layout.searchHeight + Layout.footerHeight + CGFloat(count) * Layout.actionRowHeight + 60)
        }
        return height
    }

    private func updatePanelSize() {
        guard panel.isVisible else { return }
        let height = preferredHeight()
        var frame = panel.frame
        guard frame.height != height else { return }
        frame.origin.y = panelTop - height
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}
