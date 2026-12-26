import AppKit
import AVFoundation
import Combine
import SwiftUI
import ServiceManagement

@MainActor
final class ShellDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private let presentation = Presentation()
    private var demoWindow: NSWindow!
    private var escapeMonitor: Any?
    private var stageObserver: AnyCancellable?
    /// Record was chosen while microphone access was undecided, so macOS will
    /// show its prompt for this request, which closes the transient popover.
    private var microphonePromptExpected = false
    private let synthetic = CommandLine.arguments.contains("--synthetic-demo")
    /// Content-free `app.log`, in the folder the helper reports; inert in the demo.
    private lazy var appLog: AppLog = synthetic ? .inert : AppLog()
    private let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ouvi")
    private lazy var dictation = DictationController(presentation: presentation,
        makeRequest: { [unowned self] in
            HelperRequest(settings: preferences.settings, helper: helper, preview: { [presentation, id = presentation.requestID] text in
                guard presentation.requestID == id, presentation.stage == .recording else { return }
                presentation.livePreview = text
            }, appended: { [presentation, id = presentation.requestID, delivery] text in
                // Typed while recording and transcribing; never after Cancel.
                guard presentation.requestID == id, [.recording, .transcribing].contains(presentation.stage) else { return }
                delivery?.append(text)
            })
        },
        permission: { await MicrophoneCapture.requestPermission() },
        makeCapture: { MicrophoneCapture(sink: $0, event: $1) },
        cue: { [unowned self] in play($0) }, log: appLog)
    /// First-run setup. The synthetic demo never opens the microphone.
    private lazy var setup: Setup = synthetic ? .inert : Setup(
        status: {
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .allowed
            case .notDetermined: return .undecided
            default: return .denied
            }
        },
        request: { [unowned self] in await askForMicrophone() },
        makeCapture: { MicrophoneCapture(sink: $0, event: $1) })
    private var keysObserver: AnyCancellable?
    /// The first settings read decides whether setup opens by itself.
    private var settingsRead = false
    /// The synthetic demo never reads credentials or settings.
    private lazy var preferences = Preferences(run: synthetic || !FileManager.default.isExecutableFile(atPath: helper.path)
        ? nil : Preferences.helper(helper), log: appLog)
    /// Updates through the Homebrew cask; the synthetic demo never checks.
    private lazy var updater = Updater(run: synthetic || !FileManager.default.isExecutableFile(atPath: helper.path)
        ? nil : Preferences.helper(helper), log: appLog)
    private var updateObserver: AnyCancellable?
    private var pageObserver: AnyCancellable?
    /// The one hosted surface. It lives in the popover, or in the shortcut
    /// panel while a shortcut-started request is shown there; never both.
    private var surface: NSHostingController<OuviView>!
    /// The registered record and cancel chords, named in the panel's hint.
    private var registered: PanelShortcuts?
    private let panel = ShortcutPanel(contentRect: NSRect(x: 0, y: 0, width: OuviView.width, height: 200),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: true)
    private var panelShown = false
    /// A shortcut's request is waiting for its microphone before the panel shows.
    private var panelDue = false
    /// The same wait, for a request that shows the indicator instead.
    private var indicatorDue: IndicatorStyle?
    /// Where the focused field said its text cursor is when an into-app
    /// request started, for an indicator turned on to sit there; else nil.
    private var indicatorCaret: CGRect?
    /// The hints for the request the panel shows: its own chord, and where an
    /// into-app request will put the text.
    private var panelHints: PanelShortcuts?
    private var listeningObserver: AnyCancellable?
    /// The view inside the panel's backdrop that hosts the surface.
    private var panelContent: NSView?
    /// The panel's top-left corner on screen; it grows and shrinks below it.
    private var panelAnchor = NSPoint.zero
    /// The size the panel has or is moving to.
    private var panelSize = NSSize.zero
    /// The frontmost application when a shortcut started the request.
    private var previousApp: NSRunningApplication?
    private var gesture = ShortcutGesture()
    private var pasteGesture = ShortcutGesture()
    /// The into-app shortcut's request, for typing streamed text; else nil.
    private var delivery: AppDelivery?
    /// The registered into-app chord, when it is on.
    private var pasteDisplay: String?
    private var shortcuts: GlobalShortcuts?
    /// Invalidates a pending timed hide.
    private var hideGeneration = 0
    /// The pill, orb or Ovo some shortcut dictations show instead of the panel.
    private lazy var indicator = IndicatorPanel(presentation: presentation,
                                                expand: { [weak self] in self?.expandIndicator() },
                                                moved: { [weak self] in
        // Dragged away from the text cursor, Ovo moves for that dictation only.
        guard let self, indicatorCaret == nil else { return }
        dropped = $0
        saveDropped()
    })
    /// Where Ovo was dropped, until it is saved once no request needs the
    /// settings it started with (`saveDropped`).
    private var dropped: IndicatorOffset?
    /// The current shortcut request shows no panel while it works: the
    /// indicator, or only the menu bar ring. Review and issues still open it.
    private var compact = false
    private var levelObserver: AnyCancellable?
    private var settingsObserver: AnyCancellable?
    private var copyObserver: AnyCancellable?
    private var sizeObserver: AnyCancellable?
    private var logsObserver: AnyCancellable?
    /// `app_launched` is written once the logs folder is known.
    private var launchLogged = false
    /// The last registration logged, so rereading unchanged settings logs nothing.
    private var loggedRegistration: [String]?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover)
        popover.behavior = .transient
        popover.delegate = self
        NSApp.mainMenu = Self.mainMenu()
        var revealLogs: ((String) -> Void)?
        if !synthetic { revealLogs = { path in Self.revealInFinder(path) } }
        let login: LoginItem = synthetic ? LoginItem.inert : loginItem
        let surface = NSHostingController(rootView:
            OuviView(presentation: presentation,
                      preferences: preferences,
                      setup: setup,
                      loginItem: login,
                      revealLogs: revealLogs,
                      chooseFolder: { [weak self] in self?.chooseTranscriptFolder() },
                      log: appLog,
                      record: { [weak self] in
                          guard let self else { return }
                          if synthetic {
                              presentation.begin()
                          } else {
                              let undecided = AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
                              dictation.record()
                              // Set after record(): reserving a request passes through Ready first.
                              microphonePromptExpected = undecided && presentation.stage == .awaitingAdmission
                          }
                      }, stop: { [weak self] in
                          guard let self else { return }
                          if synthetic { presentation.release() } else { dictation.stop() }
                      }, retry: { [weak self] in
                          self?.dictation.retry()
                      }, cancel: { [weak self] in
                          guard let self else { return }
                          if synthetic { presentation.cancel() } else { dictation.cancel() }
                      }, copy: Self.copy,
                      installUpdate: { [weak self] in self?.installUpdate() })
        )
        // The popover takes its size from the view through preferredContentSize,
        // which keeps it attached to the menu-bar item as states change height.
        // Left to resize its own window, the hosting view built with the macOS 26
        // SDK grows upward from a fixed bottom edge, over the menu bar.
        surface.sizingOptions = .preferredContentSize
        popover.contentViewController = surface
        self.surface = surface
        limitPages(to: nil)
        // Handle active cancellation before normal popover key processing.
        // Only events delivered to this app, and never review-mode Escape.
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.keyCode == 53,
                  presentation.stage.active else { return event }
            if synthetic { presentation.cancel() } else { dictation.cancel() }
            return nil
        }
        // The menu-bar item is the only sign of work while the popover is closed.
        // @Published delivers the new stage before storing it. Reflect it one
        // main-queue turn later: AppKit work done before the value is stored made
        // macOS 26 render the popover with the old stage and never again, leaving
        // "Ready" on screen after a failure. Stages still arrive in order.
        stageObserver = presentation.$stage.receive(on: DispatchQueue.main)
            .sink { [weak self] stage in self?.reflect(stage) }
        pageObserver = preferences.$showingSettings.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] showing in
            guard let self, !showing else { return }
            saveDropped()
            guard !presentation.canRetry,
                  case .issue(let issue) = presentation.stage, issue.settingsFix else { return }
            presentation.reset()
        }
        // Explicit test/demo mode is never selected by a backend/capture failure.
        guard synthetic else {
            startShortcuts()
            return
        }
        demoWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        demoWindow.title = "ouvi · Demo controls"
        demoWindow.isReleasedWhenClosed = false
        let demoController = NSHostingController(rootView:
            DemoControls(presentation: presentation, showPopover: showPopover)
        )
        demoWindow.contentViewController = demoController
        demoWindow.setContentSize(demoController.view.fittingSize)
        demoWindow.center()
        demoWindow.makeKeyAndOrderFront(nil)
        // Activate only the explicit demo harness, never an intended destination.
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        // The popover shows the whole request, and its review if one follows.
        compact = false
        indicator.hide()
        // The same surface, in the same state, moves back from the panel.
        (panelDue, indicatorDue) = (false, nil)
        hidePanel(returnFocus: false)
        limitPages(to: button.window?.screen)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// The user opened Ouvi's own surface: take the keyboard so Return, Escape
    /// and the review editor work at once. Never used for the demo harness, and
    /// never activates any other application.
    private func showPopoverForKeyboard() {
        showPopover()
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private var statusState = "Ready"

    /// Setup pages scroll rather than outgrow the screen: room below the menu
    /// bar, less the header and the popover's arrow and margins.
    private func limitPages(to screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else { return }
        surface.rootView = surface.rootView.limitingPages(to: max(240, screen.visibleFrame.height - 90))
    }

    /// The menu-bar item's tooltip and accessibility value. External mode is
    /// named here too, not only in the popover.
    private func labelStatusItem() {
        let settings = preferences.settings
        let external = settings.map { " Audio goes to \(providerName($0.provider))\($0.useStreaming ? " as you speak" : " when you stop")." } ?? ""
        let update = updater.latest.map { " ouvi \($0) is available: right-click to install it." }
            ?? " Right-click to check for updates or quit."
        statusItem.button?.setAccessibilityValue(statusState + external + (updater.latest.map { " ouvi \($0) is available." } ?? ""))
        statusItem.button?.toolTip = synthetic ? "ouvi synthetic demo: \(statusState). Right-click for demo controls."
            : "\(Preferences.appName): \(statusState).\(external)\(update)"
    }

    private func reflect(_ stage: DemoStage) {
        showDue()
        followPanel()
        saveDropped()
        let symbol: String?, state: String
        switch stage {
        case .ready, .cancelled, .noSpeech: (symbol, state) = (nil, "Ready")
        case .delivered:
            (symbol, state) = ("checkmark.circle", presentation.destination.map { "Inserted into \($0)" } ?? "Inserted")
            // Long enough to read, then Ready, which closes whatever showed it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [presentation] in presentation.acknowledgeDelivery() }
        case .awaitingAdmission: (symbol, state) = (nil, "Preparing to record")
        case .recording: (symbol, state) = (nil, "Recording")
        case .transcribing: (symbol, state) = (nil, "Transcribing")
        case .cleaning: (symbol, state) = (nil, "Post-processing")
        case .fallback: (symbol, state) = ("text.cursor", "Transcript ready to review")
        case .issue: (symbol, state) = ("exclamationmark.triangle", "Needs attention")
        }
        let name = synthetic ? "ouvi synthetic demo" : Preferences.appName
        statusItem.button?.image = symbol.map { NSImage(systemSymbolName: $0, accessibilityDescription: name) }
            ?? StatusIcon.ring(recording: stage == .recording, fill: ringFill, badge: updater.latest != nil && stage != .recording,
                               accessibilityDescription: name)
        pulseStatusItem(stage == .transcribing || stage == .cleaning)
        statusState = state
        labelStatusItem()
        if stage == .fallback { setup.dictated() }
        // The macOS microphone prompt closes the transient popover. Only for the
        // request that showed it, bring back what the user's answer led to: Stop
        // after Allow, or the way to System Settings after Don't Allow. A popover
        // closed any other way was the user's choice, perhaps to work in another
        // application, and nothing here reopens it or takes focus.
        // Every transition passes through Ready (`Presentation.reset`), so only
        // a settled stage answers or abandons the expectation.
        guard stage != .awaitingAdmission, stage != .ready else { return }
        let answered = stage == .recording || stage == .issue(.microphonePermission)
        let reopen = microphonePromptExpected && answered && !popover.isShown && !panelShown
        microphonePromptExpected = false
        if reopen {
            DispatchQueue.main.async { [weak self] in
                guard let self, presentation.stage == stage, !popover.isShown else { return }
                showPopoverForKeyboard()
            }
        }
    }

    /// Transcribing breathes the ring between full and dimmed ink; with Reduce
    /// Motion it holds dimmed instead.
    private func pulseStatusItem(_ on: Bool) {
        guard let button = statusItem.button else { return }
        button.wantsLayer = true
        button.layer?.removeAnimation(forKey: "pulse")
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        button.alphaValue = on && reduceMotion ? 0.45 : 1
        guard on, !reduceMotion else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 1
        pulse.toValue = 0.35
        pulse.duration = 0.8
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        button.layer?.add(pulse, forKey: "pulse")
    }

    @objc private func togglePopover() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            popover.performClose(nil)
            if synthetic {
                demoWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            } else if let button = statusItem.button {
                let menu = NSMenu()
                let update: NSMenuItem
                switch updater.state {
                case .available(_, let latest):
                    update = menu.addItem(withTitle: "Install ouvi \(latest)…", action: #selector(installUpdate), keyEquivalent: "")
                case .installing(let latest):
                    update = menu.addItem(withTitle: "Installing ouvi \(latest)…", action: nil, keyEquivalent: "")
                case .checking:
                    update = menu.addItem(withTitle: "Checking for Updates…", action: nil, keyEquivalent: "")
                default:
                    update = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
                }
                update.target = self
                menu.addItem(.separator())
                let quit = menu.addItem(withTitle: "Quit \(Preferences.appName)", action: #selector(ShellDelegate.quit), keyEquivalent: "")
                quit.target = self
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.minY), in: button)
            }
            return
        }
        if popover.isShown {
            popover.performClose(nil)
        } else if synthetic {
            showPopover()
        } else {
            showPopoverForKeyboard()
        }
    }

    private func chooseTranscriptFolder() -> String? {
        let picker = NSOpenPanel()
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = true
        picker.message = "ouvi will use a private ouvi-transcripts folder inside the folder you choose."
        picker.prompt = "Choose"
        popover.behavior = .applicationDefined
        defer { popover.behavior = .transient; surface.view.window?.makeKey() }
        guard picker.runModal() == .OK, let parent = picker.url else { return nil }
        return parent.appendingPathComponent("ouvi-transcripts").path
    }

    /// A short system sound as the microphone opens and as Stop ends the
    /// recording, unless Settings turns them off.
    private func play(_ cue: DictationController.Cue) {
        guard preferences.settings?.playSounds != false else { return }
        NSSound(named: cue == .start ? "Tink" : "Pop")?.play()
    }

    /// Setup's microphone prompt. The transient popover would close under the
    /// macOS alert, so it is held open for the answer and given the keys back.
    private func askForMicrophone() async -> Bool {
        popover.behavior = .applicationDefined
        let allowed = await MicrophoneCapture.requestPermission()
        // macOS hands activation back to the app that was in front before its
        // alert, a moment after the answer. Take the keys back once it has, and
        // go transient only then: a transient popover in an inactive app closes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self else { return }
            if popover.isShown {
                NSApp.activate(ignoringOtherApps: true)
                surface.view.window?.makeKey()
            } else if !panelShown, setup.step != nil {
                showPopoverForKeyboard()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.popover.behavior = .transient }
        }
        return allowed
    }

    func popoverWillShow(_ notification: Notification) { setup.appeared() }
    func popoverDidClose(_ notification: Notification) { setup.disappeared() }

    /// An accessory app shows no menu bar, but its text fields still find
    /// Paste, Copy, Cut, Select All and Undo through the main menu's key
    /// equivalents. Without it ⌘V cannot paste an API key.
    private static func mainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let menu = NSMenu()
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        return menu
    }

    private static func copy(_ text: String) -> Bool {
        LocalClipboard().write(text)
    }

    /// The logs folder, selected in Finder. A folder not created yet shows nothing.
    private static func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path, isDirectory: true)])
    }

    /// Open at login through ServiceManagement, applied at once from Settings.
    private var loginItem: LoginItem {
        let log = appLog
        return LoginItem(status: {
            switch SMAppService.mainApp.status {
            case .enabled: return .enabled
            case .requiresApproval: return .requiresApproval
            default: return .disabled
            }
        }, set: { on in
            let mode = on ? "enabled" : "disabled"
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                log.record(.loginItemChanged, AppLogFields(mode: mode))
                return true
            } catch {
                // The mode that could not be set; never the error's text.
                log.record(.loginItemFailed, AppLogFields(mode: mode))
                return false
            }
        }, openSettings: { SMAppService.openSystemSettingsLoginItems() })
    }

    // MARK: Global shortcuts and the shortcut panel

    private func startShortcuts() {
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        // The panel fades itself. Left to the system, ordering it out and back
        // to return the keys after Copy blinks it off screen on macOS 26.
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        let (backdrop, content) = Self.panelBackdrop()
        panel.contentView = backdrop
        panelContent = content

        // The helper reports the logs folder with the settings; nothing is
        // written before it does.
        logsObserver = preferences.$logsDir.compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] path in
                guard let self else { return }
                appLog.use(directory: URL(fileURLWithPath: path, isDirectory: true))
                if !launchLogged {
                    launchLogged = true
                    appLog.record(.appLaunched)
                }
            }
        shortcuts = GlobalShortcuts { [weak self] name, pressed in self?.shortcut(name, pressed: pressed) }
        // Defaults until the settings file is read; they stay if it cannot be.
        applyShortcuts(nil)
        settingsObserver = preferences.$settingsRevision.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                applyShortcuts(preferences.settings)
                labelStatusItem()
                checkSetup()
                updater.schedule(preferences.settings?.checkForUpdates == true)
            }
        updateObserver = updater.$state.receive(on: DispatchQueue.main).sink { [weak self] _ in self?.reflectUpdate() }
        keysObserver = preferences.$apiKeys.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.checkSetup() }
        listeningObserver = presentation.$recordingStarted.compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                showDue()
                // The microphone is open before the helper admits the request,
                // and the menu bar says so as the panel and the indicator do.
                if presentation.stage == .awaitingAdmission {
                    statusItem.button?.image = StatusIcon.ring(recording: true, fill: ringFill, accessibilityDescription: Preferences.appName)
                }
            }
        // The menu bar ring's bars follow the voice, as the indicator's do.
        levelObserver = presentation.$levels.receive(on: DispatchQueue.main).sink { [weak self] levels in
            guard let self, presentation.stage == .recording,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            statusItem.button?.image = StatusIcon.ring(recording: true, levels: levels, fill: ringFill,
                                                       accessibilityDescription: Preferences.appName)
        }
        copyObserver = presentation.$copied.receive(on: DispatchQueue.main).sink { [weak self] copied in
            guard let self, copied else { return }
            // Every full-transcript copy: Copy all, its chord, or Select All then Copy.
            appLog.record(.reviewCopied)
            copiedInPanel()
        }
        // In the panel the surface keeps its own height, pinned to the top
        // edge, and the panel follows it. Key-value observing the controller's
        // preferredContentSize reports nothing on macOS 26 and later.
        surface.view.postsFrameChangedNotifications = true
        sizeObserver = NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: surface.view)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.fitPanel(placing: false) }
        preferences.loadSettings()
    }

    /// Registers the settings file's shortcuts, or the default for any that is
    /// missing or invalid (or when the file does not load). Settings shows a
    /// chord another app holds.
    private func applyShortcuts(_ settings: StoredSettings?) {
        guard let shortcuts,
              let record = settings.flatMap({ Shortcut($0.recordShortcut) }) ?? Shortcut(Shortcut.defaultRecord),
              let cancel = settings.flatMap({ Shortcut($0.cancelShortcut) }) ?? Shortcut(Shortcut.defaultCancel)
        else { return }
        let paste = settings?.pasteShortcut.flatMap(Shortcut.init)
        let failed = shortcuts.register(record: record, cancel: cancel, paste: paste)
        registered = PanelShortcuts(record: record.display, cancel: cancel.display)
        pasteDisplay = paste?.display
        if panelShown { surface.rootView = surface.rootView.inPanel(registered) }
        // Review's Copy all and Dismiss: the same view in the popover and panel.
        surface.rootView = surface.rootView.reviewing(ReviewShortcuts(settings))
        logRegistration(record: record, cancel: cancel, paste: paste, failed: failed)
        preferences.report(shortcutIssue: failed.isEmpty ? nil
            : failed.map(\.display).joined(separator: " and ")
                + (failed.count == 1 ? " is" : " are") + " in use by another app")
    }

    /// Which shortcut failed, never its chord or the OS status.
    private func logRegistration(record: Shortcut, cancel: Shortcut, paste: Shortcut?, failed: [Shortcut]) {
        // The launch-time default registration runs before the logs folder is
        // known; the one after the settings read (which follows it) is logged.
        guard launchLogged else { return }
        let which = failed.map { $0 == record ? "record" : $0 == cancel ? "cancel" : "paste" }
        let key = [record.display, cancel.display, paste?.display ?? ""] + which
        guard key != loggedRegistration else { return }
        loggedRegistration = key
        for stage in which { appLog.record(.shortcutRegistrationFailed, AppLogFields(stage: stage)) }
        appLog.record(.shortcutsRegistered, AppLogFields(count: (paste == nil ? 2 : 3) - which.count))
    }

    private func shortcut(_ name: ShortcutName, pressed: Bool) {
        let stage = presentation.stage
        switch name {
        case .cancel:
            if pressed, stage.active { dictation.cancel() }
        case .record, .paste:
            let phase: ShortcutGesture.Phase
            switch stage {
            case .ready, .cancelled, .noSpeech, .delivered: phase = .idle
            case .awaitingAdmission: phase = .preparing
            case .recording: phase = .recording
            default: phase = .other // Transcribing, review or an issue: never lose text.
            }
            let now = ProcessInfo.processInfo.systemUptime
            let action: ShortcutGesture.Action
            if name == .paste {
                action = pressed ? pasteGesture.press(at: now, phase: phase) : pasteGesture.release(at: now, phase: phase)
            } else {
                action = pressed ? gesture.press(at: now, phase: phase) : gesture.release(at: now, phase: phase)
            }
            switch action {
            case .start: startFromShortcut(intoApp: name == .paste)
            case .stop: dictation.stop()
            case .cancel: dictation.cancel()
            case .nothing: break
            }
        }
    }

    /// Setup follows the settings and keys. A Mac with no settings file at all
    /// is a first launch: the popover opens by itself, once, so there is
    /// something to see besides a new menu-bar icon.
    private func checkSetup() {
        let first = !settingsRead
        settingsRead = true
        setup.check(configured: preferences.configured)
        guard first, setup.step == .provider, !preferences.settingsExist else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !popover.isShown, !panelShown, presentation.stage == .ready else { return }
            showPopoverForKeyboard()
        }
    }

    /// The Record button's path, shown in the panel or the compact indicator
    /// instead of the popover. Into the app: the text field focused now is the
    /// only place the text may go, and only if it still has focus when the
    /// text arrives.
    private func startFromShortcut(intoApp: Bool = false) {
        // Before a provider is set up or the microphone answered, the shortcut
        // opens setup where it can be finished, not an error.
        if setup.step == .provider || (setup.step == .microphone && setup.microphone != .allowed) {
            showPopoverForKeyboard()
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front?.processIdentifier == NSRunningApplication.current.processIdentifier ? nil : front
        // The panel covers the microphone prompt's case; never reopen the popover.
        microphonePromptExpected = false
        preferences.close()
        delivery = nil
        panelHints = nil
        (panelDue, indicatorDue) = (false, nil)
        compact = false
        indicatorCaret = nil
        let style = preferences.settings?.indicator(intoApp: intoApp) ?? .panel
        var destination: String?
        if intoApp {
            let target = AutoPaste.focusedTextField()
            if case .failure(let refusal) = target, refusal != .noTextField {
                // Nothing is recorded: no permission yet, or a password field.
                appLog.record(.pasteSkipped, AppLogFields(stage: refusal.rawValue))
                if refusal == .accessibility { AutoPaste.requestTrust() }
                showPanel()
                presentation.show(issue: refusal == .accessibility ? .accessibilityPermission : .secureInput)
                return
            }
            let delivery = AppDelivery(target)
            self.delivery = delivery
            let live = preferences.settings.map { $0.useStreaming && $0.provider != "openrouter" } ?? false
            destination = delivery.appName.map { live ? "Types into \($0) as you speak." : "Pastes into \($0) when done." }
                ?? "No text field has focus, so this opens for review."
            if case .success(let field) = target, preferences.settings?.placesAtCursor(intoApp: intoApp) == true {
                indicatorCaret = AutoPaste.caretRect(field)
            }
        }
        // Also for the indicator, which a click on Ovo turns into the panel.
        if let registered {
            let display = intoApp ? (pasteDisplay ?? registered.record) : registered.record
            panelHints = PanelShortcuts(record: display, cancel: registered.cancel, destination: destination)
        }
        if style == .panel {
            indicator.hide()
            panelDue = true
        } else {
            // Nothing to click and nothing takes the keyboard: the app keeps both.
            hidePanel(returnFocus: false)
            if popover.isShown { popover.close() }
            hideGeneration += 1
            compact = true
            if style != .off { indicatorDue = style }
        }
        // The microphone opens first and the panel or the indicator follows it,
        // so drawing never delays the first words, and what shows arrives
        // already recording. A microphone slow to open, or a request already
        // under way, shows it anyway.
        // The app the shortcut was pressed in may have its own mode. Only its
        // bundle identifier is read, which needs no permission.
        dictation.record(source: .shortcut, delivery: delivery, app: previousApp?.bundleIdentifier)
        showDue()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.showDue(waiting: false) }
    }

    /// Shows the panel or the indicator a shortcut asked for once there is
    /// something to show: the open microphone, or whatever the request came to
    /// instead.
    private func showDue(waiting: Bool = true) {
        guard panelDue || indicatorDue != nil else { return }
        let stage = presentation.stage
        if waiting, stage == .awaitingAdmission, presentation.recordingStarted == nil { return }
        let pending = indicatorDue
        (panelDue, indicatorDue) = (false, nil)
        // Ready: the request ended before it showed anything.
        guard stage != .ready else { return }
        if let pending {
            // Review and issues are not the indicator's; `followPanel` opens the panel.
            if IndicatorContent(stage: stage, destination: nil) != nil { showIndicator(pending) }
            return
        }
        showPanel()
        followPanel()
    }

    /// The panel's backdrop and the view in it that hosts the surface. OuviView
    /// paints no background; the panel supplies the system's, as the popover
    /// does: Liquid Glass where macOS has it, the popover material before.
    private static func panelBackdrop() -> (backdrop: NSView, content: NSView) {
        let radius: CGFloat = 22
        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = radius
        content.layer?.cornerCurve = .continuous
        content.layer?.masksToBounds = true
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = radius
            glass.contentView = content
            return (glass, content)
        }
        #endif
        let material = NSVisualEffectView()
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        // The mask shapes the material and, with it, the window's shadow; a
        // layer's corner radius alone leaves the shadow's corners square.
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        material.maskImage = mask
        content.frame = material.bounds
        content.autoresizingMask = [.width, .height]
        material.addSubview(content)
        return (material, content)
    }

    private func showPanel() {
        hideGeneration += 1
        setup.disappeared() // The meter's microphone closes before a recording opens it.
        if popover.isShown { popover.close() }
        guard !panelShown, let content = panelContent else {
            surface.rootView = surface.rootView.inPanel(panelHints ?? registered)
            panel.alphaValue = 1 // A fade out was under way.
            panel.orderFrontRegardless()
            return
        }
        // Detach from the popover before attaching here: one live surface,
        // so the review editor and its presentation binding stay single.
        popover.contentViewController = nil
        surface.view.removeFromSuperview()
        // Pinned to the top edge at its own height: the surface takes a new
        // size at once and the panel's bottom edge then uncovers or covers it.
        surface.view.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(surface.view)
        NSLayoutConstraint.activate([
            surface.view.topAnchor.constraint(equalTo: content.topAnchor),
            surface.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            surface.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        ])
        panelShown = true
        surface.rootView = surface.rootView.inPanel(panelHints ?? registered)
        fitPanel(placing: true)
        appLog.record(.panelShown)
        // Fades in, and settles a few points down into place unless Reduce Motion is on.
        let frame = panel.frame
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.alphaValue = 0
        if !still { panel.setFrame(frame.offsetBy(dx: 0, dy: 8), display: false) }
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            if !still { panel.animator().setFrame(frame, display: true) }
        }
    }

    /// Fades the panel out and then hides it. A newer show or hide wins.
    private func fadePanel(then finish: @escaping () -> Void = {}) {
        guard panelShown else { return }
        hideGeneration += 1
        let generation = hideGeneration
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self, hideGeneration == generation, panelShown else { return }
            hidePanel()
            finish()
        }
    }

    /// The menu bar ring's recording fill in the saved theme.
    private var ringFill: NSColor? { Theme(preferences.settings?.appTheme ?? .classic).recordingRing }

    /// Where the settings put it: beside the text cursor when that is turned
    /// on and the app reported it; otherwise on the screen with the pointer,
    /// under the menu bar unless moved to a side or corner.
    private func showIndicator(_ style: IndicatorStyle) {
        let settings = preferences.settings
        let size = settings?.ovoScale ?? .medium
        if let caret = indicatorCaret, let primary = NSScreen.screens.first {
            let rect = IndicatorPlacement.flipped(caret, primaryHeight: primary.frame.height)
            if let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: rect.midX, y: rect.midY)) }) {
                let room = switch style {
                case .ovo: CGSize(width: size.points, height: size.points)
                case .orb: CGSize(width: IndicatorPlacement.height, height: IndicatorPlacement.height)
                default: CGSize(width: IndicatorPlacement.pillWidth, height: IndicatorPlacement.height)
                }
                indicator.show(style, ovo: settings?.ovoEgg ?? .classic, size: size, theme: settings?.appTheme ?? .classic,
                               at: .caret(rect, size: room, canvas: IndicatorPlacement.canvas(for: style, size: size),
                                          visible: IndicatorPanel.visibleFrame(of: screen)))
                return
            }
        }
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        else { return }
        var position = settings.flatMap { IndicatorPosition(rawValue: $0.indicatorPosition) } ?? .top
        var offset = settings?.indicatorOffset
        if let dropped { (position, offset) = (.custom, dropped) }
        // Only Ovo can be dragged, so only Ovo goes where it was dropped.
        indicator.show(style, ovo: settings?.ovoEgg ?? .classic, size: size, theme: settings?.appTheme ?? .classic,
                       at: .at(position, canvas: IndicatorPlacement.canvas(for: style, size: size),
                               visible: IndicatorPanel.visibleFrame(of: screen), offset: style == .ovo ? offset : nil))
    }

    /// Saves where Ovo was dropped, as the Custom position. Not while a
    /// request is under way or may be retried, since every helper run checks
    /// the settings it started with; nor over unsaved edits in Settings.
    private func saveDropped() {
        guard let dropped, !presentation.stage.active, !presentation.canRetry, !preferences.showingSettings,
              !preferences.saving, var values = preferences.settings else { return }
        self.dropped = nil
        values.indicatorPosition = IndicatorPosition.custom.rawValue
        values.indicatorOffset = dropped
        preferences.save(values)
    }

    /// Ovo was clicked: the same request carries on in the full panel, with
    /// its Stop and Cancel buttons. While it works the panel takes neither
    /// the keyboard nor focus, so an into-app request still goes to its field.
    private func expandIndicator() {
        guard compact else { return }
        compact = false
        indicator.hide()
        showPanel()
        followPanel()
    }

    /// Follows the newest stage, in the compact indicator or the panel. Active
    /// work never takes the keyboard; review and issues do, in the panel,
    /// without activating Ouvi.
    private func followPanel() {
        let stage = presentation.stage
        if compact {
            switch stage {
            case .awaitingAdmission, .recording, .transcribing, .cleaning, .delivered:
                return // Delivered is acknowledged into Ready by `reflect`.
            case .cancelled, .noSpeech:
                hideGeneration += 1
                let generation = hideGeneration
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { [weak self] in
                    guard let self, hideGeneration == generation, presentation.stage == stage else { return }
                    compact = false
                    indicator.hide()
                }
                return
            case .ready:
                compact = false
                indicator.hide()
                return
            case .fallback, .issue:
                // Review and issues need buttons and the keyboard.
                compact = false
                indicator.hide()
                showPanel()
            }
        }
        guard panelShown else { return }
        switch stage {
        case .awaitingAdmission, .recording, .transcribing, .cleaning, .delivered:
            panel.orderFrontRegardless()
        case .fallback, .issue:
            panel.makeKeyAndOrderFront(nil)
        case .cancelled, .noSpeech:
            panel.orderFrontRegardless()
            hideGeneration += 1
            let generation = hideGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, hideGeneration == generation, presentation.stage == stage else { return }
                fadePanel()
            }
        case .ready:
            hidePanel()
        }
    }

    /// Copy all succeeded in the panel: the text is on this Mac's clipboard, so
    /// give the keys back at once, show Copied for a moment, then fade out and
    /// discard the review.
    private func copiedInPanel() {
        guard panelShown, presentation.stage == .fallback, presentation.copied, !presentation.saveFailed else { return }
        // Ordering the panel out is what returns the keys to the user's app, so
        // a paste straight after Copy lands there. Ordered back in the same
        // turn, it stays on screen without them.
        if panel.isKeyWindow {
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        hideGeneration += 1
        let generation = hideGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, hideGeneration == generation, presentation.stage == .fallback, presentation.copied else { return }
            fadePanel { [weak self] in self?.presentation.reset() }
        }
    }

    private func hidePanel(returnFocus: Bool = true) {
        guard panelShown else { return }
        let wasKey = panel.isKeyWindow
        panelShown = false
        appLog.record(.panelHidden)
        hideGeneration += 1
        panel.orderOut(nil)
        panel.alphaValue = 1
        surface.view.removeFromSuperview() // Its constraints to the panel go with it.
        surface.view.translatesAutoresizingMaskIntoConstraints = true
        surface.rootView = surface.rootView.inPanel(nil)
        popover.contentViewController = surface
        let previous = previousApp
        previousApp = nil
        // Only after the panel took the keyboard, and only back to the app the
        // shortcut was pressed in, if it lost them. Never any other app.
        guard returnFocus, wasKey, let previous, !previous.isTerminated,
              NSApp.isActive || NSWorkspace.shared.frontmostApplication?.processIdentifier != previous.processIdentifier
        else { return }
        if #available(macOS 14, *) {
            NSApp.yieldActivation(to: previous)
            previous.activate()
        } else {
            previous.activate(options: [])
        }
    }

    /// Sized by the surface, like the popover; placed near the top centre of
    /// the screen with the pointer, and kept there by its top edge. A change of
    /// size slides the bottom edge unless Reduce Motion is on.
    private func fitPanel(placing: Bool) {
        guard panelShown else { return }
        let size = surface.view.fittingSize
        guard size.width >= 1, size.height >= 1 else { return }
        // Pages that differ by a fraction of a point are not worth a move.
        guard placing || abs(size.width - panelSize.width) >= 1 || abs(size.height - panelSize.height) >= 1
        else { return }
        if placing {
            let mouse = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
            else { return }
            let visible = screen.visibleFrame
            panelAnchor = NSPoint(x: visible.midX - size.width / 2, y: visible.maxY - 12)
        }
        panelSize = size
        let frame = NSRect(x: panelAnchor.x, y: panelAnchor.y - size.height, width: size.width, height: size.height)
        guard !placing, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(frame, display: true)
            panel.invalidateShadow()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            panel.animator().setFrame(frame, display: true)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in self?.panel.invalidateShadow() }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Updates through Homebrew

    /// The ring's dot, the tooltip and the popover's offer follow the updater.
    private func reflectUpdate() {
        labelStatusItem()
        surface.rootView = surface.rootView.offeringUpdate(updater.latest)
        var installing = false
        if case .installing = updater.state { installing = true }
        guard [.ready, .cancelled, .noSpeech].contains(presentation.stage) else { return }
        statusItem.button?.image = StatusIcon.ring(recording: false, badge: updater.latest != nil,
                                                   accessibilityDescription: Preferences.appName)
        pulseStatusItem(installing)
    }

    @objc private func checkForUpdates() {
        Task {
            await updater.check()
            switch updater.state {
            case .available: installUpdate()
            case .upToDate(let version):
                alert("ouvi is up to date", "You have version \(version). ouvi’s Homebrew tap has nothing newer.")
            case .notHomebrew:
                alert("ouvi updates through Homebrew",
                      "This copy of ouvi wasn’t installed with “brew install --cask mattjmcnaughton/tap/ouvi”, so ouvi can’t update it. If you built it from source, update with “git pull && just build && just install”.")
            case .failed(let message): alert("Couldn’t check for updates", message)
            default: break
            }
        }
    }

    /// Asks first, then runs the cask upgrade and reopens the new copy.
    @objc private func installUpdate() {
        guard case .available(let current, let latest) = updater.state else { return }
        guard !presentation.stage.active, presentation.stage != .fallback else {
            return alert("Finish dictating first", "ouvi reopens to finish the update, which would end this dictation.")
        }
        let confirm = NSAlert()
        confirm.messageText = "Install ouvi \(latest)?"
        confirm.informativeText = "You have \(current). ouvi runs “brew upgrade --cask mattjmcnaughton/tap/ouvi”, then reopens. macOS may ask again for microphone access, and for Accessibility if you dictate into apps."
        confirm.addButton(withTitle: "Install")
        confirm.addButton(withTitle: "Later")
        NSApp.activate(ignoringOtherApps: true)
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        Task {
            if await updater.install() { return relaunch() }
            guard case .failed(let message) = updater.state else { return }
            let failure = NSAlert()
            failure.messageText = "Couldn’t install ouvi \(latest)"
            failure.informativeText = message
            failure.addButton(withTitle: "OK")
            if preferences.logsDir != nil { failure.addButton(withTitle: "Show update.log") }
            NSApp.activate(ignoringOtherApps: true)
            if failure.runModal() == .alertSecondButtonReturn, let logs = preferences.logsDir {
                Self.revealInFinder((logs as NSString).appendingPathComponent("update.log"))
            }
        }
    }

    /// Opens the new copy once this one has quit: two copies would fight
    /// over the shortcuts and the menu bar.
    private func relaunch() {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$2\"",
                            "ouvi-relaunch", String(getpid()), Bundle.main.bundlePath]
        try? waiter.run()
        NSApp.terminate(nil)
    }

    private func alert(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        if !synthetic { dictation.cancel() }
        appLog.record(.appTerminated)
        appLog.flush()
    }
}

