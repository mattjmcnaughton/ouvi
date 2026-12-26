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
        // With modes in use, the pill names the one this dictation is in.
        let inMode = IndicatorContent(stage: .recording, destination: "Slack", mode: "Message")
        XCTAssertEqual(inMode?.detail, "into Slack")
        XCTAssertEqual(inMode?.mode, "Message")
        XCTAssertEqual(inMode?.spoken, "Recording into Slack, Message mode")
        XCTAssertEqual(IndicatorContent(stage: .transcribing, destination: "Slack", mode: "Message"),
                       IndicatorContent(stage: .transcribing, destination: "Slack"))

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
        XCTAssertFalse(old.indicatorAtCursor)
    }

    func testOnlyAnIntoAppDictationThatChoseItGoesToTheTextCursor() {
        var settings = StoredSettings(modelId: nil)
        XCTAssertFalse(settings.placesAtCursor(intoApp: true), "off unless turned on")
        settings.indicatorAtCursor = true
        XCTAssertTrue(settings.placesAtCursor(intoApp: true))
        // The record shortcut never asks an app where its cursor is, even with the indicator.
        settings.indicatorForRecord = true
        XCTAssertFalse(settings.placesAtCursor(intoApp: false))
        // What shows follows the style: the mascot goes there, the panel and the menu bar ring have nowhere to go.
        for (style, placed) in [(IndicatorStyle.orb, true), (.ovo, true), (.panel, false), (.off, false)] {
            settings.indicatorStyle = style.rawValue
            XCTAssertEqual(settings.placesAtCursor(intoApp: true), placed, "\(style)")
        }
    }

    /// Rectangles as TextEdit and Safari report them on macOS 27, from the
    /// top left of the screen: the cursor at the end of the text.
    func testTheCursorAtTheEndOfTheTextIsWorkedOutFromWhatTheAppReports() {
        func caret(_ previous: CGRect?, _ empty: CGRect?, top: CGFloat? = nil) -> CGRect? {
            IndicatorPlacement.caret(afterLast: previous, empty: empty, fieldTop: top)
        }
        // TextEdit after "…thermos. ": the empty range is a line too high, the last character is right.
        XCTAssertEqual(caret(CGRect(x: 285.75, y: 171, width: 3.25, height: 14), CGRect(x: 289, y: 157, width: 0, height: 14)),
                       CGRect(x: 289, y: 171, width: 0, height: 14))
        // TextEdit on an empty last line: the last character is the line break above, reaching the right margin.
        XCTAssertEqual(caret(CGRect(x: 289, y: 171, width: 410, height: 14), CGRect(x: 123, y: 171, width: 0, height: 14)),
                       CGRect(x: 123, y: 185, width: 0, height: 14), "at the start of the new line, not the right margin")
        // The same after an empty line, whose line break starts at the left margin.
        XCTAssertEqual(caret(CGRect(x: 123, y: 185, width: 576, height: 14), CGRect(x: 123, y: 185, width: 0, height: 14)),
                       CGRect(x: 123, y: 199, width: 0, height: 14))
        // A new TextEdit document: the empty range is above the text view.
        XCTAssertEqual(caret(nil, CGRect(x: 123, y: 143, width: 0, height: 14), top: 157), CGRect(x: 123, y: 157, width: 0, height: 14))
        // Safari at the end of a line: its two-point-wide empty range is right, and beside the last character.
        XCTAssertEqual(caret(CGRect(x: 534, y: 275, width: 7, height: 26), CGRect(x: 539, y: 275, width: 2, height: 26)),
                       CGRect(x: 541, y: 275, width: 0, height: 26))
        // An empty Safari text area: nothing to correct.
        XCTAssertEqual(caret(nil, CGRect(x: 305, y: 255, width: 2, height: 21), top: 240), CGRect(x: 305, y: 255, width: 0, height: 21))
        // An app that puts the empty range on the new line itself is believed.
        XCTAssertEqual(caret(CGRect(x: 400, y: 100, width: 0.5, height: 20), CGRect(x: 60, y: 120, width: 1, height: 20)),
                       CGRect(x: 60, y: 120, width: 0, height: 20))
        // Only the last character, or nothing at all.
        XCTAssertEqual(caret(CGRect(x: 10, y: 20, width: 8, height: 16), nil), CGRect(x: 18, y: 20, width: 0, height: 16))
        XCTAssertNil(caret(nil, nil, top: 100), "the app says nothing, so the indicator uses Position")
        // Safari on an empty line after "First line here": only the character before the line break has a place.
        XCTAssertEqual(IndicatorPlacement.caret(below: CGRect(x: 397, y: 255, width: 11, height: 21), breaks: 1, fieldLeft: 290),
                       CGRect(x: 290, y: 276, width: 0, height: 21), "a line below it, at the field's left edge")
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

    func testEggStylesFollowTheVoiceAndMarkEachStage() {
        func pose(_ style: OvoStyle, _ glyph: IndicatorContent.Glyph, levels: [Float] = [], time: TimeInterval = 1,
                  elapsed: TimeInterval = 0) -> EggPose {
            EggPose(style: style, glyph: glyph, levels: levels, time: time, elapsed: elapsed, reduceMotion: false)
        }
        // The newest level drives the middle strip, older ones the strips beside it.
        let bars = pose(.bars, .recording, levels: [0.2, 0, 1])
        XCTAssertEqual(bars.strips[2], 1, accuracy: 0.0001)
        XCTAssertLessThan(bars.strips[1], bars.strips[0], "the silent level sits beside the newest one")
        XCTAssertEqual(pose(.bars, .recording, levels: [9]), pose(.bars, .recording, levels: [1]), "levels are clamped")
        XCTAssertEqual(pose(.bars, .working, time: 1).tilt, 0, "the bars ripple instead of swaying")
        XCTAssertNotEqual(pose(.bars, .working, time: 1).strips, pose(.bars, .working, time: 1.1).strips)
        XCTAssertNotEqual(pose(.headphones, .working, time: 1).tilt, 0, "the others sway like Ovo")
        XCTAssertEqual(pose(.bars, .done, elapsed: 0).closed, 0)
        XCTAssertEqual(pose(.bars, .done, elapsed: 0.5).closed, 1, "the strips close into a whole egg")
        XCTAssertEqual(pose(.bars, .done).strips, [1, 1, 1, 1, 1])

        let quiet = pose(.headphones, .recording, levels: [0]), loud = pose(.headphones, .recording, levels: [1])
        XCTAssertGreaterThan(loud.cups[0].width, quiet.cups[0].width)
        XCTAssertGreaterThan(pose(.smile, .recording, levels: [1]).mouth, pose(.smile, .recording, levels: [0]).mouth)
        XCTAssertGreaterThan(pose(.smile, .recording, levels: [1]).blush, pose(.smile, .recording, levels: [0]).blush)

        XCTAssertEqual(pose(.nest, .starting).sink, 20, accuracy: 2, "it peeks out of the ring while starting")
        XCTAssertLessThan(pose(.nest, .recording, levels: [1]).sink, pose(.nest, .recording, levels: [0]).sink,
                          "and rises with the voice")
        XCTAssertEqual(pose(.nest, .done, elapsed: 0.2).sink, -8, accuracy: 0.0001, "the top of the hop")
        XCTAssertEqual(pose(.nest, .done, elapsed: 0.2).lift, 0, "the ring itself stays put")
        XCTAssertNotNil(pose(.nest, .working).arc)
        XCTAssertNil(pose(.nest, .recording).arc)
        XCTAssertEqual(pose(.smile, .symbol("xmark")).badge, "xmark")

        for mascot in [OvoStyle.raccoon, .ghost, .owl, .bunny, .yeti, .hippo] {
            XCTAssertGreaterThan(pose(mascot, .recording, levels: [1]).perk, pose(mascot, .recording, levels: [0]).perk,
                                 "\(mascot) perks up at the voice")
            XCTAssertEqual(pose(mascot, .done).perk, 0)
        }
        XCTAssertLessThan(pose(.ghost, .recording, levels: [1]).bob, 0, "the ghost floats up with the voice")
        XCTAssertNotEqual(pose(.ghost, .working, time: 1).bob, pose(.ghost, .working, time: 1.3).bob)
        XCTAssertNotEqual(pose(.bunny, .working, time: 1).swing, 0, "the bunny's ears flop while it works")
    }

    func testEggStylesHoldStillUnderReduceMotionAndShowTheVoiceOnlyInOpacity() {
        func still(_ style: OvoStyle, _ glyph: IndicatorContent.Glyph, levels: [Float] = [], time: TimeInterval = 0.05,
                   elapsed: TimeInterval = 0) -> EggPose {
            EggPose(style: style, glyph: glyph, levels: levels, time: time, elapsed: elapsed, reduceMotion: true)
        }
        let glyphs: [IndicatorContent.Glyph] = [.starting, .recording, .working, .done, .symbol("xmark")]
        for style in OvoStyle.allCases where style != .classic {
            for glyph in glyphs {
                let early = still(style, glyph, levels: [0], time: 0.05, elapsed: 0)
                let late = still(style, glyph, levels: [0], time: 2.71, elapsed: 0.2)
                XCTAssertEqual(early, late, "\(style) holds one pose while \(glyph)")
                XCTAssertEqual(early.tilt, 0)
                XCTAssertEqual(early.stretch, CGSize(width: 1, height: 1))
                XCTAssertEqual(early.lift, 0)
                XCTAssertEqual(early.eyeOpen, 1, "no blinking")
                XCTAssertEqual(early.glance, 0)
                XCTAssertEqual(early.bob, 0)
                XCTAssertEqual(early.swing, 0)
                XCTAssertEqual(early.cups, [CGSize(width: 1, height: 1), CGSize(width: 1, height: 1)])
            }
            let quiet = still(style, .recording, levels: [0]), loud = still(style, .recording, levels: [1, 1, 1])
            XCTAssertEqual(quiet.strips, loud.strips)
            XCTAssertEqual(quiet.mouth, loud.mouth)
            XCTAssertEqual(quiet.sink, loud.sink)
            XCTAssertEqual(quiet.perk, loud.perk)
            XCTAssertGreaterThan(loud.stripOpacity[2], quiet.stripOpacity[2])
            XCTAssertGreaterThan(loud.cupOpacity, quiet.cupOpacity)
            XCTAssertGreaterThan(loud.ring, quiet.ring)
        }
        XCTAssertEqual(still(.bars, .done).closed, 1, "the strips are whole at once")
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
        XCTAssertEqual(corner.frame.size, IndicatorPlacement.ovoCanvas(.medium), "Ovo's window is only its square")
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

    func testCursorPlacementNeverCoversTheCursorAndStaysOnScreen() {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let margin = IndicatorPlacement.margin
        let pill = CGSize(width: IndicatorPlacement.pillWidth, height: IndicatorPlacement.height)
        let orb = CGSize(width: IndicatorPlacement.height, height: IndicatorPlacement.height)
        let ovo = CGSize(width: OvoSize.large.points, height: OvoSize.large.points)
        /// The indicator's rectangle inside its clear window.
        func indicator(_ caret: CGRect, _ size: CGSize, _ style: IndicatorStyle = .pill) -> CGRect {
            let placed = IndicatorPlacement.caret(caret, size: size, canvas: IndicatorPlacement.canvas(for: style, size: .large),
                                                  visible: visible)
            let inner = placed.frame.insetBy(dx: margin, dy: margin)
            XCTAssertEqual(inner.height, size.height)
            let x = placed.alignment.horizontal == .leading ? inner.minX : inner.maxX - size.width
            return CGRect(x: x, y: inner.minY, width: size.width, height: size.height)
        }

        // Mid-screen: below and to the right of the cursor.
        var caret = CGRect(x: 600, y: 400, width: 1, height: 18)
        var rect = indicator(caret, pill)
        XCTAssertEqual(rect.minX, 609)
        XCTAssertEqual(rect.maxY, 392)
        XCTAssertFalse(rect.intersects(caret.insetBy(dx: -4, dy: 0)))
        // Ovo's window is only its square, wherever it is pinned.
        rect = indicator(caret, ovo, .ovo)
        XCTAssertEqual(rect.minX, 609)
        XCTAssertEqual(rect.maxY, 392)

        // At the right edge the pill does not fit to the right, so it sits to the left; the orb still fits.
        caret = CGRect(x: 1300, y: 400, width: 1, height: 18)
        XCTAssertEqual(indicator(caret, pill).maxX, 1292)
        XCTAssertEqual(indicator(caret, orb).minX, 1309)

        // On the last line above the Dock there is no room below: go above the line.
        caret = CGRect(x: 600, y: 10, width: 1, height: 18)
        rect = indicator(caret, orb)
        XCTAssertEqual(rect.minY, 36)
        XCTAssertTrue(visible.contains(rect))

        // A cursor reported off screen still leaves the whole indicator visible.
        caret = CGRect(x: -500, y: -200, width: 1, height: 18)
        XCTAssertTrue(visible.contains(indicator(caret, pill)))
        XCTAssertTrue(visible.contains(indicator(caret, ovo, .ovo)))
    }

    func testAccessibilityRectanglesFlipIntoAppKitCoordinates() {
        // 100 points below the top of a 900-point primary display, 18 tall.
        let flipped = IndicatorPlacement.flipped(CGRect(x: 40, y: 100, width: 2, height: 18), primaryHeight: 900)
        XCTAssertEqual(flipped, CGRect(x: 40, y: 782, width: 2, height: 18))
        // A display above the primary one has negative y from the top left.
        XCTAssertEqual(IndicatorPlacement.flipped(CGRect(x: 0, y: -300, width: 2, height: 18), primaryHeight: 900).minY, 1182)
    }

    func testADroppedOvoStaysWhereItWasDroppedAndOnScreen() {
        let margin = IndicatorPlacement.margin
        // A 1440×900 display with a 25-point menu bar and a 70-point Dock on the left.
        let visible = CGRect(x: 70, y: 0, width: 1370, height: 875)
        let canvas = IndicatorPlacement.ovoCanvas(.medium)
        // Dropped 300 points from the Dock and 200 from the bottom.
        let origin = CGPoint(x: 70 + 300 - margin, y: 200 - margin)
        let offset = IndicatorPlacement.offset(dropped: origin, canvas: canvas, visible: visible)
        XCTAssertEqual(offset.x, 300 / (1370 - 52), accuracy: 1e-9, "a fraction of the room beside the Dock")
        XCTAssertEqual(offset.y, 200 / (875 - 52), accuracy: 1e-9)
        let back = IndicatorPlacement.at(.custom, canvas: canvas, visible: visible, offset: offset)
        XCTAssertEqual(back.frame.origin.x, origin.x, accuracy: 1e-9)
        XCTAssertEqual(back.frame.origin.y, origin.y, accuracy: 1e-9)

        // Hanging off the top right is pulled back flush with those edges.
        let off = IndicatorPlacement.offset(dropped: CGPoint(x: 1500, y: 880), canvas: canvas, visible: visible)
        XCTAssertEqual(off, IndicatorOffset(x: 1, y: 1))
        let corner = IndicatorPlacement.custom(off, canvas: canvas, visible: visible).frame.insetBy(dx: margin, dy: margin)
        XCTAssertEqual(corner.maxX, visible.maxX)
        XCTAssertEqual(corner.maxY, visible.maxY, "under the menu bar, not behind it")

        // The same spot at every size and on a smaller display keeps Ovo
        // whole on that screen, at the same share of the way across.
        let small = CGRect(x: 0, y: 80, width: 1024, height: 663)
        for size in OvoSize.allCases {
            for screen in [visible, small] {
                for spot in [offset, off, IndicatorOffset(x: 0, y: 0)] {
                    let canvas = IndicatorPlacement.ovoCanvas(size)
                    let ovo = IndicatorPlacement.at(.custom, canvas: canvas, visible: screen, offset: spot)
                        .frame.insetBy(dx: margin, dy: margin)
                    XCTAssertEqual(ovo.width, size.points)
                    XCTAssertTrue(screen.contains(ovo), "\(size) at \(spot) stays on \(screen)")
                    XCTAssertEqual((ovo.minX - screen.minX) / (screen.width - ovo.width), spot.x, accuracy: 1e-9)
                }
            }
        }
        XCTAssertLessThan(OvoSize.small.points, OvoSize.medium.points)
        XCTAssertEqual(OvoSize.medium.points, 52, "medium is the original size")
        XCTAssertLessThan(OvoSize.medium.points, OvoSize.large.points)

        // Custom without a spot yet, as for the pill and the orb, sits under the menu bar.
        XCTAssertEqual(IndicatorPlacement.at(.custom, canvas: IndicatorPlacement.canvas, visible: visible),
                       IndicatorPlacement.at(.top, canvas: IndicatorPlacement.canvas, visible: visible))
    }

    func testSavingSettingsKeepsTheDroppedSpotAndTheSize() throws {
        var stored = StoredSettings(modelId: nil)
        stored.indicatorStyle = "ovo"
        stored.indicatorPosition = "custom"
        stored.indicatorOffset = IndicatorOffset(x: 0.8, y: 0.1)
        stored.ovoSize = "small"
        let saved = SettingsView.Draft(stored).stored
        XCTAssertEqual(saved.indicatorOffset, stored.indicatorOffset, "Settings never moves Ovo")
        XCTAssertEqual(saved.indicatorPosition, "custom")
        XCTAssertEqual(saved.ovoScale, .small)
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
