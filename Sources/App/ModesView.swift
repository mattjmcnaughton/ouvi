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
/// have their own, and each mode's instructions: what it sends, where that
/// comes from, and the buttons that edit it. Selection and rules are part of
/// the Settings draft and save with it; files change at once.
@MainActor
struct ModesView: View {
    let directory: URL
    @Binding var selected: String
    @Binding var rules: [ModeApp]
    /// The Instructions setting in the draft, which the Default mode follows.
    let instructions: PostProcessingInstructions.Mode
    let back: () -> Void
    @State private var modes: [DictationMode] = []
    /// The mode whose instructions are open, with their text as last read.
    @State private var shown: (id: String, sent: Result<String, PostProcessingInstructions.Problem>)?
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
            Text("A mode tells post-processing what you’re writing. A shortcut uses the mode of the app you’re in; the Record button and every other app use the selected one. Each mode sends only its own instructions: the Instructions setting (Default, Amend, Replace) changes the Default mode alone.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollViewReader { list in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(modes) { mode in
                            row(mode).padding(.horizontal, 12).padding(.vertical, 9).id(mode.id)
                            if mode.id != modes.last?.id { Divider().padding(.horizontal, 12) }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { listHeight = $0 }
                }
                // Opened instructions may start below the fold; bring their row to the top.
                .onChange(of: shown?.id) { _, id in
                    if let id { withAnimation { list.scrollTo(id, anchor: .top) } }
                }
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
        let open = shown?.id == mode.id
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Button { selected = mode.id } label: {
                    HStack(spacing: 7) {
                        Image(systemName: selected == mode.id ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(selected == mode.id ? theme.accent : Color.secondary)
                        Text(mode.name).fontWeight(.semibold).lineLimit(1)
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
                // Verbatim sends nothing, so it has no instructions to show.
                if mode.id != Modes.verbatim {
                    Button { shown = open ? nil : (mode.id, sent(mode.id)) } label: {
                        HStack(spacing: 4) {
                            Text("Instructions")
                            Image(systemName: open ? "chevron.up" : "chevron.down").imageScale(.small)
                        }
                    }
                    .controlSize(.small).fixedSize()
                    .accessibilityLabel("\(mode.name) instructions").accessibilityValue(open ? "Shown" : "Hidden")
                }
            }
            Text(Modes.summary(mode) + (apps.isEmpty ? "" : " In " + apps.map(Self.appName).joined(separator: ", ") + "."))
                .font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let shown, open { detail(mode, shown.sent).padding(.top, 4) }
        }
    }

    /// A mode's instructions: the text it sends, where that comes from, and
    /// the ways to change it.
    @ViewBuilder
    private func detail(_ mode: DictationMode, _ sent: Result<String, PostProcessingInstructions.Problem>) -> some View {
        switch sent {
        case .success(let text):
            ScrollView {
                Text(text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 140)
            .accessibilityLabel("\(mode.name) instructions")
        case .failure(let problem):
            Text(Self.explain(problem, mode: mode, instructions: instructions))
                .font(.callout).foregroundStyle(theme.warning).fixedSize(horizontal: false, vertical: true)
        }
        Text(Self.origin(mode, instructions: instructions))
            .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            if mode.id == Modes.standard {
                Button("Change Instructions…", action: back)
            } else {
                Button(mode.source == .builtIn ? "Edit a copy…" : "Edit file…") { edit(mode) }
                if mode.source != .builtIn {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([Modes.file(mode.id, in: directory)])
                    }
                    Button(mode.source == .edited ? "Reset to ouvi’s" : "Move to Trash") { trash(mode) }
                        .help(mode.source == .edited ? "Moves your copy to the Trash and sends ouvi’s \(mode.name) instructions again."
                              : "Moves this mode’s file to the Trash.")
                }
            }
        }.controlSize(.small)
    }

    /// Where a mode's instructions come from, and what the Instructions setting has to do with them.
    static func origin(_ mode: DictationMode, instructions: PostProcessingInstructions.Mode) -> String {
        let file = Modes.folderName + "/" + mode.id + ".md"
        switch (mode.id, mode.source) {
        case (Modes.standard, _):
            switch instructions {
            case .standard: return "Set by Instructions, now Default: ouvi’s built-in instructions."
            case .amend: return "Set by Instructions, now Amend: ouvi’s built-in instructions, then your file."
            case .replace: return "Set by Instructions, now Replace: only your file."
            }
        case (_, .builtIn):
            return "ouvi’s built-in \(mode.name) instructions, sent on their own. Edit a copy… starts your version from this text; yours then replaces it."
        case (_, .edited):
            return "Your copy, \(file), sent instead of ouvi’s \(mode.name) instructions. Reset brings ouvi’s back."
        case (_, .custom):
            return "Your file, \(file), sent on its own."
        }
    }

    /// Why a mode has nothing to send. Dictation in it then shows the original transcript.
    static func explain(_ problem: PostProcessingInstructions.Problem, mode: DictationMode,
                        instructions: PostProcessingInstructions.Mode) -> String {
        let file = mode.id == Modes.standard ? PostProcessingInstructions.fileName : Modes.folderName + "/" + mode.id + ".md"
        switch problem {
        case .tooLarge: return "\(file) is too large. Keep it under 16 KB."
        case .unreadable: return "Can’t read \(file). It must be yours, and only you may change it."
        case .blank: return "\(file) is blank. Dictation in \(mode.name) shows the original transcript until it has instructions."
        case .missing:
            return mode.id == Modes.standard && instructions == .replace
                ? "Replace needs your instructions in \(file). Until then, dictation in Default shows the original transcript."
                : "These instructions are missing. Dictation in \(mode.name) shows the original transcript."
        }
    }

    /// The instructions `id` sends now, or why it can't. Left out is the
    /// fixed opening every mode shares, as Show default leaves it out;
    /// `ouvi modes show` prints the whole message.
    private func sent(_ id: String) -> Result<String, PostProcessingInstructions.Problem> {
        do {
            let message = try Modes.sent(id, setting: instructions, in: directory)
            let opening = PostProcessingInstructions.frame + "\n\n"
            return .success(message.hasPrefix(opening) ? String(message.dropFirst(opening.count)) : message)
        } catch { return .failure(error as? PostProcessingInstructions.Problem ?? .unreadable) }
    }

    /// Rereads the list and the open instructions, which an editor may have changed.
    private func reload() {
        modes = Modes.list(in: directory)
        if let id = shown?.id { shown = modes.contains { $0.id == id } ? (id, sent(id)) : nil }
    }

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
