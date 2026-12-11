import AppKit
import os

/// Status bar controller for macOS 27 and later.
///
/// macOS 27 draws the whole menu bar as one composited surface. There are no
/// per-item windows to enumerate (`CGWindowList` sees nothing at the status
/// level) and an oversized status item is ejected from the layout instead of
/// pushing its neighbours off-screen, so the separator-push design in
/// `StatusBarController` cannot work. This controller keeps the same user
/// model — one toggle, everything to its LEFT is the hidden section — but
/// hides through `MenuBarConcealment`: an allowlist assertion that makes
/// MenuBarAgent conceal every app not on the list and reflow the bar itself.
///
/// Consequences of the mechanism, all inherent to macOS 27:
/// - Hiding is per app. An app with several items hides or shows them
///   together, and the right-click menu lists one row per app.
/// - Sections are read (via Accessibility) only while the bar is
///   unrestricted; concealed items report stale frames.
/// - An app launched while collapsed is not on the allowlist, so macOS
///   conceals it. It is counted as hidden on the next rescan, matching the
///   pre-27 behaviour of new items landing left of the separator.
/// - The clock ignores clicks while an assertion is live (no Notification
///   Center from the menu bar while collapsed).
@available(macOS 27, *)
@MainActor
final class ConcealmentStatusBarController: NSObject, NSMenuDelegate {

    // MARK: - State

    private let toggleItem: NSStatusItem
    private let preferences: AppPreferences
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let ownBundleID = Bundle.main.bundleIdentifier ?? ""

    private(set) var isCollapsed = false
    /// A collapse or expand transition is in flight.
    private var isBusy = false
    private var isActivatingItem = false

    /// The live concealment assertion while collapsed.
    private var assertion: MenuBarConcealment.Token?
    /// Bundle IDs the live assertion permits (excluding our own).
    private var allowedBundleIDs: Set<String> = []

    /// Apps in the hidden section, for the badge and the right-click menu.
    private var hiddenApps: [ConcealmentLayout.App] = []
    /// Cached 16 pt app icons keyed by bundle ID. Rasterized once per app so
    /// a rescan never re-renders and the menu never retains full-size icons.
    private var iconCache: [String: NSImage] = [:]

    /// Bumped whenever an in-flight async operation must no longer win.
    private var generation = 0

    private var autoHideTimer: Timer?
    private var heartbeatTimer: Timer?
    private var workspaceCoalesce: DispatchWorkItem?
    private var runningAppsObservation: NSKeyValueObservation?
    private var dragMonitors: [Any] = []
    private var dragCoalesce: DispatchWorkItem?
    private var cmdDragInProgress = false
    private var lastRenderedIconState: (collapsed: Bool, count: Int)?
    private var hasWarnedAboutLocation = false
    private var lastUnavailableReason: String?
    private var contextMenuIsOpen = false
    /// MenuBarAgent's pid when the live assertion was activated. The
    /// assertion lives in that process: when MenuBarAgent crashes or is
    /// relaunched (observed on 27.0 during a FaceTime call) it is gone and
    /// every icon is back on screen, so the badge must not keep saying
    /// collapsed. See `rescanWhileCollapsed`.
    private var menuBarAgentPIDAtActivation: pid_t?

    private static var menuBarAgentPID: pid_t? {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.MenuBarAgent")
            .first?.processIdentifier
    }

    // MARK: - Init

    init(preferences: AppPreferences = .shared) {
        self.preferences = preferences
        toggleItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        setup()
    }

    private func setup() {
        if let button = toggleItem.button {
            button.image = StatusBarIcon.expanded()
            button.target = self
            button.action = #selector(toggleButtonPressed(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        preferences.onPreferencesChanged = { [weak self] in
            self?.handlePreferencesChanged()
        }

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceCenter.addObserver(self, selector: #selector(workspaceChanged),
                                    name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(workspaceChanged),
                                    name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // Launch notifications never fire for LSUIElement apps — exactly the
        // apps that own status items — so also watch the running list itself.
        runningAppsObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.scheduleRescan() }
        }
        workspaceCenter.addObserver(self, selector: #selector(screensDidSleep),
                                    name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspaceCenter.addObserver(self, selector: #selector(screensDidWake),
                                    name: NSWorkspace.screensDidWakeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationWillTerminate),
                                               name: NSApplication.willTerminateNotification, object: nil)

