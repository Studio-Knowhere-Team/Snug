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
}

/// Pure section resolution for the macOS 27 concealment engine.
///
/// The toggle item is the boundary: apps whose status items all sit to its
/// LEFT are the hidden section, everything else stays visible. Hiding on
/// macOS 27 is per app (all of an app's items conceal together), so an app
/// with items on both sides is kept visible — the most visible section wins.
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
    }

    struct Sections: Equatable, Sendable {
        let hidden: [App]
        let visible: [App]
        /// Apps whose items ALL had zero-size frames — unplaced, or kept out
        /// of the bar by macOS itself (turned off in System Settings, or in
        /// the overflow). They are in neither section, so they must not be
        /// counted as hidden later either.
        var unplacedBundleIDs: Set<String> = []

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
        var seen: Set<String> = []
        for item in inventory {
            guard item.ownerPID != ownPID, let bundle = item.bundleID,
                  !systemBundleIDs.contains(bundle) else { continue }
            seen.insert(bundle)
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
            let allLeft = items.allSatisfy { $0.frame.midX < boundaryX }
            if allLeft { hidden.append(app) } else { visible.append(app) }
        }
        hidden.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        visible.sort { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
        return Sections(hidden: hidden, visible: visible,
                        unplacedBundleIDs: seen.subtracting(byBundle.keys))
    }

    /// While collapsed the bar can't be re-read for positions, but the
    /// inventory still lists concealed items (with stale frames). Anything
    /// owned by an app NOT on the allowlist is hidden — including apps that
    /// launched after the collapse, which macOS conceals by default because
    /// they weren't on the list. That matches the pre-27 behaviour where a
    /// new item landed left of the separator.
    ///
    /// `unplacedBundleIDs` (from the collapse-time `Sections`) are excluded:
    /// `resolve` counted them in neither section, so counting them here
    /// would make the badge jump on the first rescan after a collapse.
    static func hiddenApps(inventory: [AXExtraItem], allowedBundleIDs: Set<String>,
                           unplacedBundleIDs: Set<String> = [], ownPID: pid_t) -> [App] {
        var byBundle: [String: [AXExtraItem]] = [:]
        var order: [String] = []
        for item in inventory {
            guard item.ownerPID != ownPID, let bundle = item.bundleID,
                  !systemBundleIDs.contains(bundle),
                  !allowedBundleIDs.contains(bundle),
                  !unplacedBundleIDs.contains(bundle) else { continue }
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
