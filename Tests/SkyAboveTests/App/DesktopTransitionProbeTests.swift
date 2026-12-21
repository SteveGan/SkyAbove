import AppKit
import Testing
@testable import SkyAbove

@MainActor
struct DesktopTransitionProbeTests {
    private let main = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let side = CGRect(x: -1512, y: -200, width: 1512, height: 982)
    private let desktop = CGWindowLevelForKey(.desktopWindow) + 1
    private let icons = CGWindowLevelForKey(.desktopIconWindow)
    private let probe = DesktopTransitionProbe()

    private func window(_ pid: pid_t, _ level: CGWindowLevel, on frame: CGRect? = nil) -> NSDictionary {
        [kCGWindowOwnerPID: pid, kCGWindowLayer: level, kCGWindowBounds: (frame ?? main).dictionaryRepresentation]
    }

    private func copies(on frame: CGRect, firstID: CGWindowID, offset: CGFloat = 0) -> [NSDictionary] {
        [firstID, firstID + 1].map { id in
            [kCGWindowNumber: id, kCGWindowOwnerPID: 1, kCGWindowLayer: desktop,
             kCGWindowBounds: frame.offsetBy(dx: offset, dy: 0).dictionaryRepresentation]
        }
    }

    private func sample(_ windows: [NSDictionary], on screens: [CGRect]? = nil) -> [DesktopTransitionProbe.Change] {
        probe.changes(windows: windows, frames: screens ?? [main]) { pid in
            switch pid {
            case 1: "com.apple.dock"
            case 2: "com.apple.finder"
            case 3: "com.apple.WindowManager"
            case 4: "com.example.Other"
            default: nil
            }
        }
    }

    @Test func spaceSwitchNeedsMultipleDockCopiesOnTheSameDisplay() throws {
        let left = window(1, desktop, on: side)
        let right = window(1, desktop)
        let screens = [main, side]
        #expect(sample([], on: screens).isEmpty)
        #expect(sample([left, right], on: screens).isEmpty)
        let start = sample([left, right, left], on: screens)
        #expect(start.count == 1)
        let change = try #require(start.first)
        #expect(change.frame == side)
        #expect(change.event == .spaces)
        #expect(sample([left, left, left, left], on: screens).isEmpty)
        let end = sample([right], on: [side, main])
        #expect(end.map(\.frame) == [side])
        #expect(end.map(\.event) == [.endSpaces])
        #expect(sample([], on: screens).isEmpty)
    }

    @Test func missionControlFiresOnEntryAndWhenFinderReturns() {
        let finder = window(2, icons)
        let overview = window(3, 19)
        #expect(sample([finder]).isEmpty)
        #expect(sample([overview, finder]).map(\.event) == [.overview])
        #expect(sample([overview]).isEmpty)
        #expect(sample([overview, window(4, icons)]).isEmpty)
        #expect(sample([overview, finder]).map(\.event) == [.overview])
        #expect(sample([overview, finder]).isEmpty)
        #expect(sample([finder]).isEmpty)
    }

    @Test func dockCopiesSlideFarOffScreenAndKeepTheirVerticalAlignment() {
        let frames = [main, side]
        #expect(sample([], on: frames).isEmpty)
        let departing = [-4635, -3059, -4635, -3059].map { window(1, desktop, on: main.offsetBy(dx: CGFloat($0), dy: 0)) }
        let returning = [130, -3022, 130, -3022].map { window(1, desktop, on: main.offsetBy(dx: CGFloat($0), dy: 0)) }
        let start = sample(departing, on: frames)
        #expect(start.map(\.frame) == [main])
        #expect(start.map(\.event) == [.spaces])
        #expect(sample(returning, on: frames).isEmpty)
        #expect(sample([], on: frames).map(\.event) == [.endSpaces])
    }

