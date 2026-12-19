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
        XCTAssertEqual(old.indicatorPosition, "top")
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

    func testTopPlacementCentresTheIndicatorUnderTheMenuBar() {
        // A 1440×900 display with a 25-point menu bar and a Dock on the left.
        let visible = CGRect(x: 70, y: 0, width: 1370, height: 875)
        let placed = IndicatorPlacement.top(visible: visible)
        XCTAssertEqual(placed.frame.size, IndicatorPlacement.canvas)
        XCTAssertEqual(placed.frame.midX, 755)
        XCTAssertEqual(placed.alignment, .top)
        // The indicator's own top edge, inside the clear window.
        XCTAssertEqual(placed.frame.maxY - IndicatorPlacement.margin, 875 - IndicatorPlacement.gap)
    }

    /// The indicator's rectangle inside its clear window.
    private func indicator(_ placed: IndicatorPlacement, width: CGFloat) -> CGRect {
        let inner = placed.frame.insetBy(dx: IndicatorPlacement.margin, dy: IndicatorPlacement.margin)
        let x = placed.alignment.horizontal == .leading ? inner.minX : inner.maxX - width
        return CGRect(x: x, y: inner.minY, width: width, height: inner.height)
    }

    func testCursorPlacementNeverCoversTheCursorAndStaysOnScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let orb = IndicatorPlacement.height, pill = IndicatorPlacement.pillWidth

        // Mid-screen: below and to the right of the cursor.
        var caret = CGRect(x: 600, y: 400, width: 1, height: 18)
        var rect = indicator(.caret(caret, width: pill, visible: visible), width: pill)
        XCTAssertEqual(rect.minX, 609)
        XCTAssertEqual(rect.maxY, 392)
        XCTAssertFalse(rect.intersects(caret.insetBy(dx: -4, dy: 0)))

        // At the right edge the pill does not fit to the right, so it sits to the left; the orb still fits.
        caret = CGRect(x: 1300, y: 400, width: 1, height: 18)
        rect = indicator(.caret(caret, width: pill, visible: visible), width: pill)
        XCTAssertEqual(rect.maxX, 1292)
        XCTAssertEqual(indicator(.caret(caret, width: orb, visible: visible), width: orb).minX, 1309)

        // On the last line above the Dock there is no room below: go above the line.
        caret = CGRect(x: 600, y: 10, width: 1, height: 18)
        rect = indicator(.caret(caret, width: orb, visible: visible), width: orb)
        XCTAssertEqual(rect.minY, 36)
        XCTAssertTrue(visible.contains(rect))

        // A cursor reported off screen still leaves the whole indicator visible.
        caret = CGRect(x: -500, y: -200, width: 1, height: 18)
        XCTAssertTrue(visible.contains(indicator(.caret(caret, width: pill, visible: visible), width: pill)))
    }

    func testAccessibilityRectanglesFlipIntoAppKitCoordinates() {
        // 100 points below the top of a 900-point primary display, 18 tall.
        let flipped = IndicatorPlacement.flipped(CGRect(x: 40, y: 100, width: 2, height: 18), primaryHeight: 900)
        XCTAssertEqual(flipped, CGRect(x: 40, y: 782, width: 2, height: 18))
        // A display above the primary one has negative y from the top left.
        XCTAssertEqual(IndicatorPlacement.flipped(CGRect(x: 0, y: -300, width: 2, height: 18), primaryHeight: 900).minY, 1182)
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
