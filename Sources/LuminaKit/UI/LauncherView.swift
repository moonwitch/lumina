import SwiftUI

struct LauncherView: View {
    @ObservedObject var launcher: Launcher

    var body: some View {
        VStack(spacing: 0) {
            header
            if let custom = launcher.customView {
                Divider()
                custom.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if launcher.mode.showsDetail {
                Divider()
                HStack(spacing: 0) {
                    ResultsList(launcher: launcher, compact: true)
                        .frame(width: 290)
                    Divider()
                    DetailPane(item: launcher.selectedItem)
                }
                .frame(maxHeight: .infinity)
            } else if !launcher.items.isEmpty {
                Divider()
                ResultsList(launcher: launcher, compact: false)
                    .frame(maxHeight: .infinity)
            }
            Spacer(minLength: 0)
            Divider()
            Footer(launcher: launcher)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PanelBackground())
        .overlay(alignment: .bottomTrailing) {
            if launcher.showActions, let item = launcher.selectedItem {
                ActionsMenu(launcher: launcher, item: item)
                    .padding(.trailing, 10)
                    .padding(.bottom, Layout.footerHeight + 6)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            if launcher.modeStack.isEmpty {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
            } else {
                Button(action: launcher.pop) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                        Image(systemName: launcher.mode.symbol).font(.system(size: 12))
                        Text(launcher.mode.title).font(.system(size: 13, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            if launcher.customView == nil {
                SearchField(text: $launcher.query, placeholder: launcher.mode.placeholder, focusRequest: launcher.focusRequest)
            } else {
                Spacer()
                Text("esc to go back").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Layout.searchHeight)
    }
}

private struct PanelBackground: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .clipShape(shape)
                .glassEffect(.regular, in: shape)
        } else {
            content
                .background(VisualEffectBackground())
                .clipShape(shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.12)))
        }
    }
}

struct ResultsList: View {
    @ObservedObject var launcher: Launcher
    let compact: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(launcher.items.enumerated()), id: \.offset) { index, item in
                        VStack(spacing: 0) {
                            if let section = item.section, index == 0 || launcher.items[index - 1].section != section {
                                Text(section)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 10)
                                    .frame(height: Layout.sectionHeight, alignment: .bottom)
                                    .padding(.bottom, 2)
                            }
                            ResultRow(item: item, isSelected: index == launcher.selection, compact: compact)
                                .onTapGesture {
                                    launcher.selection = index
                                    launcher.performSelected()
                                }
                        }
                        .id(index)
                    }
                }
                .padding(Layout.listPadding)
            }
            .onChange(of: launcher.selection) { _, newValue in
                proxy.scrollTo(newValue)
            }
        }
    }
}

struct ResultRow: View {
    let item: ResultItem
    let isSelected: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 10) {
            IconView(icon: item.icon, size: 24)
            HStack(spacing: 8) {
                Text(item.title)
                    .font(.system(size: 14))
                    .lineLimit(1)
                if !compact, let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            if let accessory = item.accessory {
                Text(accessory)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Layout.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Color.primary.opacity(0.11) : .clear)
        )
        .contentShape(Rectangle())
    }
}

struct IconView: View {
    let icon: ItemIcon
    let size: CGFloat

    var body: some View {
        Group {
            switch icon {
            case let .symbol(name, color):
                Image(systemName: name)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(RoundedRectangle(cornerRadius: size * 0.25, style: .continuous).fill(color.gradient))
            case let .file(path):
                Image(nsImage: IconCache.icon(forFile: path)).resizable()
            case let .thumbnail(path):
                if let image = IconCache.thumbnail(path) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    Image(systemName: "photo")
                }
            case let .emoji(emoji):
                Text(emoji).font(.system(size: size * 0.8))
            case let .image(image):
                Image(nsImage: image).resizable()
            }
        }
        .frame(width: size, height: size)
    }
}

@MainActor
enum IconCache {
    private static let icons = NSCache<NSString, NSImage>()

    static func icon(forFile path: String) -> NSImage {
        if let cached = icons.object(forKey: path as NSString) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 64, height: 64)
        icons.setObject(image, forKey: path as NSString)
        return image
    }

    static func thumbnail(_ path: String) -> NSImage? {
        let key = "thumb:" + path as NSString
        if let cached = icons.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOfFile: path) else { return nil }
        icons.setObject(image, forKey: key)
        return image
    }
}

private struct DetailPane: View {
    let item: ResultItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let detail = item?.detail {
                Group {
                    if let path = detail.imagePath, let image = IconCache.thumbnail(path) {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(16)
                    } else {
                        ScrollView {
                            Text(detail.text ?? "")
                                .font(.system(size: 12, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                                .padding(16)
                        }
                    }
                }
                .frame(maxHeight: .infinity)
                if !detail.metadata.isEmpty {
                    Divider()
                    VStack(spacing: 6) {
                        ForEach(Array(detail.metadata.enumerated()), id: \.offset) { _, entry in
                            HStack {
                                Text(entry.0).foregroundStyle(.secondary)
                                Spacer()
                                Text(entry.1).lineLimit(1).truncationMode(.middle)
                            }
                            .font(.system(size: 12))
                        }
                    }
                    .padding(12)
                }
            } else {
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct Footer: View {
    @ObservedObject var launcher: Launcher

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: launcher.mode.symbol).font(.system(size: 11))
            Text(launcher.mode.title).font(.system(size: 12, weight: .medium))
            Spacer()
            if launcher.customView == nil, let item = launcher.selectedItem {
                if let primary = item.actions.first {
                    hint(primary.title, key: "↵")
                }
                if item.actions.count > 1 {
                    Divider().frame(height: 14)
                    hint("Actions", key: "⌘K")
                }
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: Layout.footerHeight)
    }

    private func hint(_ title: String, key: String) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.system(size: 12)).foregroundStyle(.primary)
            Text(key)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}

private struct ActionsMenu: View {
    @ObservedObject var launcher: Launcher
    let item: ResultItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(item.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            ForEach(Array(item.actions.enumerated()), id: \.offset) { index, action in
                HStack(spacing: 8) {
                    Image(systemName: action.symbol).frame(width: 16)
                    Text(action.title).lineLimit(1)
                    Spacer()
                    if index < 2 {
                        Text(index == 0 ? "↵" : "⌘↵").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 13))
                .padding(.horizontal, 10)
                .frame(height: Layout.actionRowHeight)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(index == launcher.actionSelection ? Color.accentColor.opacity(0.85) : .clear)
                )
                .foregroundStyle(index == launcher.actionSelection ? Color.white : Color.primary)
                .contentShape(Rectangle())
                .onTapGesture { launcher.perform(item, actionIndex: index) }
            }
        }
        .padding(6)
        .frame(width: 300)
        .background(VisualEffectBackground(material: .menu))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }
}

/// AppKit text field, so focus can be set reliably inside the non-activating panel.
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var focusRequest: Int

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.usesSingleLineMode = true
        field.cell?.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.text = $text
        if field.stringValue != text { field.stringValue = text }
        field.placeholderString = placeholder
        if context.coordinator.lastFocusRequest != focusRequest {
            context.coordinator.lastFocusRequest = focusRequest
            DispatchQueue.main.async {
                guard let window = field.window else { return }
                window.makeFirstResponder(field)
                field.currentEditor()?.selectedRange = NSRange(location: field.stringValue.utf16.count, length: 0)
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var text: Binding<String>
        var lastFocusRequest = -1

        init(text: Binding<String>) { self.text = text }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            text.wrappedValue = field.stringValue
        }
    }
}
