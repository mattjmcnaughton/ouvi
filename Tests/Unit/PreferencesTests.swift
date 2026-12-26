import SwiftUI
import XCTest

/// A scripted paired helper: records every command and answers from a table.
private final class ScriptedHelper: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var calls: [[String]] = []
    private(set) var inputs: [String] = []
    var shown = #"{"path":"/x/config.json","exists":false,"settings":null}"#
    var set = HelperExit(status: 0, error: nil)
    var key = HelperExit(status: 0, error: nil)

    var commands: [String] { lock.lock(); defer { lock.unlock() }; return calls.map { $0.prefix(2).joined(separator: " ") } }

    var run: HelperRun {
        { [self] arguments, input, line in
            lock.withLock {
                calls.append(arguments)
                if let input { inputs.append(String(decoding: input, as: UTF8.self)) }
            }
            switch Array(arguments.prefix(2)) {
            case ["settings", "show"]: line(shown); return HelperExit(status: 0, error: nil)
            case ["settings", "set"]: return set
            case ["key", "set"], ["key", "remove"], ["key", "none"]: return key
            default: return HelperExit(status: 2, error: "unexpected")
            }
        }
    }
}

@MainActor
final class PreferencesTests: XCTestCase {
    private func settle(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(condition(), file: file, line: line)
    }

    func testSaveSendsEverySettingOnStdinAndReportsFailures() async {
        let helper = ScriptedHelper()
        let preferences = Preferences(run: helper.run)
        preferences.openSettings()
        await settle { preferences.settingsRevision > 0 }
        preferences.save(StoredSettings(modelId: nil, editorMode: "vim", vocabulary: ["Ouvi", "日本語"]))
        await settle { preferences.saved }
        let object = try? JSONSerialization.jsonObject(with: Data(helper.inputs[0].utf8)) as? [String: Any]
        // No model_id: the helper keeps the file's and rejects local configurations.
        XCTAssertEqual(object.map { Set($0.keys) }, ["editor_mode", "network_isolation", "vocabulary",
                                                     "record_shortcut", "cancel_shortcut",
                                                     "copy_shortcut", "dismiss_shortcut", "transcription_mode",
                                                     "provider", "base_url", "external_model", "send_vocabulary",
                                                     "use_streaming", "postprocess", "cleanup_provider", "cleanup_base_url",
                                                     "cleanup_model", "post_processing_instructions", "mode", "mode_apps", "save_transcripts", "transcripts_dir", "paste_shortcut",
                                                     "play_sounds", "track_usage", "show_costs",
                                                     "indicator_style", "indicator_position", "indicator_for_record",
                                                     "indicator_offset", "indicator_at_cursor", "ovo_style", "ovo_size", "theme",
                                                     "check_for_updates"])
        XCTAssertEqual(object?["play_sounds"] as? Bool, true, "sounds are on unless turned off")
        XCTAssertEqual(object?["mode"] as? String, "default", "no mode is chosen until the user chooses one")
        XCTAssertEqual(object?["track_usage"] as? Bool, false, "the usage log is opt-in")
        XCTAssertEqual(object?["show_costs"] as? Bool, false, "costs are opt-in")
        XCTAssertEqual(object?["indicator_style"] as? String, "pill")
        XCTAssertEqual(object?["indicator_position"] as? String, "top", "under the menu bar unless moved")
        XCTAssertEqual(object?["ovo_style"] as? String, "classic")
        XCTAssertTrue(object?["indicator_offset"] is NSNull, "no custom spot until Ovo is dropped")
        XCTAssertEqual(object?["indicator_at_cursor"] as? Bool, false, "no app is asked where its cursor is unless chosen")
        XCTAssertEqual(object?["ovo_size"] as? String, "medium", "the original size")
        XCTAssertEqual(object?["theme"] as? String, "classic")
        XCTAssertEqual(object?["check_for_updates"] as? Bool, false, "update checks are opt-in")
        XCTAssertEqual(object?["indicator_for_record"] as? Bool, false, "the record shortcut keeps the panel unless chosen")
        XCTAssertEqual(object?["postprocess"] as? Bool, false)
        XCTAssertEqual(object?["save_transcripts"] as? Bool, false)
        XCTAssertTrue(object?["paste_shortcut"] is NSNull, "dictating into apps stays off unless enabled")
        XCTAssertEqual(object?["transcription_mode"] as? String, "external")
        XCTAssertEqual(object?["send_vocabulary"] as? Bool, false, "vocabulary stays local unless enabled")
        XCTAssertEqual(object?["record_shortcut"] as? String, "ctrl+option+space")
        XCTAssertEqual(object?["copy_shortcut"] as? String, "cmd+shift+c")
        XCTAssertEqual(object?["dismiss_shortcut"] as? String, "cmd+shift+d")
        XCTAssertEqual(object?["editor_mode"] as? String, "vim")
        XCTAssertEqual(object?["vocabulary"] as? [String], ["Ouvi", "日本語"])
        XCTAssertFalse(helper.calls.contains { $0.contains("Ouvi") }, "vocabulary never in arguments")
        helper.set = HelperExit(status: 1, error: "config_unloadable: fix or replace /x/config.json")
        preferences.save(StoredSettings(modelId: nil))
        await settle { preferences.saveFailure != nil }
        XCTAssertFalse(preferences.saved)
        XCTAssertEqual(Preferences.explain(preferences.saveFailure!),
                       "The settings file could not be read. Open Settings to replace it.")
        preferences.save(StoredSettings(modelId: nil), replace: true)
        await settle { helper.calls.contains(["settings", "set", "--replace"]) }
    }

