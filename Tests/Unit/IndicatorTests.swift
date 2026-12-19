import SwiftUI
import XCTest

/// The compact recording indicator: what it says, where it sits, and which
/// shortcut dictations use it.
@MainActor
final class IndicatorTests: XCTestCase {
    func testContentNamesTheDestinationAndLeavesReviewAndIssuesToThePanel() {
        for stage in [DemoStage.ready, .fallback, .issue(.externalKey), .issue(.secureInput)] {
            XCTAssertNil(IndicatorContent(stage: stage, destination: "Notes"), "\(stage) is not the indicator's to show")
        }
        let intoApp = IndicatorContent(stage: .recording, destination: "Notes")
        XCTAssertEqual(intoApp?.glyph, .recording)
        XCTAssertNil(intoApp?.label, "the timer stands where the label would")
        XCTAssertEqual(intoApp?.detail, "into Notes")
        XCTAssertEqual(intoApp?.spoken, "Recording into Notes")
        // The record shortcut, or the into-app one with no text field focused.
        XCTAssertEqual(IndicatorContent(stage: .recording, destination: nil)?.detail, "for review")

        XCTAssertEqual(IndicatorContent(stage: .transcribing, destination: "Notes")?.label, "Transcribing…")
        XCTAssertEqual(IndicatorContent(stage: .cleaning, destination: "Notes")?.glyph, .working)
        let done = IndicatorContent(stage: .delivered, destination: "Notes")
        XCTAssertEqual(done?.glyph, .done)
        XCTAssertEqual(done?.label, "Inserted into Notes")
        XCTAssertNil(done?.detail)
        XCTAssertEqual(IndicatorContent(stage: .cancelled, destination: "Notes")?.label, "Cancelled")
        XCTAssertEqual(IndicatorContent(stage: .noSpeech, destination: nil)?.glyph, .symbol("waveform.slash"))
    }

    func testTheIndicatorSaysRecordingOnceTheMicrophoneIsOpen() {
        let presentation = Presentation()
        let id = presentation.reserve(destination: "Notes")
        func content() -> IndicatorContent? {
            IndicatorContent(stage: presentation.stage, destination: presentation.destination,
                             listening: presentation.recordingStarted != nil)
        }
        XCTAssertEqual(content()?.glyph, .starting, "the microphone is not open yet")
        XCTAssertEqual(content()?.label, "Starting…")
        // Open before the helper admits the request: words spoken now are kept.
        presentation.listening(requestID: id)
        XCTAssertEqual(presentation.stage, .awaitingAdmission)
        XCTAssertEqual(content(), IndicatorContent(stage: .recording, destination: "Notes"))
        // Only the wait for admission reads the open microphone.
        XCTAssertEqual(IndicatorContent(stage: .transcribing, destination: "Notes", listening: true)?.glyph, .working)
        XCTAssertNil(IndicatorContent(stage: .ready, destination: nil, listening: true))
    }

