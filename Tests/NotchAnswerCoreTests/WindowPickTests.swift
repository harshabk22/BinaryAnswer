import CoreGraphics
import Testing
@testable import NotchAnswerCore

/// The capture must target the window the user is looking at: the first
/// qualifying window of the frontmost app in the window server's
/// front-to-back order, not the largest.
@Suite("Focused window choice")
struct WindowPickTests {
    private func info(id: Int, pid: Int, layer: Int = 0, alpha: Double = 1,
                      width: CGFloat, height: CGFloat) -> [String: Any] {
        [
            kCGWindowNumber as String: id,
            kCGWindowOwnerPID as String: pid,
            kCGWindowLayer as String: layer,
            kCGWindowAlpha as String: alpha,
            kCGWindowBounds as String: CGRect(x: 0, y: 0, width: width, height: height).dictionaryRepresentation,
        ]
    }

    @Test func picksFrontWindowNotLargest() {
        // Front to back: small focused Chrome window, then a big one behind it.
        let infos = [
            info(id: 900, pid: 50, layer: 25, width: 300, height: 30),   // menu-bar item: skipped
            info(id: 11, pid: 42, width: 800, height: 600),             // focused Chrome window
            info(id: 12, pid: 42, width: 2400, height: 1500),           // larger window behind
        ]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42)?.id == 11)
    }

    @Test func skipsOtherAppsTinyAndInvisibleWindows() {
        let infos = [
            info(id: 1, pid: 7, width: 1000, height: 800),               // other app in front
            info(id: 2, pid: 42, width: 40, height: 40),                 // too small (popup)
            info(id: 3, pid: 42, alpha: 0, width: 900, height: 700),     // fully transparent
            info(id: 4, pid: 42, width: 900, height: 700),
        ]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42)?.id == 4)
    }

    @Test func noWindowForPIDGivesNil() {
        let infos = [info(id: 1, pid: 7, width: 1000, height: 800)]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42) == nil)
    }

    @Test func bubbleInFrontOfPageIsSkipped() {
        // Chrome translate bubble (158x156) in front of the page window.
        let infos = [
            info(id: 21, pid: 42, width: 158, height: 156),
            info(id: 22, pid: 42, width: 1400, height: 900),
        ]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42)?.id == 22)
    }

    @Test func onlySmallWindowStillCaptured() {
        let infos = [info(id: 31, pid: 42, width: 300, height: 180)]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42)?.id == 31)
    }

    @Test func boundsComeThroughForDisplayPlacement() {
        let infos = [info(id: 41, pid: 42, width: 1000, height: 700)]
        #expect(SilentCaptureService.frontWindow(in: infos, pid: 42)?.bounds.size == CGSize(width: 1000, height: 700))
    }
}
