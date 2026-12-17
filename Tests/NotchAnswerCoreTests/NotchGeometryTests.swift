import CoreGraphics
import Testing
@testable import NotchAnswerCore

@Suite("Notch geometry")
struct NotchGeometryTests {
    // 14" MacBook Pro: 1512×982 pt, notch ~185pt wide, 32pt tall.
    let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let topRight = CGRect(x: 849, y: 950, width: 663, height: 32)

    @Test func notchedDisplayAnchorsRightOfCamera() {
        let layout = NotchGeometry.layout(screenFrame: screen, auxiliaryTopRightArea: topRight)
        #expect(layout.anchor == .besideNotch)
        #expect(layout.frame.minX == topRight.minX + NotchGeometry.notchGap)
        #expect(layout.pillHeight == 26)
        #expect(layout.frame.height == 26)
        // Vertically centred within the notch band.
        #expect(abs(layout.frame.midY - topRight.midY) <= 0.5)
        #expect(layout.frame.width == NotchGeometry.panelWidth)
        #expect(screen.contains(layout.frame))
    }

    @Test func pillHeightIsClampedToNotchBand() {
        let tall = CGRect(x: 849, y: 944, width: 663, height: 38)   // 16" notch
        #expect(NotchGeometry.layout(screenFrame: screen, auxiliaryTopRightArea: tall).pillHeight == NotchGeometry.maxPillHeight)
        let short = CGRect(x: 849, y: 960, width: 663, height: 22)
        #expect(NotchGeometry.layout(screenFrame: screen, auxiliaryTopRightArea: short).pillHeight == NotchGeometry.minPillHeight)
    }

    @Test func notchlessDisplayFallsBackToTopCenter() {
        let external = CGRect(x: 1512, y: -200, width: 2560, height: 1440)
        let layout = NotchGeometry.layout(screenFrame: external, auxiliaryTopRightArea: nil)
        #expect(layout.anchor == .topCenter)
        #expect(layout.frame.midX == external.midX)
        #expect(layout.frame.maxY == external.maxY - NotchGeometry.topMargin)
        #expect(layout.frame.height == NotchGeometry.fallbackPillHeight)
    }

    @Test func emptyAuxiliaryAreaIsTreatedAsNotchless() {
        let layout = NotchGeometry.layout(screenFrame: screen, auxiliaryTopRightArea: .zero)
        #expect(layout.anchor == .topCenter)
    }

    @Test func screenLocalAuxiliaryRectIsConvertedToGlobal() {
        // Secondary notched display to the right of the main one.
        let secondary = CGRect(x: 1512, y: 0, width: 1512, height: 982)
        let local = CGRect(x: 849, y: 950, width: 663, height: 32)
        let layout = NotchGeometry.layout(screenFrame: secondary, auxiliaryTopRightArea: local)
        #expect(layout.frame.minX == 1512 + 849 + NotchGeometry.notchGap)
        #expect(secondary.contains(layout.frame))
    }

    @Test func captureSizeIsCappedAt1920LongEdge() {
        let fiveK = SilentCaptureService.cappedPixelSize(pointSize: CGSize(width: 2560, height: 1440), scale: 2, maxLongEdge: 1920)
        #expect(fiveK.width == 1920 && fiveK.height == 1080)
        let small = SilentCaptureService.cappedPixelSize(pointSize: CGSize(width: 800, height: 600), scale: 2, maxLongEdge: 1920)
        #expect(small.width == 1600 && small.height == 1200)
        let portrait = SilentCaptureService.cappedPixelSize(pointSize: CGSize(width: 1000, height: 3000), scale: 1, maxLongEdge: 1920)
        #expect(portrait.width == 640 && portrait.height == 1920)
    }
}
