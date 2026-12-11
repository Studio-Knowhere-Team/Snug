import Foundation

/// One status item as reported by a running app's `AXExtrasMenuBar`.
/// Pure value type so the off-main AX walk can hand it across actors.
struct AXExtraItem: Sendable, Equatable {
    let ownerPID: pid_t
    let bundleID: String?
    let appName: String
    /// AX frame: top-left-origin global coordinates. Only `x` is compared
    /// against AppKit window frames, and `x` agrees between the two systems.
    let frame: CGRect
    let title: String?
    /// False when the owning app runs outside /Applications. macOS then
    /// conceals its items under any assertion, whatever the allowlist says
    /// (see `MenuBarConcealment.allowlistHonoured(forAppAt:)`).
    var canStayVisible: Bool = true
}

/// Pure section resolution for the macOS 27 concealment engine.
///
/// The toggle item is the boundary: apps whose status items all sit to its
/// LEFT are the hidden section, everything else stays visible. Hiding on
/// macOS 27 is per app (all of an app's items conceal together), so an app
/// with items on both sides is kept visible — the most visible section wins.
/// The exception is an app outside /Applications: macOS conceals it under
/// any assertion, so it is always in the hidden section.
///
/// Must only be fed an inventory read from an UNRESTRICTED bar. While an
/// assertion is live, concealed items report stale frames.
enum ConcealmentLayout {

    /// System processes that vend menu bar items through their own AX tree.
    /// Their items are system items, always kept visible by the assertion,
    /// so they must never be listed as hideable apps or counted in the badge.
    static let systemBundleIDs: Set<String> = [
        "com.apple.MenuBarAgent",
        "com.apple.controlcenter",
        "com.apple.systemuiserver",
    ]

    struct App: Equatable, Sendable {
        let bundleID: String
        let ownerPID: pid_t
        let appName: String
        let items: [AXExtraItem]

        /// False when macOS conceals this app whenever the bar is collapsed,
        /// whichever side of the toggle its items sit on.
        var canStayVisible: Bool { items.allSatisfy(\.canStayVisible) }
    }

    struct Sections: Equatable, Sendable {
        let hidden: [App]
        let visible: [App]

        var hiddenBundleIDs: [String] { hidden.map(\.bundleID) }
        var visibleBundleIDs: [String] { visible.map(\.bundleID) }
        /// Physical item count in the hidden section — the badge number.
        var hiddenItemCount: Int { hidden.reduce(0) { $0 + $1.items.count } }
    }

    /// - Parameters:
    ///   - inventory: every status item every running app exposes.
    ///   - boundaryX: left edge of the toggle item, in screen x.
    ///   - ownPID: our own process, excluded from both sections.
    static func resolve(inventory: [AXExtraItem], boundaryX: CGFloat, ownPID: pid_t) -> Sections {
        // Group by bundle so multi-item apps are decided once.
        var byBundle: [String: [AXExtraItem]] = [:]
        var order: [String] = []
        for item in inventory {
            guard item.ownerPID != ownPID, let bundle = item.bundleID,
                  !systemBundleIDs.contains(bundle) else { continue }
            // Zero-size frames are unplaced or concealed items; they carry no
            // position information and must not decide a section.
            guard item.frame.width > 0 else { continue }
            if byBundle[bundle] == nil { order.append(bundle) }
            byBundle[bundle, default: []].append(item)
        }

        var hidden: [App] = []
        var visible: [App] = []
        for bundle in order {
            let items = byBundle[bundle]!
            let app = App(bundleID: bundle,
                          ownerPID: items[0].ownerPID,
                          appName: items[0].appName,
                          items: items)
            // An app macOS won't keep visible is hidden whichever side of the
            // toggle it sits on, so the badge and menu match the bar.
            let allLeft = items.allSatisfy { $0.frame.midX < boundaryX }
            if allLeft || !app.canStayVisible { hidden.append(app) } else { visible.append(app) }
        }
        hidden.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        visible.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        return Sections(hidden: hidden, visible: visible)
    }

    /// Bundle IDs a collapse assertion should allow: everything running
    /// except the hidden section (JustHide builds its allowlist the same
    /// way).
    ///
    /// Allowing by exclusion fails open. An app the AX walk couldn't read in
    /// time, or whose items had no placed frame, stays visible instead of
    /// vanishing from the visible side, and is never counted as hidden.
    /// Apps launched after the collapse aren't running yet, so they're
    /// concealed as before.
    ///
    /// No allowlist keeps the Focus module pinned to the bar: measured on
    /// 27.0, any live assertion conceals it, whatever bundles or system item
    /// IDs (tried up to 65535) it allows. Ice reports the same for Control
    /// Centre's camera/microphone indicator.
    static func allowedBundleIDs(running: Set<String>, sections: Sections) -> Set<String> {
        running.union(sections.visibleBundleIDs).subtracting(sections.hiddenBundleIDs)
    }

    /// While collapsed the bar can't be re-read for positions, but the
    /// inventory still lists concealed items (with stale frames). Anything
    /// owned by an app NOT on the allowlist is hidden — including apps that
    /// launched after the collapse, which macOS conceals by default because
    /// they weren't on the list. That matches the pre-27 behaviour where a
    /// new item landed left of the separator.
    static func hiddenApps(inventory: [AXExtraItem], allowedBundleIDs: Set<String>, ownPID: pid_t) -> [App] {
        var byBundle: [String: [AXExtraItem]] = [:]
        var order: [String] = []
        for item in inventory {
            guard item.ownerPID != ownPID, let bundle = item.bundleID,
                  !systemBundleIDs.contains(bundle),
                  !allowedBundleIDs.contains(bundle) else { continue }
            if byBundle[bundle] == nil { order.append(bundle) }
            byBundle[bundle, default: []].append(item)
        }
        return order.map { bundle in
            let items = byBundle[bundle]!
            return App(bundleID: bundle, ownerPID: items[0].ownerPID,
                       appName: items[0].appName, items: items)
        }.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }
}