/// Simulation stays outside the production-facing popover. Only its Copy button
/// writes to the clipboard; these controls never deliver a synthetic result.
@MainActor
private struct DemoControls: View {
    @ObservedObject var presentation: Presentation
    let showPopover: () -> Void
    @State private var demoMode = EditorMode.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Synthetic demo", systemImage: "flask").font(.headline)
            Text("No microphone, inference, global shortcut, or automatic paste. All results are synthetic. Only explicit Copy in the popover writes to this Mac’s clipboard.")
                .font(.system(size: 13)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Right-click the menu-bar microphone to reopen these controls.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Editor mode", selection: $demoMode) {
                Text("Standard").tag(EditorMode.standard)
                Text("Bounded Vim").tag(EditorMode.vim)
            }
            .accessibilityIdentifier("synthetic-editor-mode")
            Button("Show menu-bar surface", action: showPopover)
            HStack {
                Button("Simulate recording") { presentation.begin(editorMode: demoMode); showPopover() }
                    .disabled(presentation.stage == .recording || presentation.stage == .transcribing)
                Button("Simulate release") { presentation.release(); showPopover() }
                    .disabled(presentation.stage != .recording)
            }
            Button("Simulate result") {
                if let id = presentation.requestID {
                    presentation.complete(requestID: id, text: Presentation.fixture)
                    showPopover()
                }
            }.disabled(presentation.stage != .transcribing)
            HStack {
                Menu("Preview error") {
                    ForEach(DemoIssue.allCases, id: \.self) { issue in
                        Button(issue.title) { presentation.show(issue: issue); showPopover() }
                    }
                }
                Button("Reset") { presentation.reset(); showPopover() }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
            Text("No app-maintained transcript history. Local clipboard managers may retain copied text.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(20).frame(width: 380)
        .onExitCommand {
            if presentation.stage == .recording || presentation.stage == .transcribing { presentation.cancel() }
        }
    }
}

@main
struct Shell {
    @MainActor static func main() {
        // `just uninstall` runs the app's executable with this flag: only the app
        // itself can remove its login item. Exits without showing anything.
        if CommandLine.arguments.contains("--unregister-login-item") {
            try? SMAppService.mainApp.unregister()
            exit([.enabled, .requiresApproval].contains(SMAppService.mainApp.status) ? 1 : 0)
        }
        let app = NSApplication.shared
        let delegate = ShellDelegate()
        app.delegate = delegate
        app.run()
        withExtendedLifetime(delegate) {}
    }
}