    func testTheRecordShortcutKeepsThePanelUnlessTheIndicatorIsChosenForIt() throws {
        var settings = StoredSettings(modelId: nil)
        XCTAssertEqual(settings.indicator(intoApp: true), .pill, "into-app dictation defaults to the pill")
        XCTAssertEqual(settings.indicator(intoApp: false), .panel)
        settings.indicatorStyle = IndicatorStyle.orb.rawValue
        XCTAssertEqual(settings.indicator(intoApp: true), .orb)
        XCTAssertEqual(settings.indicator(intoApp: false), .panel)
        settings.indicatorForRecord = true
        XCTAssertEqual(settings.indicator(intoApp: false), .orb)
        settings.indicatorStyle = IndicatorStyle.off.rawValue
        XCTAssertEqual(settings.indicator(intoApp: false), .off)

        // A settings file written before the indicator existed.
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let old = try decoder.decode(StoredSettings.self, from: Data(
            #"{"editor_mode":"standard","network_isolation":"required","vocabulary":[],"paste_shortcut":"ctrl+option+shift+space"}"#.utf8))
        XCTAssertEqual(old.indicatorStyle, "pill")
        XCTAssertFalse(old.indicatorForRecord)
    }

    func testRingBarsRippleOutwardFromTheNewestLevel() {
        let silent = RingBars.heights(levels: [])
        XCTAssertEqual(silent.count, 5)
        for (bar, idle) in zip(silent, RingBars.profile) { XCTAssertEqual(bar, idle * 0.3, accuracy: 0.0001) }
        // Oldest first, as `Presentation.levels`: the newest drives the middle bar.
        let bars = RingBars.heights(levels: [0.9, 0.9, 0, 0.5, 1])
        XCTAssertEqual(bars[2], 1.0 * 1.15, accuracy: 0.0001)
        XCTAssertEqual(bars[1], 0.68 * (0.3 + 0.85 * 0.5), accuracy: 0.0001)
        XCTAssertEqual(bars[3], 0.54 * (0.3 + 0.85 * 0.5), accuracy: 0.0001)
        XCTAssertEqual(bars[0], 0.30 * 0.3, accuracy: 0.0001, "levels older than three chunks are not shown")
        XCTAssertEqual(bars[4], 0.35 * 0.3, accuracy: 0.0001)
        XCTAssertEqual(RingBars.heights(levels: [7, -3])[2], RingBars.heights(levels: [0])[2],
                       "levels outside the display range are clamped")
    }

    func testOvoLeansTowardTheVoiceCracksWhileWorkingAndHatchesWhenDone() {
        func pose(_ glyph: IndicatorContent.Glyph, level: Float = 0, time: TimeInterval = 1, elapsed: TimeInterval = 0) -> OvoPose {
            OvoPose(glyph: glyph, level: level, time: time, elapsed: elapsed, reduceMotion: false)
        }
        let quiet = pose(.recording, level: 0), loud = pose(.recording, level: 1)
        XCTAssertGreaterThan(loud.tilt, quiet.tilt)
        XCTAssertGreaterThan(loud.mouth, quiet.mouth)
        XCTAssertGreaterThan(loud.stretch.width, 1)
        XCTAssertLessThan(loud.stretch.height, 1)
        XCTAssertEqual(quiet.hearing, 0)
        XCTAssertEqual(loud.hearing, 1)
        XCTAssertEqual(pose(.recording, level: 9), loud, "levels outside the display range are clamped")
        XCTAssertFalse(loud.lidOpen)

        XCTAssertEqual(pose(.working, elapsed: 0).crack, 0)
        XCTAssertEqual(pose(.working, elapsed: 0.7).crack, 0.5, accuracy: 0.0001)
        XCTAssertEqual(pose(.working, elapsed: 5).crack, 1)
        XCTAssertNotEqual(pose(.working, time: 1).tilt, pose(.working, time: 1.1).tilt, "it wobbles while the provider works")

        let done = pose(.done, elapsed: 0.2)
        XCTAssertTrue(done.lidOpen && done.happy)
        XCTAssertEqual(done.lift, 7, accuracy: 0.0001, "the top of the hop")
        XCTAssertEqual(pose(.done, elapsed: 1).lift, 0, accuracy: 0.0001, "and back down")
        XCTAssertEqual(pose(.symbol("xmark")).badge, "xmark")
        XCTAssertTrue(pose(.symbol("xmark")).eyesClosed)
        XCTAssertNil(pose(.done).badge)
    }

    func testOvoHoldsStillUnderReduceMotionAndShowsTheVoiceOnlyInColor() {
        func still(_ glyph: IndicatorContent.Glyph, level: Float = 0, time: TimeInterval = 0.05, elapsed: TimeInterval = 0) -> OvoPose {
            OvoPose(glyph: glyph, level: level, time: time, elapsed: elapsed, reduceMotion: true)
        }
        let quiet = still(.recording, level: 0), loud = still(.recording, level: 1, time: 2.7)
        for pose in [quiet, loud, still(.starting, time: 0.7), still(.working, time: 3.3), still(.done, elapsed: 0.2)] {
            XCTAssertEqual(pose.tilt, 0)
            XCTAssertEqual(pose.stretch, CGSize(width: 1, height: 1))
            XCTAssertEqual(pose.lift, 0)
            XCTAssertEqual(pose.eyeOpen, 1, "no blinking")
        }
        XCTAssertEqual(quiet.mouth, loud.mouth)
        XCTAssertGreaterThan(loud.cheeks, quiet.cheeks)
        XCTAssertGreaterThan(loud.hearing, quiet.hearing)
        XCTAssertEqual(still(.working).crack, 1, "the crack is whole at once instead of running")
        XCTAssertTrue(still(.done).lidOpen)
    }

    func testPlacementPutsTheIndicatorAgainstTheChosenEdgesOfTheVisibleScreen() {
        // A 1440×900 display with a 25-point menu bar and a 70-point Dock on the left.
        let visible = CGRect(x: 70, y: 0, width: 1370, height: 875)
        let (margin, gap) = (IndicatorPlacement.margin, IndicatorPlacement.gap)
        func place(_ position: IndicatorPosition, _ style: IndicatorStyle = .pill) -> IndicatorPlacement {
            .at(position, canvas: IndicatorPlacement.canvas(for: style), visible: visible)
        }
        let top = place(.top)
        XCTAssertEqual(top.frame.size, IndicatorPlacement.canvas)
        XCTAssertEqual(top.frame.midX, 755, "centred on the screen beside the Dock")
        XCTAssertEqual(top.frame.maxY - margin, 875 - gap, "the indicator's own top edge, under the menu bar")
        XCTAssertEqual(top.alignment, .top)

        let corner = place(.bottomRight, .ovo)
        XCTAssertEqual(corner.frame.size, IndicatorPlacement.ovoCanvas, "Ovo's window is only its square")
        XCTAssertEqual(corner.frame.maxX - margin, 1440 - gap)
        XCTAssertEqual(corner.frame.minY + margin, 0 + gap)
        XCTAssertEqual(corner.alignment, .bottomTrailing)

        let side = place(.left)
        XCTAssertEqual(side.frame.minX + margin, 70 + gap, "beside the Dock, not under it")
        XCTAssertEqual(side.frame.midY, 437.5)
        XCTAssertEqual(side.alignment, .leading, "a pill that grows keeps its place against the edge")

        for position in IndicatorPosition.allCases {
            for style in [IndicatorStyle.pill, .ovo] {
                let window = place(position, style).frame.insetBy(dx: margin, dy: margin)
                XCTAssertTrue(visible.insetBy(dx: gap, dy: gap).contains(window), "\(position) \(style) stays on screen")
            }
        }
    }

    func testDeliveredIsShownOnceAndKeepsNothingOfTheTranscript() {
        let model = Presentation()
        let id = model.reserve(destination: "Notes")
        XCTAssertEqual(model.destination, "Notes")
        model.delivered(requestID: id)
        XCTAssertEqual(model.stage, .awaitingAdmission, "nothing is delivered before Stop")
        model.acknowledgeDelivery()
        XCTAssertEqual(model.stage, .awaitingAdmission, "acknowledging never ends an active request")
        XCTAssertTrue(model.admit(requestID: id, editorMode: .standard, modelID: "synthetic-model", provider: "openai"))
        model.release()
        model.delivered(requestID: UUID())
        XCTAssertEqual(model.stage, .transcribing, "another request's delivery changes nothing")
        model.delivered(requestID: id)
        XCTAssertEqual(model.stage, .delivered)
        XCTAssertEqual(model.destination, "Notes")
        XCTAssertNil(model.transcript)
        XCTAssertNil(model.requestID)
        model.complete(requestID: id, text: "Late result")
        XCTAssertEqual(model.stage, .delivered)
        XCTAssertNil(model.transcript, "a result after delivery never opens review")
        // The next dictation may start before the confirmation is acknowledged.
        let next = model.reserve()
        XCTAssertNil(model.destination, "a review request names no app")
        model.acknowledgeDelivery()
        XCTAssertEqual(model.stage, .awaitingAdmission)
        XCTAssertEqual(model.requestID, next)
        model.cancel()
        XCTAssertNil(model.destination)
    }
}