        // A Cmd+drag that ends in the menu bar may have moved a visible icon
        // (or the toggle itself) across the boundary. While collapsed the
        // allowlist would otherwise only catch up on the next expand/collapse,
        // so re-read the visible section as soon as the drag ends. The Cmd
        // key is sampled at mouse-DOWN: most people release Cmd before the
        // button, so checking it at mouse-up missed real drags. Mouse
        // monitors need no extra permission; the global one sees other apps'
        // icons being dragged, the local one sees our own toggle.
        let inMenuBar: () -> Bool = {
            let mouse = NSEvent.mouseLocation
            return NSScreen.screens.contains { screen in
                mouse.x >= screen.frame.minX && mouse.x <= screen.frame.maxX
                    && mouse.y >= screen.frame.maxY - 40 && mouse.y <= screen.frame.maxY
            }
        }
        let onEvent: (NSEvent) -> Void = { [weak self] event in
            switch event.type {
            case .leftMouseDown:
                let started = event.modifierFlags.contains(.command) && inMenuBar()
                Task { @MainActor in self?.cmdDragInProgress = started }
            case .leftMouseUp:
                let ended = inMenuBar()
                Task { @MainActor in
                    guard let self, self.cmdDragInProgress else { return }
                    self.cmdDragInProgress = false
                    if ended { self.scheduleBoundaryReevaluation() }
                }
            default:
                break
            }
        }
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: onEvent) {
            dragMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { event in
            onEvent(event)
            return event
        }) {
            dragMonitors.append(local)
        }

        startHeartbeat()

        // React when Accessibility is granted after launch (first run: the
        // startup collapse fires before onboarding has asked). macOS posts
        // this distributed notification for ANY app's TCC change; debounce
        // and act only on our own false→true transition.
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(accessibilityAPIChanged),
            name: NSNotification.Name("com.apple.accessibility.api"), object: nil)

        // Let the status item settle into its slot before reading positions.
        // Silent: without Accessibility the onboarding flow owns the prompt.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.collapseMenuBar(promptForAccessIfMissing: false)
        }
    }

    private var lastKnownAXGranted = AccessibilityMenuBarHelper.isGranted
    private var axPermissionCoalesce: DispatchWorkItem?

    @objc private func accessibilityAPIChanged() {
        axPermissionCoalesce?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let granted = AccessibilityMenuBarHelper.isGranted
            let wasGranted = self.lastKnownAXGranted
            self.lastKnownAXGranted = granted
            guard granted, !wasGranted, !self.isCollapsed else { return }
            snugLog(" accessibility granted — collapsing")
            self.collapseMenuBar(promptForAccessIfMissing: false)
        }
        axPermissionCoalesce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    // MARK: - Toggle icon

    private var hiddenItemCount: Int {
        hiddenApps.reduce(0) { $0 + $1.items.count }
    }

    private func updateToggleIcon(animated: Bool = true) {
        guard let button = toggleItem.button else { return }
        let state = (collapsed: isCollapsed, count: isCollapsed ? hiddenItemCount : -1)
        if let last = lastRenderedIconState, last == state { return }
        lastRenderedIconState = state

        if animated {
            button.wantsLayer = true
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.15
            button.layer?.add(transition, forKey: "iconFade")
        }
        button.image = isCollapsed
            ? StatusBarIcon.collapsed(count: hiddenItemCount)
            : StatusBarIcon.expanded()
    }

    // MARK: - Collapse / Expand

    func expandCollapseIfNeeded() {
        if isCollapsed {
            // Expanding must always be possible — even mid-scan — or a click
            // during a boundary re-evaluation appears to do nothing.
            expandMenuBar()
        } else {
            guard !isBusy else { return }
            collapseMenuBar()
        }
    }

    /// Read the sections from the unrestricted bar, then activate an
    /// assertion allowing only the visible ones (plus ourselves).
    private func collapseMenuBar(promptForAccessIfMissing: Bool = true) {
        guard !isBusy, !isCollapsed else { return }

        guard MenuBarConcealment.isAvailable else {
            reportUnavailable("macOS 27 concealment API is missing on this system")
            return
        }
        guard AccessibilityMenuBarHelper.isGranted else {
            // Sections can't be read without Accessibility, and guessing
            // would hide icons the user kept visible.
            reportUnavailable("Accessibility permission is required to read the menu bar")
            if promptForAccessIfMissing { AccessibilityMenuBarHelper.promptForAccess() }
            return
        }
        guard warnAboutLocationIfNeeded() else { return }
        guard toggleItem.button?.window != nil else {
            reportUnavailable("toggle position not readable yet")
            return
        }

        isBusy = true
        generation += 1
        let gen = generation

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }

            let inventory = await AccessibilityMenuBarHelper.inventory()
            guard gen == self.generation else { return }
            // Read the boundary AFTER the walk: the user may have dragged the
            // toggle during the ~1 s the inventory took.
            guard let boundaryX = self.toggleItem.button?.window?.frame.minX else { return }

            let sections = ConcealmentLayout.resolve(
                inventory: inventory, boundaryX: boundaryX, ownPID: self.ownPID)
            snugLog(" collapse: boundary x=%.0f hidden=%@ visible=%@",
                    boundaryX,
                    sections.hiddenBundleIDs.joined(separator: ","),
                    sections.visibleBundleIDs.joined(separator: ","))
            Self.diag.notice("collapse boundary=\(Int(boundaryX)) hidden=\(sections.hiddenBundleIDs.joined(separator: ","), privacy: .public) visible=\(sections.visibleBundleIDs.joined(separator: ","), privacy: .public)")

            Self.logInventory(inventory, label: "collapse")
            let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
            let allowed = ConcealmentLayout.allowedBundleIDs(running: running, sections: sections)
            do {
                let token = try await MenuBarConcealment.activate(
                    allowedBundleIDs: self.allowlist(for: allowed))
                guard gen == self.generation else {
                    token.invalidate()
                    return
                }
                // New assertion first, then drop the old one — no flash.
                let old = self.assertion
                self.assertion = token
                old?.invalidate()

                self.allowedBundleIDs = allowed
                self.menuBarAgentPIDAtActivation = Self.menuBarAgentPID
                self.hiddenApps = sections.hidden
                self.cacheIcons(for: sections.hidden)
                self.isCollapsed = true
                self.lastUnavailableReason = nil
                self.updateToggleIcon()
                self.autoHideTimer?.invalidate()
                self.autoHideTimer = nil
                snugLog(" collapsed: concealing %d items across %d apps",
                        self.hiddenItemCount, self.hiddenApps.count)
            } catch {
                // Fail open: never leave the bar half-managed after an error.
                snugLog(" collapse failed: %@", error.localizedDescription)
                Self.diag.error("collapse failed: \(error.localizedDescription, privacy: .public)")
                self.reportUnavailable(error.localizedDescription)
            }
        }
    }

    private func expandMenuBar() {
        // No isBusy guard: bumping `generation` makes any in-flight collapse
        // or re-evaluation discard (and invalidate) its result.
        generation += 1
        assertion?.invalidate()
        assertion = nil
        // Belt and braces: a token that escaped (e.g. a synchronous
        // completion) would otherwise keep the bar concealed forever.
        MenuBarConcealment.invalidateAll()
        snugLog(" expanded (live assertions now: %d)", MenuBarConcealment.liveTokenCount)
        allowedBundleIDs = []
        menuBarAgentPIDAtActivation = nil
        isCollapsed = false
        updateToggleIcon()
        autoCollapseIfNeeded()
    }

    /// While collapsed, re-read the inventory and recount everything owned
    /// by an app not on the allowlist. Concealed items still show up in AX,
    /// and apps launched since the collapse are concealed by default.
    private func rescanWhileCollapsed() {
        guard isCollapsed, !isBusy, assertion != nil else { return }
        if let asserted = menuBarAgentPIDAtActivation, let current = Self.menuBarAgentPID,
           current != asserted {
            // MenuBarAgent restarted. Our assertion died with it and every
            // icon is already back on screen, so show the truthful expanded
            // state rather than a badge over a fully visible bar. Nothing
            // re-collapses automatically here: if the restriction were what
            // keeps crashing the agent, that would loop. Auto-collapse (when
            // on) re-arms through expandMenuBar as usual.
            snugLog(" MenuBarAgent restarted (pid %d -> %d): assertion lost, showing expanded",
                    asserted, current)
            Self.diag.notice("MenuBarAgent restarted (pid \(asserted) -> \(current)); assertion lost, resyncing to expanded")
            expandMenuBar()
            return
        }
        let gen = generation
        let allowed = allowedBundleIDs
        Task { @MainActor [weak self] in
            guard let self else { return }
            let inventory = await AccessibilityMenuBarHelper.inventory()
            guard gen == self.generation, self.isCollapsed else { return }
            let hidden = ConcealmentLayout.hiddenApps(
                inventory: inventory, allowedBundleIDs: allowed, ownPID: self.ownPID)
            if hidden.map(\.bundleID) != self.hiddenApps.map(\.bundleID)
                || hidden.reduce(0, { $0 + $1.items.count }) != self.hiddenItemCount {
                snugLog(" rescan: hidden now %@", hidden.map(\.appName).joined(separator: ", "))
            }
            self.hiddenApps = hidden
            self.cacheIcons(for: hidden)
            self.updateToggleIcon()
        }
    }

    /// Debounce the end of a Cmd+drag; macOS commits the new slot within a
    /// frame or two, and a user may drop, adjust, and drop again.
    private func scheduleBoundaryReevaluation() {
        guard isCollapsed else { return }
        dragCoalesce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.reevaluateBoundaryWhileCollapsed() }
        dragCoalesce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: item)
    }

    /// While collapsed, VISIBLE icons still report real positions (only the
    /// concealed ones are stale). If an allowed app now has every icon left
    /// of the toggle, tighten the assertion so it hides at once instead of
    /// after the next expand/collapse. The reverse (revealing) can't happen
    /// here: concealed icons aren't on screen to be dragged.
    private func reevaluateBoundaryWhileCollapsed() {
        guard isCollapsed, !isBusy, assertion != nil,
              let boundaryX = toggleItem.button?.window?.frame.minX else { return }
        isBusy = true
        generation += 1
        let gen = generation
        let allowed = allowedBundleIDs

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }

            let inventory = await AccessibilityMenuBarHelper.inventory()
            guard gen == self.generation, self.isCollapsed else { return }

            // Only allowed apps have trustworthy frames right now.
            Self.logInventory(inventory, label: "drag")
            let visibleInventory = inventory.filter { $0.bundleID.map(allowed.contains) ?? false }
            let sections = ConcealmentLayout.resolve(
                inventory: visibleInventory, boundaryX: boundaryX, ownPID: self.ownPID)
            let crossed = Set(sections.hiddenBundleIDs)
            Self.diag.notice("drag boundary=\(Int(boundaryX)) crossed=\(crossed.sorted().joined(separator: ","), privacy: .public)")
            guard !crossed.isEmpty else { return }

            let newAllowed = allowed.subtracting(crossed)
            snugLog(" boundary: %@ dragged into hidden section, tightening allowlist",
                    crossed.sorted().joined(separator: ","))
            do {
                let token = try await MenuBarConcealment.activate(
                    allowedBundleIDs: self.allowlist(for: newAllowed))
                guard gen == self.generation, self.isCollapsed else {
                    token.invalidate()
                    return
                }
                let old = self.assertion
                self.assertion = token
                old?.invalidate()
                self.allowedBundleIDs = newAllowed
                self.menuBarAgentPIDAtActivation = Self.menuBarAgentPID
                let hidden = ConcealmentLayout.hiddenApps(
                    inventory: inventory, allowedBundleIDs: newAllowed, ownPID: self.ownPID)
                self.hiddenApps = hidden
                self.cacheIcons(for: hidden)
                self.updateToggleIcon()
            } catch {
                snugLog(" boundary: re-activation failed: %@", error.localizedDescription)
            }
        }
    }

    /// The bundle allowlist for an assertion: `allowed` (everything running
    /// except the hidden section — see `ConcealmentLayout.allowedBundleIDs`),
    /// plus ourselves and the system agents that host Control Centre
    /// modules, in case one of them isn't running at collapse time.
    private func allowlist(for allowed: Set<String>) -> [String] {
        Array(allowed) + [ownBundleID] + Array(ConcealmentLayout.systemBundleIDs)
    }

    /// Debug-only dump of everything the AX walk saw, so section decisions
    /// can be checked against real owners and frames.
    /// Goes to the unified log (release builds included) so a field report
    /// can be diagnosed with:
    ///   log show --last 10m --predicate 'subsystem == "Studio-Knowhere.Snug"'
    private static let diag = Logger(subsystem: "Studio-Knowhere.Snug", category: "concealment")

    private static func logInventory(_ inventory: [AXExtraItem], label: String) {
        for item in inventory {
            diag.notice("[\(label, privacy: .public)] pid=\(item.ownerPID) \(item.appName, privacy: .public) (\(item.bundleID ?? "-", privacy: .public)) x=\(Int(item.frame.minX)) w=\(Int(item.frame.width)) title=\(item.title ?? "", privacy: .public)\(item.canStayVisible ? "" : " outside-/Applications", privacy: .public)")
        }
    }

    private func cacheIcons(for apps: [ConcealmentLayout.App]) {
        let live = Set(apps.map(\.bundleID))
        iconCache = iconCache.filter { live.contains($0.key) }
        for app in apps where iconCache[app.bundleID] == nil {
            if let icon = NSRunningApplication(processIdentifier: app.ownerPID)?.icon {
                iconCache[app.bundleID] = icon.scaled(to: NSSize(width: 16, height: 16))
            }
        }
    }

    private func reportUnavailable(_ reason: String) {
        guard reason != lastUnavailableReason else { return }
        lastUnavailableReason = reason
        snugLog(" hiding unavailable: %@", reason)
    }

    /// The allowlist is only honoured for apps in an Applications folder; a
    /// build run from anywhere else has its OWN item concealed, leaving no
    /// way to expand. Warn once per launch and let the user decide.
    private func warnAboutLocationIfNeeded() -> Bool {
        guard !MenuBarConcealment.runsFromApplicationsFolder, !hasWarnedAboutLocation else { return true }
        hasWarnedAboutLocation = true
        // The modal alert spins a nested run loop. A toggle click or the
        // auto-collapse timer arriving meanwhile would otherwise pass the
        // (already answered) warning and collapse behind the dialog.
        isBusy = true
        defer { isBusy = false }
        let alert = NSAlert()
        alert.messageText = "Snug is not running from the Applications folder"
        alert.informativeText = "On macOS 27, macOS only keeps an app's own menu bar icon visible while hiding others if the app is in the main Applications folder (/Applications). Running from here, Snug's own toggle may disappear when it collapses the bar. Quit Snug to restore the menu bar.\n\nMove Snug.app to /Applications and relaunch."
        alert.addButton(withTitle: "Collapse Anyway")
        alert.addButton(withTitle: "Don't Collapse")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Auto-collapse

    /// While the user is mid-interaction, a due auto-collapse re-checks at
    /// this interval instead of firing.
    private static let autoCollapseRecheck: TimeInterval = 1
    /// Re-checks before collapsing anyway, so a window that merely looks
    /// like an open menu can't block auto-collapse forever.
    private static let maxAutoCollapseDeferrals = 60

    private func autoCollapseIfNeeded() {
        guard preferences.isAutoHide, !isCollapsed else { return }
        scheduleAutoCollapse(after: preferences.autoHideInterval.seconds, deferrals: 0)
    }

    private func scheduleAutoCollapse(after interval: TimeInterval, deferrals: Int) {
        autoHideTimer?.invalidate()
        autoHideTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.preferences.isAutoHide, !self.isCollapsed,
                      !self.isActivatingItem else { return }
                // Collapsing now would conceal the icon whose menu the user
                // is reading (typically one just opened from the right-click
                // menu), or read sections mid Cmd-drag. Wait until they're done.
                if deferrals < Self.maxAutoCollapseDeferrals, self.userIsInteractingWithMenuBar() {
                    self.scheduleAutoCollapse(after: Self.autoCollapseRecheck, deferrals: deferrals + 1)
                    return
                }
                self.collapseMenuBar()
            }
        }
    }

    /// A mouse button is held (a drag in progress) or a menu is open below
    /// the menu bar — ours, or any app's.
    private func userIsInteractingWithMenuBar() -> Bool {
        NSEvent.pressedMouseButtons != 0 || contextMenuIsOpen || Self.menuIsOpenBelowMenuBar()
    }

    /// Whether an on-screen pop-up-menu-level window hangs from the top of
    /// a display: a status item's menu, or an app menu opened from the bar.
    /// Context menus elsewhere on screen don't count. Window level and
    /// bounds need no Screen Recording permission.
    private static func menuIsOpenBelowMenuBar() -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        // Display top edges in the window list's top-left-origin space.
        let displayTops: [CGFloat] = NSScreen.screens.compactMap { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID)
                .map { CGDisplayBounds($0).minY }
        }
        return windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == menuLevel,
                  let boundsDict = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict)
            else { return false }
            // A menu opened from the bar starts just below it (≤ ~40 pt).
            return displayTops.contains { top in bounds.minY >= top && bounds.minY - top <= 60 }
        }
    }

    private func handlePreferencesChanged() {
        if preferences.isAutoHide {
            autoCollapseIfNeeded()
        } else {
            autoHideTimer?.invalidate()
            autoHideTimer = nil
        }
    }

    // MARK: - Actions

    @objc private func toggleButtonPressed(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else { return }
        let isRightClick = event.type == .rightMouseUp || event.modifierFlags.contains(.control)
        if isRightClick {
            showContextMenu()
        } else {
            expandCollapseIfNeeded()
        }
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.delegate = self

        let apps = isCollapsed ? hiddenApps : []
        for app in apps {
            let title = app.items.count > 1 ? "\(app.appName) (\(app.items.count))" : app.appName
            let menuItem = NSMenuItem(title: title, action: #selector(hiddenAppClicked(_:)), keyEquivalent: "")
            menuItem.target = self
            menuItem.representedObject = app.bundleID
            if let icon = iconCache[app.bundleID] {
                menuItem.image = icon
                // macOS 27 hides menu item images by default.
                menuItem.preferredImageVisibility = .visible
            }
            if !app.canStayVisible {
                menuItem.subtitle = "Not in /Applications, so macOS keeps it hidden"
                menuItem.toolTip = "While Snug is closed, macOS only keeps apps installed in /Applications visible. Move this app there to keep its icon visible."
            }
            menu.addItem(menuItem)
        }
        if !apps.isEmpty {
            menu.addItem(.separator())
        }

        if !AccessibilityMenuBarHelper.isGranted {
            let grant = NSMenuItem(title: "Grant Accessibility Access…",
                                   action: #selector(grantAccessibilityClicked), keyEquivalent: "")
            grant.target = self
            grant.toolTip = "Required on macOS 27 to see which apps are in the menu bar."
            menu.addItem(grant)
        } else if !MenuBarConcealment.isAvailable {
            menu.addItem(NSMenuItem(title: "Hiding unavailable on this macOS", action: nil, keyEquivalent: ""))
        }

        let prefs = NSMenuItem(title: "Preferences…", action: #selector(openPreferences), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
        menu.addItem(NSMenuItem(title: "Quit Snug", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        toggleItem.menu = menu
        contextMenuIsOpen = false
        toggleItem.button?.performClick(nil)
        // If the click never opened the menu (button mid-reflow), don't leave
        // it attached — every later left click would pop it instead of
        // toggling.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.contextMenuIsOpen, self.toggleItem.menu === menu else { return }
            self.toggleItem.menu = nil
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        contextMenuIsOpen = true
    }

    /// Detach the menu only once it has actually closed. Clearing it on the
    /// next run-loop turn (the pre-27 approach) raced the close animation.
    func menuDidClose(_ menu: NSMenu) {
        contextMenuIsOpen = false
        if toggleItem.menu === menu {
            toggleItem.menu = nil
        }
    }

    @objc private func hiddenAppClicked(_ sender: NSMenuItem) {
        guard let bundleID = sender.representedObject as? String,
              let app = hiddenApps.first(where: { $0.bundleID == bundleID }) else { return }
        activateHiddenApp(app)
    }

    /// Reveal the bar and open the app's status menu. With per-item windows
    /// gone there is nothing to Cmd+drag; once the assertion drops, macOS
    /// reflows the item to its real slot and an AXPress opens it there.
    private func activateHiddenApp(_ app: ConcealmentLayout.App) {
        guard !isActivatingItem else { return }
        isActivatingItem = true

        if isCollapsed { expandMenuBar() }

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isActivatingItem = false
                self.autoCollapseIfNeeded()
            }

            // Wait for the app's first item to report a real, stable frame —
            // the reflow after invalidation takes a few frames.
            let frame = await self.pollUntilPlaced(app: app, timeoutMillis: 800)
            snugLog(" activate '%@' pid=%d frame=%@", app.appName, app.ownerPID,
                    NSStringFromRect(frame ?? .zero))

            var pressed = false
            for attempt in 0..<3 {
                pressed = AccessibilityMenuBarHelper.pressItem(
                    named: app.appName, ownerPID: app.ownerPID, fallbackFrame: frame ?? .zero)
                if pressed { break }
                if attempt < 2 { try? await Task.sleep(for: .milliseconds(80)) }
            }
            if !pressed {
                snugLog(" activate: AXPress failed for '%@'", app.appName)
            }
        }
    }

    private func pollUntilPlaced(app: ConcealmentLayout.App, timeoutMillis: Int) async -> CGRect? {
        let steps = max(1, timeoutMillis / 50)
        var last: CGRect?
        for _ in 0..<steps {
            try? await Task.sleep(for: .milliseconds(50))
            let pid = app.ownerPID, bundle = app.bundleID, name = app.appName
            let items = await Task.detached {
                AccessibilityMenuBarHelper.extras(ofPID: pid, bundleID: bundle, name: name)
            }.value
            guard let frame = items.first(where: { $0.frame.width > 0 })?.frame else { continue }
            if let last, abs(last.minX - frame.minX) < 1 { return frame }
            last = frame
        }
        return last
    }

    @objc private func openPreferences() { SettingsOpener.open() }
    @objc private func grantAccessibilityClicked() { AccessibilityMenuBarHelper.openAccessibilitySettings() }

    // MARK: - Events

    @objc private func workspaceChanged(_ note: Notification) {
        scheduleRescan()
    }

    /// Debounce launch/terminate bursts into one rescan.
    private func scheduleRescan() {
        workspaceCoalesce?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.rescanWhileCollapsed() }
        workspaceCoalesce = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.rescanWhileCollapsed() }
        }
        timer.tolerance = 10
        heartbeatTimer = timer
    }

    @objc private func screensDidSleep() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    @objc private func screensDidWake() {
        startHeartbeat()
        rescanWhileCollapsed()
    }

    /// Process exit restores the bar anyway; invalidating explicitly keeps
    /// MenuBarAgent from having to notice our death.
    @objc private func applicationWillTerminate() {
        assertion?.invalidate()
        assertion = nil
        MenuBarConcealment.invalidateAll()
    }
}
