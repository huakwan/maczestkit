import CoreGraphics
import Foundation

enum WindowDragGeometryTests {
    static func runAll() throws {
        let tests: [(String, () throws -> Void)] = [
            ("Window drag geometry accepts header hits and excludes edges and traffic lights", testShouldStartDrag),
            ("Window drag geometry preserves vertical mouse offset across stacked monitors", testDraggedOriginAcrossStackedMonitors),
            ("Window drag geometry clamps top edge below target menu bar on release", testClampedReleaseOrigin),
            ("Window drag geometry centers window on active screen visible frame", testCenteredOrigin)
        ]

        for (name, test) in tests {
            try test()
            print("PASS \(name)")
        }
    }

    private static func testShouldStartDrag() {
        let windowSize = CGSize(width: 1150, height: 736)
        let trafficLights = [
            CGRect(x: 12, y: 710, width: 16, height: 16),
            CGRect(x: 32, y: 710, width: 16, height: 16),
            CGRect(x: 52, y: 710, width: 16, height: 16)
        ]

        // Inside the 33pt header band and outside edges/buttons
        expect(
            WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 320, y: 720),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )
        expect(
            WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 320, y: 703),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )

        // Below the 33pt header band
        expect(
            !WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 320, y: 702),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )

        // Top, left, and right 5pt resize borders
        expect(
            !WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 320, y: 733),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )
        expect(
            !WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 3, y: 720),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )
        expect(
            !WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 1147, y: 720),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )

        // Traffic light excluded rect
        expect(
            !WindowDragGeometry.shouldStartDrag(
                locationInWindow: CGPoint(x: 20, y: 718),
                windowSize: windowSize,
                excludedRects: trafficLights
            )
        )
    }

    private static func testDraggedOriginAcrossStackedMonitors() {
        let windowHeight: CGFloat = 736
        let startOrigin = CGPoint(x: 200, y: 260)
        let startMouse = CGPoint(x: 520, y: 980)
        let initialOffsetFromTop = (startOrigin.y + windowHeight) - startMouse.y

        // Drag upward from bottom screen (0,0,1680,1050) across y=1050 into top screen (-424,1050,2560,1440)
        let upwardSamples = [
            CGPoint(x: 520, y: 1045),
            CGPoint(x: 515, y: 1052),
            CGPoint(x: 500, y: 1420),
            CGPoint(x: 490, y: 2100)
        ]
        for mouse in upwardSamples {
            let origin = WindowDragGeometry.draggedOrigin(
                startOrigin: startOrigin,
                startMouse: startMouse,
                currentMouse: mouse
            )
            let offsetFromTop = (origin.y + windowHeight) - mouse.y
            expectEqual(offsetFromTop, initialOffsetFromTop)
        }

        // Drag back downward across y=1050 into bottom screen
        let downwardSamples = [
            CGPoint(x: 495, y: 1055),
            CGPoint(x: 505, y: 1048),
            CGPoint(x: 520, y: 980),
            CGPoint(x: 540, y: 800)
        ]
        for mouse in downwardSamples {
            let origin = WindowDragGeometry.draggedOrigin(
                startOrigin: startOrigin,
                startMouse: startMouse,
                currentMouse: mouse
            )
            let offsetFromTop = (origin.y + windowHeight) - mouse.y
            expectEqual(offsetFromTop, initialOffsetFromTop)
        }
    }

    private static func testClampedReleaseOrigin() {
        let windowSize = CGSize(width: 1150, height: 736)
        let bottomScreen = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        let bottomVisible = CGRect(x: 0, y: 61, width: 1680, height: 958) // maxY = 1019
        let topScreen = CGRect(x: -424, y: 1050, width: 2560, height: 1440)
        let topVisible = CGRect(x: -424, y: 1050, width: 2560, height: 1409) // maxY = 2459

        let screens = [bottomScreen, topScreen]
        let visibles = [bottomVisible, topVisible]

        // Window top exceeds topVisible.maxY (1750 + 736 = 2486 > 2459) -> clamp y to 2459 - 736 = 1723
        let clampedTop = WindowDragGeometry.clampedReleaseOrigin(
            origin: CGPoint(x: 150, y: 1750),
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 500, y: 2450),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(clampedTop, CGPoint(x: 150, y: 1723))

        // Window top already below topVisible.maxY -> unchanged
        let unchangedTop = WindowDragGeometry.clampedReleaseOrigin(
            origin: CGPoint(x: 150, y: 1600),
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 500, y: 2300),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(unchangedTop, CGPoint(x: 150, y: 1600))

        // Bottom screen: window top exceeds bottomVisible.maxY (300 + 736 = 1036 > 1019) -> clamp to 1019 - 736 = 283
        let clampedBottom = WindowDragGeometry.clampedReleaseOrigin(
            origin: CGPoint(x: 150, y: 300),
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 500, y: 1010),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(clampedBottom, CGPoint(x: 150, y: 283))
    }

    private static func testCenteredOrigin() {
        let windowSize = CGSize(width: 1150, height: 736)
        let bottomScreen = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        let bottomVisible = CGRect(x: 0, y: 61, width: 1680, height: 958)
        let topScreen = CGRect(x: -424, y: 1050, width: 2560, height: 1440)
        let topVisible = CGRect(x: -424, y: 1050, width: 2560, height: 1409)

        let screens = [bottomScreen, topScreen]
        let visibles = [bottomVisible, topVisible]

        // Mouse on bottom screen -> centered within bottomVisible
        // x: 0 + floor((1680 - 1150) / 2) = 265
        // y: 61 + floor((958 - 736) / 2) = 172
        let onBottom = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 500, y: 500),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(onBottom, CGPoint(x: 265, y: 172))

        // Mouse on top stacked screen -> centered within topVisible
        // x: -424 + floor((2560 - 1150) / 2) = -424 + 705 = 281
        // y: 1050 + floor((1409 - 736) / 2) = 1050 + 336 = 1386
        let onTop = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 100, y: 1500),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(onTop, CGPoint(x: 281, y: 1386))

        // Mouse outside all screens -> uses fallbackVisibleFrame
        let fallback = CGRect(x: 100, y: 50, width: 1400, height: 900)
        // x: 100 + floor((1400 - 1150) / 2) = 225
        // y: 50 + floor((900 - 736) / 2) = 132
        let usingFallback = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 9999, y: 9999),
            screenFrames: screens,
            visibleFrames: visibles,
            fallbackVisibleFrame: fallback
        )
        expectEqual(usingFallback, CGPoint(x: 225, y: 132))

        // Mouse outside all screens with no fallback -> uses first visibleFrame
        let usingFirst = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 9999, y: 9999),
            screenFrames: screens,
            visibleFrames: visibles
        )
        expectEqual(usingFirst, CGPoint(x: 265, y: 172))

        // Window larger than visibleFrame -> left >= visible.origin.x, top <= visible.maxY
        let smallScreen = CGRect(x: 20, y: 40, width: 1000, height: 600) // maxY = 640
        let oversized = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: CGPoint(x: 100, y: 100),
            screenFrames: [smallScreen],
            visibleFrames: [smallScreen]
        )
        // x clamped to 20, y clamped to 640 - 736 = -96
        expectEqual(oversized, CGPoint(x: 20, y: -96))

        // Empty visibleFrames and nil fallback -> nil
        let none = WindowDragGeometry.centeredOrigin(
            windowSize: windowSize,
            mouseLocation: .zero,
            screenFrames: [],
            visibleFrames: []
        )
        expectEqual(none, nil)
    }
}

private func expect(_ condition: Bool, line: UInt = #line) {
    precondition(condition, "WindowDragGeometryTests assertion failed at line \(line)")
}

private func expectEqual<Value: Equatable>(_ actual: Value, _ expected: Value, line: UInt = #line) {
    precondition(actual == expected, "WindowDragGeometryTests line \(line): expected \(expected), got \(actual)")
}