    func testSetupSavesTheSettingsThenTheKeyAndStopsIfTheyFail() async {
        let helper = ScriptedHelper()
        let preferences = Preferences(run: helper.run)
        XCTAssertFalse(preferences.configured)
        let done = await preferences.setUp(StoredSettings(modelId: nil, provider: "openrouter"), key: "sk-synthetic")
        XCTAssertTrue(done)
        // The helper binds a key to the saved provider and address, so the file comes first.
        XCTAssertEqual(helper.commands, ["settings set", "settings show", "key set", "settings show"])
        XCTAssertEqual(Array(helper.calls[2].prefix(3)), ["key", "set", "openrouter"])
        XCTAssertEqual(helper.inputs.last, "sk-synthetic\n")
        XCTAssertFalse(helper.calls.contains { $0.contains("sk-synthetic") }, "the key is never an argument")
        XCTAssertFalse(preferences.saving || preferences.changingKey)

        let keyless = await preferences.setUp(StoredSettings(modelId: nil, provider: "custom"), key: nil)
        XCTAssertTrue(keyless)
        XCTAssertEqual(helper.commands.filter { $0 == "key set" }.count, 1)

        helper.set = HelperExit(status: 2, error: "config_invalid: model")
        let refused = await preferences.setUp(StoredSettings(modelId: nil), key: "sk-synthetic")
        XCTAssertFalse(refused)
        XCTAssertEqual(preferences.saveFailure, "config_invalid: model")
        XCTAssertEqual(helper.commands.filter { $0 == "key set" }.count, 1, "no key is saved for settings that were refused")
        XCTAssertFalse(preferences.saving || preferences.changingKey)

        helper.set = HelperExit(status: 0, error: nil)
        helper.key = HelperExit(status: 1, error: "api_key_invalid")
        let badKey = await preferences.setUp(StoredSettings(modelId: nil), key: "not a key")
        XCTAssertFalse(badKey)
        XCTAssertEqual(preferences.keyFailure, "api_key_invalid")
    }

    func testConfiguredNeedsASavedKeyExceptForCustom() async {
        let helper = ScriptedHelper()
        let preferences = Preferences(run: helper.run)
        for (provider, key, expected) in [("openai", false, false), ("openai", true, true), ("custom", false, true)] {
            helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"transcription_mode":"external","provider":"\#(provider)"},"api_keys":{"\#(provider)":\#(key)}}"#
            let revision = preferences.settingsRevision
            preferences.loadSettings()
            await settle { preferences.settingsRevision > revision }
            XCTAssertEqual(preferences.configured, expected, "\(provider), key saved: \(key)")
        }
    }

