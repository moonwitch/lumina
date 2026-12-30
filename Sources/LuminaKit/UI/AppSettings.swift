import SwiftUI

struct AppSettings: View {
    @ObservedObject var settings: Settings
    @ObservedObject private var index = AppIndex.shared
    @State private var filter = ""

    private var apps: [AppEntry] {
        index.apps.filter { filter.isEmpty || $0.name.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Choose which applications appear in search and suggestions. Hidden apps stay installed.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Filter applications", text: $filter).textFieldStyle(.roundedBorder)
            List {
                ForEach(apps, id: \.path) { app in
                    HStack(alignment: .center, spacing: 12) {
                        Toggle("Show \(app.name)", isOn: Binding(
                            get: { !settings.data.hiddenAppPaths.contains(app.path) },
                            set: { setVisible($0, for: app) }
                        ))
                        .toggleStyle(.checkbox)
                        .labelsHidden()
                        .frame(width: 18)

                        Button {
                            setVisible(settings.data.hiddenAppPaths.contains(app.path), for: app)
                        } label: {
                            HStack(alignment: .center, spacing: 12) {
                                Image(nsImage: IconCache.icon(forFile: app.path))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 28, height: 28)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .lineLimit(1)
                                    Text(app.path.abbreviatingHome)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHidden(true)
                    }
                    .frame(minHeight: 38)
                    .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                }
            }
            HStack {
                Text("\(settings.data.hiddenAppPaths.count) hidden").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Show All") { settings.data.hiddenAppPaths.removeAll() }
                    .disabled(settings.data.hiddenAppPaths.isEmpty)
                Button("Rescan Apps") { index.refreshIfNeeded(force: true) }
            }
        }
        .padding(12)
        .onAppear { index.refreshIfNeeded() }
    }

    private func setVisible(_ visible: Bool, for app: AppEntry) {
        if visible { settings.data.hiddenAppPaths.removeAll { $0 == app.path } }
        else if !settings.data.hiddenAppPaths.contains(app.path) { settings.data.hiddenAppPaths.append(app.path) }
    }
}
