import SwiftUI

extension Preferences {
    /// The folder `config.json` is in, where the user's mode files live.
    var configDirectory: URL? {
        settingsPath.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
    }
}

/// The ready page's mode menu, shown while post-processing is on. Choosing a
/// mode saves it at once: it is the mode for the Record button and for every
/// app without a rule of its own.
@MainActor
struct ModePicker: View {
    @ObservedObject var preferences: Preferences
    @State private var modes: [DictationMode] = []

    var body: some View {
        if let settings = preferences.settings, settings.postprocess, let directory = preferences.configDirectory {
            let rules = settings.modeApps.count
            HStack(spacing: 6) {
                Text("Mode")
                Picker("Mode", selection: Binding(get: { settings.mode }, set: { id in
                    var changed = settings
                    changed.mode = id
                    preferences.save(changed)
                })) {
                    ForEach(modes) { Text($0.name).tag($0.id) }
                    // A selected mode whose file is gone stays visible, so it can be changed.
                    if !modes.contains(where: { $0.id == settings.mode }) {
                        Text("\(Modes.name(settings.mode)) (missing)").tag(settings.mode)
                    }
                }.labelsHidden().fixedSize().disabled(preferences.saving)
                if rules > 0 {
                    Text(rules == 1 ? "· 1 app has its own" : "· \(rules) apps have their own")
                }
            }
            .font(.callout).foregroundStyle(.secondary).controlSize(.small)
            .onAppear { modes = Modes.list(in: directory) }
            .onChange(of: preferences.settingsRevision) { modes = Modes.list(in: directory) }
            .help("How post-processing writes your words. Apps can have their own mode in Settings › Post-processing.")
        }
    }
}

