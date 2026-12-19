import CoreGraphics

/// Pure coordinate-space helpers for dragging a hidden-titlebar window across displays.
struct WindowDragGeometry: Sendable {
    static let defaultHeaderHeight: CGFloat = 33
    static let defaultEdgeInset: CGFloat = 5

    /// Returns true when a click in window coordinates lands in the draggable header band
    /// without hitting the window resize edges or any excluded rects (such as traffic lights).
    static func shouldStartDrag(
        locationInWindow: CGPoint,
        windowSize: CGSize,
        excludedRects: [CGRect],
        headerHeight: CGFloat = defaultHeaderHeight,
        edgeInset: CGFloat = defaultEdgeInset
    ) -> Bool {
        guard windowSize.width > edgeInset * 2, windowSize.height > edgeInset else {
            return false
        }
        guard locationInWindow.x >= edgeInset,
              locationInWindow.x <= windowSize.width - edgeInset else {
            return false
        }
        let distanceFromTop = windowSize.height - locationInWindow.y
        guard distanceFromTop >= edgeInset, distanceFromTop <= headerHeight else {
            return false
        }
        return !excludedRects.contains { $0.contains(locationInWindow) }
    }

    /// Computes the next window origin in global screen coordinates from a drag start point.
    static func draggedOrigin(
        startOrigin: CGPoint,
        startMouse: CGPoint,
        currentMouse: CGPoint
    ) -> CGPoint {
        CGPoint(
            x: startOrigin.x + (currentMouse.x - startMouse.x),
            y: startOrigin.y + (currentMouse.y - startMouse.y)
        )
    }

    /// Clamps the top edge of the window below the target display's menu bar on mouse release.
    static func clampedReleaseOrigin(
        origin: CGPoint,
        windowSize: CGSize,
        mouseLocation: CGPoint,
        screenFrames: [CGRect],
        visibleFrames: [CGRect]
    ) -> CGPoint {
        guard let index = screenFrames.firstIndex(where: { $0.contains(mouseLocation) }),
              index < visibleFrames.count else {
            return origin
        }
        let maxTop = visibleFrames[index].maxY
        guard origin.y + windowSize.height > maxTop else {
            return origin
        }
        return CGPoint(x: origin.x, y: maxTop - windowSize.height)
    }

    /// Computes a centered window origin within the visible frame of the screen
    /// containing the mouse cursor (falling back to the provided visible frame).
    static func centeredOrigin(
        windowSize: CGSize,
        mouseLocation: CGPoint,
        screenFrames: [CGRect],
        visibleFrames: [CGRect],
        fallbackVisibleFrame: CGRect? = nil
    ) -> CGPoint? {
        let resolvedVisibleFrame: CGRect?
        if let index = screenFrames.firstIndex(where: { $0.contains(mouseLocation) }),
           index < visibleFrames.count {
            resolvedVisibleFrame = visibleFrames[index]
        } else {
            resolvedVisibleFrame = fallbackVisibleFrame ?? visibleFrames.first
        }

        guard let visibleFrame = resolvedVisibleFrame else {
            return nil
        }

        let centeredX = visibleFrame.origin.x + floor((visibleFrame.width - windowSize.width) / 2)
        let centeredY = visibleFrame.origin.y + floor((visibleFrame.height - windowSize.height) / 2)
        let clampedX = max(visibleFrame.origin.x, centeredX)
        let clampedY = min(centeredY, visibleFrame.maxY - windowSize.height)
        return CGPoint(x: clampedX, y: clampedY)
    }
}