    @Test func holdingAndReversingASwipeKeepsTheSameSwitchUntilCopiesDisappear() {
        let original = [ordinary(10, y: 372)]
        #expect(sample(original).isEmpty)
        #expect(probe.switchingFrames.isEmpty)
        let start = sample(original + copies(on: main, firstID: 20))
        #expect(start.map(\.event) == [.spaces])
        for offset: CGFloat in [-200, -730, -730, -730, -260, -10] {
            let moving = original + copies(on: main, firstID: 20, offset: offset)
            #expect(probe.poll(moving).isEmpty)
            #expect(probe.switchingFrames == [main])
        }
        #expect(sample(original).map(\.event) == [.endSpaces])
        #expect(probe.switchingFrames.isEmpty)
        #expect(probe.poll(original).isEmpty)
    }

    @Test func trackpadReversalResumesOnlyWhenTheCopiesDisappear() throws {
        // On a 1512 × 982 display both Dock copies sat still for over
        // seven seconds. Cancelling the swipe didn't change Spaces.
        let original = ordinary(10, y: 372)
        _ = sample([original])
        let trace: [(TimeInterval, CGFloat)] = [
            (0.000, 100), (0.100, 321), (0.212, 468), (0.311, 585), (0.410, 612),
            (0.516, 613), (1.576, 613), (2.640, 613), (3.712, 613), (4.767, 613),
            (5.840, 613), (6.899, 613), (7.977, 613), (8.080, 569), (8.183, 504),
            (8.278, 265), (8.382, 120), (8.482, 54), (8.579, 24), (8.682, 11),
            (8.782, 5), (8.884, 2), (8.982, 0)
        ]
        var motion = DesktopMotion()
        for (time, x) in trace {
            let windows = [original] + [1, 2].map { index -> NSDictionary in
                let bounds = main.offsetBy(dx: x - CGFloat(index * 1576), dy: 0)
                return [kCGWindowNumber: index, kCGWindowOwnerPID: 1,
                        kCGWindowLayer: desktop, kCGWindowBounds: bounds.dictionaryRepresentation]
            }
            let changes = time == 0 ? sample(windows) : probe.poll(windows)
            let event = probe.event(for: main, continuingSwipe: motion.isSwitchingSpaces, changes: changes)
            motion.advance(event, at: time)
            try #require(motion.heldAt == 0)
        }
        let end = sample([original])
        let event = probe.event(for: main, continuingSwipe: motion.isSwitchingSpaces, changes: end)
        let adjustment = motion.advance(event, at: 9.080)
        #expect(adjustment == 9.080)
        #expect(!motion.isHeld)
        #expect(motion.lag(at: 9.080) == 9.080)
        #expect(motion.lag(at: 36.33) == 0)
    }

    @Test func aMissingQueryDoesNotConfirmOrEndAnOngoingSwipe() {
        let held = copies(on: main, firstID: 20)
        #expect(sample(held).isEmpty)
        #expect(probe.switchingFrames == [main])
        for _ in 0..<2 {
            #expect(probe.poll([]).isEmpty)
            #expect(probe.switchingFrames.isEmpty)
        }
        #expect(probe.poll(held).isEmpty)
        #expect(probe.switchingFrames == [main])
        #expect(probe.poll([]).isEmpty)
        #expect(sample([ordinary(10, y: 372)]).map(\.event) == [.endSpaces])
        #expect(probe.switchingFrames.isEmpty)
    }

    @Test func independentDisplaysRenewAndEndSeparately() {
        let frames = [main, side]
        let left = copies(on: side, firstID: 20)
        let right = copies(on: main, firstID: 30)
        #expect(sample(left, on: frames).isEmpty)
        #expect(probe.switchingFrames == [side])
        #expect(sample(left + right, on: frames).map(\.frame) == [main])
        #expect(probe.poll(left + right).isEmpty)
        #expect(probe.switchingFrames == frames)
        let end = sample(right, on: frames)
        #expect(probe.event(for: nil, continuingSwipe: true, changes: end) == .spaces)
        #expect(probe.event(for: side, continuingSwipe: true, changes: end) == .endSpaces)
        #expect(probe.event(for: main, continuingSwipe: true, changes: end) == .spaces)
        #expect(end.map(\.frame) == [side])
        #expect(end.map(\.event) == [.endSpaces])
        #expect(probe.poll(right).isEmpty)
        #expect(probe.switchingFrames == [main])
        let last = sample([], on: frames)
        #expect(probe.event(for: nil, continuingSwipe: true, changes: last) == .endSpaces)
    }