/// Settings › Post-processing › Modes: which mode is selected, which apps
/// have their own, and each mode's file. Selection and rules are part of the
/// Settings draft and save with it; files change at once.
@MainActor
struct ModesView: View {
    let directory: URL
    @Binding var selected: String
    @Binding var rules: [ModeApp]
    let back: () -> Void
    @State private var modes: [DictationMode] = []
    @State private var newName = ""
    @State private var problem: String?
    @State private var listHeight: CGFloat = 0
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button(action: back) { Label("Post-processing", systemImage: "chevron.left") }
                    .ouviButton().keyboardShortcut(.cancelAction)
                Spacer()
                Text("Modes").font(.headline)
            }
            Text("A mode tells post-processing what you’re writing. A shortcut uses the mode of the app you’re in; the Record button and every other app use the selected one.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(modes) { mode in
                        row(mode).padding(.horizontal, 12).padding(.vertical, 9)
                        if mode.id != modes.last?.id { Divider().padding(.horizontal, 12) }
                    }
                }
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
            }
            // As tall as its rows, which grow a line when a mode has apps, until it must scroll.
            .frame(height: min(360, max(listHeight, 58)))
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            if !missing.isEmpty {
                HStack(spacing: 8) {
                    Text("No file for \(missing.map(Modes.name).joined(separator: ", ")). Dictation there shows the original transcript.")
                        .font(.callout).foregroundStyle(theme.warning).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Remove") {
                        rules.removeAll { missing.contains($0.mode) }
                        if missing.contains(selected) { selected = Modes.standard }
                    }.controlSize(.small)
                }
            }
            HStack(spacing: 8) {
                TextField("New mode name", text: $newName).textFieldStyle(.roundedBorder)
                    .autocorrectionDisabled().accessibilityLabel("New mode name").onSubmit(create)
                Button("Create…", action: create).controlSize(.small).fixedSize()
                    .disabled(newName.allSatisfy(\.isWhitespace))
            }
            if let problem {
                Text(problem).font(.callout).foregroundStyle(theme.warning).fixedSize(horizontal: false, vertical: true)
            }
            Text("Your modes are Markdown files in \((Modes.folder(in: directory).path as NSString).abbreviatingWithTildeInPath). Their text goes to the post-processing provider with each transcript. Save in Settings to keep changes to the selection and apps.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
    }

    /// Modes the selection or a rule names that no longer have a file.
    private var missing: [String] {
        Set(rules.map(\.mode) + [selected]).subtracting(modes.map(\.id)).sorted()
    }

    private func row(_ mode: DictationMode) -> some View {
        let apps = rules.filter { $0.mode == mode.id }.map(\.app)
        let hasFile = mode.source != .builtIn
        let editable = mode.id != Modes.standard && mode.id != Modes.verbatim
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { selected = mode.id } label: {
                    HStack(spacing: 7) {
                        Image(systemName: selected == mode.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected == mode.id ? theme.accent : Color.secondary)
                        Text(mode.name).fontWeight(.semibold)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.name) mode")
                .accessibilityAddTraits(selected == mode.id ? [.isSelected] : [])
                Spacer(minLength: 0)
                Menu(apps.isEmpty ? "Apps" : apps.count == 1 ? "1 app" : "\(apps.count) apps") {
                    let running = Self.runningApps().filter { app in !rules.contains { $0.app == app.id } }
                    if !apps.isEmpty {
                        Section("Uses \(mode.name)") {
                            ForEach(apps, id: \.self) { app in
                                Button("Remove \(Self.appName(app))") { rules.removeAll { $0.app == app } }
                            }
                        }
                    }
                    Section(running.isEmpty ? "Open an app to add it here" : "Add an open app") {
                        ForEach(running, id: \.id) { app in
                            Button(app.name) { rules.append(ModeApp(app: app.id, mode: mode.id)) }
                        }
                    }
                }.controlSize(.small).fixedSize()
                if editable {
                    Menu {
                        Button(hasFile ? "Edit file…" : "Edit a copy…") { edit(mode) }
                        if hasFile {
                            Button("Show in Finder") {
                                NSWorkspace.shared.activateFileViewerSelecting([Modes.file(mode.id, in: directory)])
                            }
                            Button(mode.source == .edited ? "Move my copy to the Trash" : "Move to Trash") { trash(mode) }
                        }
                    } label: { Image(systemName: "ellipsis") }
                        .menuIndicator(.hidden).controlSize(.small).fixedSize().accessibilityLabel("\(mode.name) file")
                }
            }
            Text(Modes.summary(mode) + (apps.isEmpty ? "" : " In " + apps.map(Self.appName).joined(separator: ", ") + "."))
                .font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func reload() { modes = Modes.list(in: directory) }

    /// Starts the user's copy if there is none (from the shipped mode, or
    /// ouvi's default for a new one) and opens it in the Markdown app, or TextEdit.
    private func edit(_ mode: DictationMode) {
        let seed = (Modes.shipped.contains(mode.id) ? try? Modes.readShipped(mode.id) : nil)
            ?? (try? PostProcessingInstructions.readDefault()) ?? ""
        do { try Modes.create(mode.id, in: directory, seed: seed) }
        catch { problem = "Couldn’t create that file. Check the settings folder’s permissions."; return }
        problem = nil
        reload()
        let file = Modes.file(mode.id, in: directory)
        if NSWorkspace.shared.urlForApplication(toOpen: file) != nil {
            NSWorkspace.shared.open(file)
        } else {
            NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/TextEdit.app"),
                                    configuration: NSWorkspace.OpenConfiguration())
        }
    }

    private func create() {
        guard let id = Modes.id(named: newName) else {
            problem = "Name it with letters or numbers. Default and Verbatim are taken."
            return
        }
        newName = ""
        edit(DictationMode(id: id, source: .custom))
    }

    /// The Trash keeps the file. A mode with no file left loses its apps and its selection.
    private func trash(_ mode: DictationMode) {
        do { try FileManager.default.trashItem(at: Modes.file(mode.id, in: directory), resultingItemURL: nil) }
        catch { problem = "Couldn’t move that file to the Trash."; return }
        problem = nil
        reload()
        guard !modes.contains(where: { $0.id == mode.id }) else { return }
        rules.removeAll { $0.mode == mode.id }
        if selected == mode.id { selected = Modes.standard }
    }

    /// Open apps with windows, by name: the ones a rule is most likely for.
    private static func runningApps() -> [(id: String, name: String)] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, Modes.validApp(id),
                  id != Bundle.main.bundleIdentifier else { return nil }
            return (id, app.localizedName ?? id)
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The app's name as Finder shows it, or its identifier when it isn't installed.
    static func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        let name = FileManager.default.displayName(atPath: url.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }
}
