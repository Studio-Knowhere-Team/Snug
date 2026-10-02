import AppKit

extension NSImage {
    /// Returns a small, resolution-independent copy of the image for use as
    /// a menu item icon.
    ///
    /// Two constraints shape this:
    ///
    /// - **Memory.** A drawing-handler image that captures `self` retains
    ///   the whole source — an app icon carries reps up to 2048 px — for as
    ///   long as the copy is cached. So the source is rasterized ONCE here
    ///   to a 2x CGImage (a few KB) and only that is captured.
    /// - **Rendering.** A baked `NSImage` holding 1x + 2x bitmap reps draws
    ///   correctly everywhere AppKit draws it directly, but macOS 27's menu
    ///   renderer shrinks such images on Retina displays (measured: ~10 pt
    ///   for a 16 pt icon on the built-in display, correct on a 1x external
    ///   display). A drawing-handler image is re-rendered by the menu at the
    ///   size it asks for and is unaffected.
    func scaled(to size: NSSize) -> NSImage {
        let scale: CGFloat = 2
        var proposed = NSRect(origin: .zero, size: size)
        let hints: [NSImageRep.HintKey: Any] = [.ctm: AffineTransform(scale: scale)]
        guard let cg = cgImage(forProposedRect: &proposed, context: nil, hints: hints) else {
            // Nothing rasterizable (empty image): fall back to a plain copy.
            let copy = self.copy() as! NSImage
            copy.size = size
            return copy
        }
        return NSImage(size: size, flipped: false) { rect in
            NSGraphicsContext.current?.cgContext.interpolationQuality = .high
            NSGraphicsContext.current?.cgContext.draw(cg, in: rect)
            return true
        }
    }
}