    @Test func firstObservationOfEachDisplaySetsItsBaseline() {
        let copies = [window(1, desktop), window(1, desktop)]
        let reveal = window(3, 18, on: side)
        #expect(sample(copies).isEmpty)
        #expect(sample(copies + [reveal], on: [main, side]).isEmpty)
        let end = sample([], on: [main, side])
        #expect(end.map(\.frame) == [main])
        #expect(end.map(\.event) == [.endSpaces])
        #expect(sample([reveal], on: [main, side, side]).map(\.event) == [.showDesktop])
        #expect(sample([reveal], on: [main, side]).isEmpty)
        #expect(sample([]).isEmpty)
        #expect(sample([reveal], on: [main, side]).isEmpty)
    }

    private func ordinary(_ id: CGWindowID, y: CGFloat) -> NSDictionary {
        let frame = CGRect(x: 585, y: y, width: 340, height: 210)
        return [kCGWindowNumber: id, kCGWindowLayer: 0, kCGWindowBounds: frame.dictionaryRepresentation]
    }

    @Test func movingInFromTheEdgeEndsShowDesktopBeforeItsOverlayDisappears() {
        let overlay = window(3, 18)
        let normal = ordinary(10, y: 372)
        #expect(sample([normal]).isEmpty)
        #expect(sample([overlay, normal]).map(\.event) == [.showDesktop])
        for y: CGFloat in [540, 922, 965, 966, 970, 951] {
            let frame = CGRect(x: 605, y: y, width: 340, height: 210)
            let changes = probe.checkSamples { id in
                #expect(id == 10)
                return frame
            }
            #expect(changes.isEmpty)
        }
        let exit = probe.checkSamples { _ in CGRect(x: 604, y: 930, width: 340, height: 210) }
        #expect(exit.map(\.event) == [.endShowDesktop])
        #expect(exit.map(\.frame) == [main])
        #expect(sample([overlay, normal]).isEmpty)
        #expect(sample([normal]).isEmpty)
        #expect(sample([overlay, normal]).map(\.event) == [.showDesktop])
        #expect(sample([normal]).isEmpty)
    }

    @Test func returnRequiresTheSameWindowEvenWhenTheWindowListChanges() {
        let overlay = window(3, 18)
        #expect(sample([overlay, ordinary(10, y: 970)]).isEmpty)
        #expect(sample([overlay, ordinary(11, y: 372)]).isEmpty)
        #expect(sample([overlay, ordinary(11, y: 970)]).isEmpty)
        let exit = sample([overlay, ordinary(12, y: 372), ordinary(11, y: 950)])
        #expect(exit.map(\.event) == [.endShowDesktop])
        #expect(sample([overlay, ordinary(11, y: 372)]).isEmpty)
        #expect(sample([]).isEmpty)
    }

    @Test func ignoresUnknownOwnersUnrelatedLevelsAndNonFullscreenWindows() {
        #expect(sample([]).isEmpty)
        let partial = main.insetBy(dx: 1, dy: 1)
        let unrelated = [
            window(1, 20), window(1, desktop + 1), window(3, 14), window(3, desktop),
            window(4, desktop), window(4, desktop), window(2, 18), window(0, 19),
            window(3, 18, on: partial), window(3, 19, on: main.offsetBy(dx: 1, dy: 0)),
            window(1, desktop, on: partial), window(1, desktop, on: partial), NSDictionary()
        ]
        #expect(sample(unrelated).isEmpty)
        #expect(sample([]).isEmpty)
    }
}
