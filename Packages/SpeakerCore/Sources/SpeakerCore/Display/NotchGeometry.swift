import CoreGraphics

/// Frames for the notch, Island, and lock screen surfaces, in screen coordinates.
public enum NotchGeometry {
    /// The hardware notch: between the auxiliary top areas, hanging from the screen's top edge.
    /// The height always comes from `safeAreaInsets.top`.
    public static func notchRect(screen: CGRect,
                                 leftAuxWidth: CGFloat,
                                 rightAuxWidth: CGFloat,
                                 topInset: CGFloat) -> CGRect {
        CGRect(x: screen.minX + leftAuxWidth,
               y: screen.maxY - topInset,
               width: screen.width - leftAuxWidth - rightAuxWidth,
               height: topInset)
    }

    /// The notch hull widened by `sideWidth` on each side for artwork and bars.
    public static func compactFrame(notch: CGRect, sideWidth: CGFloat) -> CGRect {
        notch.insetBy(dx: -sideWidth, dy: 0)
    }

    /// The hover card: same top edge as the notch, centered on it, growing downward.
    public static func expandedFrame(notch: CGRect, size: CGSize) -> CGRect {
        CGRect(x: notch.midX - size.width / 2,
               y: notch.maxY - size.height,
               width: size.width,
               height: size.height)
    }

    /// The Island capsule: centered, 8 pt below the top of the visible frame.
    public static func islandFrame(visibleFrame: CGRect, size: CGSize) -> CGRect {
        CGRect(x: visibleFrame.midX - size.width / 2,
               y: visibleFrame.maxY - 8 - size.height,
               width: size.width,
               height: size.height)
    }

    /// The lock screen card: centered, bottom edge at 18% of the screen height.
    public static func lockScreenFrame(screen: CGRect, size: CGSize) -> CGRect {
        CGRect(x: screen.midX - size.width / 2,
               y: screen.minY + 0.18 * screen.height,
               width: size.width,
               height: size.height)
    }
}