    func testSettingsShowDecodesShortcutsAndDefaultsThemWhenAbsent() async {
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"record_shortcut":"cmd+shift+space","cancel_shortcut":"cmd+shift+escape"}}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        XCTAssertEqual(preferences.settings?.recordShortcut, "cmd+shift+space")
        XCTAssertEqual(preferences.settings?.cancelShortcut, "cmd+shift+escape")
        // Only the offline settings read ran.
        XCTAssertEqual(helper.commands, ["settings show"])
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[]}}"#
        let revision = preferences.settingsRevision
        preferences.loadSettings()
        await settle { preferences.settingsRevision > revision }
        XCTAssertEqual(preferences.settings?.recordShortcut, Shortcut.defaultRecord)
        XCTAssertEqual(preferences.settings?.cancelShortcut, Shortcut.defaultCancel)
        XCTAssertEqual(preferences.settings?.copyShortcut, Shortcut.defaultCopy)
        XCTAssertEqual(preferences.settings?.dismissShortcut, Shortcut.defaultDismiss)
    }

    func testSettingsShowDecodesReviewShortcutsAndTheLogsFolder() async {
        let helper = ScriptedHelper()
        XCTAssertNil(Preferences(run: helper.run).logsDir)
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"record_shortcut":"ctrl+option+space","cancel_shortcut":"ctrl+option+escape","copy_shortcut":"option+return","dismiss_shortcut":"ctrl+f5"},"logs_dir":"/x/state/ouvi/logs"}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        XCTAssertEqual(preferences.settings?.copyShortcut, "option+return")
        XCTAssertEqual(preferences.settings?.dismissShortcut, "ctrl+f5")
        XCTAssertEqual(preferences.logsDir, "/x/state/ouvi/logs")
        // A settings file that does not load still reports where logs go.
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":null,"logs_dir":"/y/logs"}"#
        let revision = preferences.settingsRevision
        preferences.loadSettings()
        await settle { preferences.settingsRevision > revision }
        XCTAssertNil(preferences.settings)
        XCTAssertEqual(preferences.logsDir, "/y/logs")
    }

    func testSettingsWriteAllFourShortcutsAsFlatKeys() async throws {
        let helper = ScriptedHelper()
        let preferences = Preferences(run: helper.run)
        preferences.save(StoredSettings(modelId: nil, copyShortcut: "option+return", dismissShortcut: "ctrl+f5"))
        await settle { !helper.inputs.isEmpty }
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(helper.inputs[0].utf8)) as? [String: Any])
        XCTAssertEqual(sent["copy_shortcut"] as? String, "option+return")
        XCTAssertEqual(sent["dismiss_shortcut"] as? String, "ctrl+f5")
        XCTAssertEqual(sent["record_shortcut"] as? String, Shortcut.defaultRecord)
    }

    func testExternalSettingsRoundTripAndClearTheCustomAddress() async throws {
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":["Ouvi"],"transcription_mode":"external","provider":"custom","base_url":"http://127.0.0.1:8000/v1","external_model":"whisper-1","send_vocabulary":true},"api_keys":{"openai":false,"openrouter":true,"custom":false},"presets":{"openai":{"base_url":"https://api.openai.com/v1","model":"gpt-transcribe"},"openrouter":{"base_url":"https://openrouter.ai/api/v1","model":"openai/whisper-large-v3-turbo","models":[{"id":"openai/whisper-large-v3-turbo","name":"Whisper large-v3 turbo","vocabulary":"some_providers"},{"id":"microsoft/mai-transcribe-2.5","name":"MAI-Transcribe 2.5","vocabulary":"ignored"}]}}}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        let loaded = try XCTUnwrap(preferences.settings)
        XCTAssertNil(loaded.modelId)
        XCTAssertTrue(loaded.external)
        XCTAssertEqual(loaded.baseUrl, "http://127.0.0.1:8000/v1")
        XCTAssertEqual(loaded.externalModel, "whisper-1")
        XCTAssertTrue(loaded.sendVocabulary)
        XCTAssertEqual(preferences.apiKeys, ["openai": false, "openrouter": true, "custom": false])
        XCTAssertEqual(preferences.presets["openrouter"]?.model, "openai/whisper-large-v3-turbo")
        XCTAssertEqual(preferences.presets["openrouter"]?.models.last,
                       PresetModel(id: "microsoft/mai-transcribe-2.5", name: "MAI-Transcribe 2.5", vocabulary: "ignored"))
        XCTAssertEqual(preferences.presets["openai"]?.models, [], "a helper without suggestions still loads")
        // Moving to a preset clears the previous provider's address.
        var preset = loaded
        preset.provider = "openrouter"
        preset.baseUrl = nil
        preset.externalModel = nil
        preferences.save(preset)
        await settle { !helper.inputs.isEmpty }
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(helper.inputs[0].utf8)) as? [String: Any])
        XCTAssertTrue(sent["base_url"] is NSNull)
        XCTAssertTrue(sent["external_model"] is NSNull)
        XCTAssertNil(sent["model_id"])
        XCTAssertEqual(sent["transcription_mode"] as? String, "external")
        XCTAssertEqual(sent["send_vocabulary"] as? Bool, true)
    }

    func testStreamingAndPostProcessingTurnEachOtherOff() {
        var draft = SettingsView.Draft(StoredSettings(modelId: nil, transcriptionMode: "external"))
        draft.mode = "message"
        draft.postprocess = true
        draft.useStreaming = true
        XCTAssertEqual([draft.stored.useStreaming, draft.stored.postprocess], [true, false])
        XCTAssertFalse(draft.stored.usesModes, "modes need post-processing, so streaming leaves them unused")
        XCTAssertEqual(draft.stored.mode, "message", "the selection is kept for when post-processing is back")
        draft.postprocess = true
        XCTAssertEqual([draft.stored.useStreaming, draft.stored.postprocess], [false, true])
        XCTAssertTrue(draft.stored.usesModes)
        // Turning either off leaves the other as it was.
        draft.useStreaming = false
        XCTAssertTrue(draft.postprocess)
        draft.postprocess = false
        XCTAssertFalse(draft.useStreaming)

        // A file from before the rule has both on: streaming stays, and only the switch changes.
        var both = StoredSettings(modelId: nil, transcriptionMode: "external")
        both.useStreaming = true
        both.postprocess = true
        both.mode = "message"
        both.cleanupModel = "fixture/model"
        var expected = both
        expected.postprocess = false
        XCTAssertEqual(both.exclusive, expected)
        var batch = both
        batch.useStreaming = false
        XCTAssertEqual(batch.exclusive, batch, "post-processing without streaming is untouched")
    }

    func testModelMenuKeepsATypedModelAndSavesTheDefaultAsNoModel() {
        let preset = ProviderPreset(baseUrl: "https://openrouter.ai/api/v1", model: "openai/whisper-large-v3-turbo",
                                    models: [PresetModel(id: "openai/whisper-large-v3-turbo", name: "Whisper large-v3 turbo",
                                                         vocabulary: "some_providers"),
                                             PresetModel(id: "microsoft/mai-transcribe-2.5", name: "MAI-Transcribe 2.5",
                                                         vocabulary: "ignored")])
        func draft(_ model: String?) -> SettingsView.Draft {
            SettingsView.Draft(StoredSettings(modelId: nil, transcriptionMode: "external", provider: "openrouter",
                                              externalModel: model))
        }
        // A model from an existing file that is not suggested stays as typed.
        var typed = draft("acme/whisper-x")
        XCTAssertEqual(typed.modelChoice(preset), SettingsView.Draft.other)
        XCTAssertNil(typed.suggestion(preset))
        XCTAssertEqual(typed.stored.externalModel, "acme/whisper-x")
        // No model is the default; a suggestion by name is that suggestion.
        XCTAssertEqual(draft(nil).suggestion(preset)?.vocabulary, "some_providers")
        XCTAssertEqual(draft("microsoft/mai-transcribe-2.5").suggestion(preset)?.vocabulary, "ignored")
        // Choosing the default writes no model, so the file follows the preset.
        typed.choose(model: "openai/whisper-large-v3-turbo", preset: preset)
        XCTAssertNil(typed.stored.externalModel)
        // Other… needs a name before Save; a suggested name typed there stays Other….
        typed.choose(model: SettingsView.Draft.other, preset: preset)
        XCTAssertFalse(typed.transcriptionReady)
        typed.externalModel = "microsoft/mai-transcribe-2.5"
        XCTAssertTrue(typed.transcriptionReady)
        XCTAssertEqual(typed.modelChoice(preset), SettingsView.Draft.other)
        // Another provider starts from its own default.
        typed.choose(provider: "openai")
        XCTAssertNil(typed.stored.externalModel)
        XCTAssertFalse(typed.otherModel)
    }

    /// A file without `transcription_mode` is not external, so admission refuses it.
    func testSettingsWithoutATranscriptionModeAreNotExternal() async {
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[]}}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        XCTAssertEqual(preferences.settings?.external, false)
        XCTAssertEqual(preferences.settings?.sendVocabulary, false)
    }

    func testAPIKeyTravelsOnStdinNeverInArguments() async {
        let helper = ScriptedHelper()
        let preferences = Preferences(run: helper.run)
        let key = "sk-or-v1-synthetic-not-a-real-key"
        preferences.setKey(key, provider: "openrouter")
        await settle { helper.commands.contains("settings show") }
        XCTAssertEqual(helper.calls.first, ["key", "set", "openrouter"])
        XCTAssertFalse(helper.calls.joined().joined().contains(key))
        XCTAssertEqual(helper.inputs, [key + "\n"])
        XCTAssertNil(preferences.keyFailure)
        helper.key = HelperExit(status: 1, error: "credential_write_failed")
        preferences.removeKey(provider: "openrouter")
        await settle { preferences.keyFailure != nil }
        XCTAssertEqual(helper.calls.last { $0.first == "key" }, ["key", "remove", "openrouter"])
        XCTAssertEqual(preferences.keyFailure, "credential_write_failed")
    }

    /// Settings starts its draft over on each new revision, so a key saved
    /// before External API itself is saved must not make one: that reset the
    /// picker to On this Mac and hid the saved key.
    func testSavingAKeyUpdatesItsStatusWithoutRestartingTheSettingsEditor() async {
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"transcription_mode":"local"},"api_keys":{"openai":false,"openrouter":false,"custom":false}}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        let revision = preferences.settingsRevision
        helper.shown = helper.shown.replacingOccurrences(of: #""openrouter":false"#, with: #""openrouter":true"#)
        preferences.setKey("sk-or-v1-synthetic-not-a-real-key", provider: "openrouter")
        await settle { preferences.apiKeys["openrouter"] == true }
        XCTAssertFalse(preferences.changingKey)
        XCTAssertEqual(preferences.settingsRevision, revision)
        XCTAssertEqual(preferences.settings?.external, false)
    }

    /// No key is a choice for the saved Custom address, checked against the
    /// settings it was made for, and its status comes back from the helper.
    func testNoKeyIsChosenForTheSavedCustomAddress() async throws {
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/x/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"transcription_mode":"external","provider":"custom","base_url":"http://localhost:8000/v1","external_model":"whisper-1","send_vocabulary":false,"postprocess":true,"cleanup_provider":"custom","cleanup_base_url":"https://chat.example/v1","cleanup_model":"edit"},"api_keys":{"openai":false,"openrouter":false,"custom":false},"key_status":"required","cleanup_key_status":"saved"}"#
        let preferences = Preferences(run: helper.run)
        preferences.loadSettings()
        await settle { preferences.settings != nil }
        XCTAssertEqual(preferences.keyStatus, "required")
        XCTAssertEqual(preferences.cleanupKeyStatus, "saved")
        helper.shown = helper.shown.replacingOccurrences(of: #""key_status":"required""#, with: #""key_status":"none""#)
        preferences.useNoKey()
        await settle { preferences.keyStatus == "none" }
        XCTAssertEqual(helper.calls.first { $0.first == "key" }, ["key", "none", "custom", "--checked"])
        let fingerprint = try XCTUnwrap(preferences.settings).fingerprint()
        XCTAssertEqual(helper.inputs.last, String(decoding: fingerprint, as: UTF8.self), "only the settings fingerprint")
        XCTAssertEqual(preferences.cleanupKeyStatus, "saved")
    }

    /// A page wider than the popover is centered in it and clipped on both
    /// sides, so every tab's controls must sit inside the surface's padding.
    func testEverySettingsTabFitsTheSurface() async throws {
        _ = NSApplication.shared
        let helper = ScriptedHelper()
        helper.shown = #"{"path":"/Users/someone/.config/ouvi/config.json","exists":true,"settings":{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"transcription_mode":"external","provider":"custom","base_url":"https://transcription.internal.example-corporation.com/api/openai-compatible/v1/very/long/path","external_model":"whisper-large-v3-turbo","postprocess":true,"cleanup_provider":"custom","cleanup_base_url":"https://postprocessing.internal.example-corporation.com/api/openai-compatible/v1","cleanup_model":"some-extremely-long-model-identifier-for-cleanup","mode":"a-mode-with-quite-a-long-name-here","mode_apps":[{"app":"com.tinyspeck.slackmacgap","mode":"message"},{"app":"com.apple.mail","mode":"email"}],"paste_shortcut":"ctrl+option+shift+space","save_transcripts":true,"track_usage":true,"show_costs":true,"indicator_style":"ovo","indicator_for_record":true,"ovo_style":"headphones","theme":"holiday"},"logs_dir":"/Users/someone/.local/state/ouvi/logs","api_keys":{"custom":false}}"#
        let preferences = Preferences(run: helper.run)
        preferences.openSettings()
        await settle { preferences.settings != nil }
        let hosting = NSHostingView(rootView: OuviView(presentation: Presentation(), animateActivity: false,
                                                       preferences: preferences, loginItem: .inert, copy: { _ in true }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: OuviView.settingsWidth, height: 1400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = hosting
        defer { window.close() }
        func controls(in view: NSView) -> [NSControl] {
            (view as? NSControl).map { [$0] } ?? view.subviews.flatMap(controls)
        }
        func render() { hosting.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.2)) }
        render()
        let tabs = try XCTUnwrap(controls(in: hosting).compactMap { $0 as? NSSegmentedControl }.first,
                                 "the tabs fit as segments")
        XCTAssertEqual(tabs.segmentCount, 5)
        let surface = hosting.bounds.insetBy(dx: 19.5, dy: 0)
        for index in 0..<tabs.segmentCount {
            tabs.selectedSegment = index
            tabs.sendAction(tabs.action, to: tabs.target)
            render()
            for control in controls(in: hosting) where !control.isHidden {
                let frame = control.convert(control.alignmentRect(forFrame: control.bounds), to: hosting)
                XCTAssertTrue(frame.minX >= surface.minX && frame.maxX <= surface.maxX,
                              "\(type(of: control)) at \(frame.minX)–\(frame.maxX) leaves the surface in \(tabs.label(forSegment: index) ?? "")")
            }
        }
    }

    func testWithoutAHelperNothingRuns() {
        let preferences = Preferences(run: nil)
        preferences.openSettings()
        preferences.save(StoredSettings(modelId: nil))
        preferences.setKey("sk-synthetic-not-a-real-key", provider: "openai")
        XCTAssertFalse(preferences.hasHelper)
        XCTAssertFalse(preferences.saving)
        XCTAssertFalse(preferences.changingKey)
        XCTAssertEqual(preferences.settingsRevision, 0)
    }
}
