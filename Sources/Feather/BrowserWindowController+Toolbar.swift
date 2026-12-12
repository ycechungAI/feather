import AppKit
import WebKit

// MARK: - Toolbar, Address Bar, Find, Sound, Shields & Extensions

extension BrowserWindowController {
    enum ToolbarItemID {
        static let back = NSToolbarItem.Identifier("back")
        static let forward = NSToolbarItem.Identifier("forward")
        static let reload = NSToolbarItem.Identifier("reload")
        static let home = NSToolbarItem.Identifier("home")
        static let eco = NSToolbarItem.Identifier("eco")
        static let address = NSToolbarItem.Identifier("address")
        static let shield = NSToolbarItem.Identifier("shield")
        static let newTab = NSToolbarItem.Identifier("newTab")
        static let star = NSToolbarItem.Identifier("star")
        static let video = NSToolbarItem.Identifier("video")
        static let extensions = NSToolbarItem.Identifier("extensions")
        static let pins = NSToolbarItem.Identifier("pins")
        static let downloads = NSToolbarItem.Identifier("downloads")
    }

    func buildToolbar() {
        backButton = toolbarButton("chevron.left", "Back", #selector(navigateBack(_:)))
        forwardButton = toolbarButton("chevron.right", "Forward", #selector(navigateForward(_:)))
        reloadButton = toolbarButton("arrow.clockwise", "Reload", #selector(reloadPage(_:)))
        homeButton = toolbarButton("house", "Home", #selector(goHome(_:)))
        let ecoBtn = RightClickButton(image: NSImage(systemSymbolName: "leaf", accessibilityDescription: "Eco Memory")!,
                                      target: self, action: #selector(toggleEcoMemory(_:)))
        ecoBtn.bezelStyle = .texturedRounded
        ecoBtn.isBordered = false
        ecoBtn.onRightClick = { [weak self] button in self?.showEcoMenu(button) }
        ecoButton = ecoBtn
        shieldButton = toolbarButton("shield.lefthalf.filled", "Shields", #selector(showShieldsMenu(_:)))
        downloadsButton = toolbarButton("arrow.down.circle", "Downloads (⌥⌘L)", #selector(AppDelegate.showDownloads(_:)))
        downloadsButton.target = NSApp.delegate
        NotificationCenter.default.addObserver(self, selector: #selector(refreshDownloadsButton),
                                               name: Downloads.changed, object: nil)
        extensionsButton = toolbarButton("puzzlepiece.extension", "Extensions", #selector(showExtensionsMenu(_:)))
        if isPrivate {
            extensionsButton.isEnabled = false
            extensionsButton.toolTip = "Extensions don't run in private windows"
        }
        extensionPins.orientation = .horizontal
        extensionPins.spacing = 2
        NotificationCenter.default.addObserver(self, selector: #selector(rebuildPins),
                                               name: ExtensionManager.changed, object: nil)
        rebuildPins()
        pipButton = toolbarButton("pip.enter", "Picture in Picture (⌥⌘P)", #selector(togglePictureInPicture(_:)))
        saveVideoButton = toolbarButton("arrow.down.to.line", "Download Video", #selector(downloadVideo(_:)))
        subtitlesButton = toolbarButton("captions.bubble", "Subtitles", #selector(showSubtitlesMenu(_:)))
        speedButton = toolbarButton("speedometer", "Playback Speed", #selector(showPlaybackSpeedMenu(_:)))
        starButton = toolbarButton("star", "Bookmark This Page", #selector(toggleBookmark(_:)))
        newTabButton = toolbarButton("plus", "New Tab", #selector(newWindowForTab(_:)))

        addressField.placeholderString = "Search or enter website"
        addressField.bezelStyle = .roundedBezel
        addressField.lineBreakMode = .byTruncatingTail
        addressField.usesSingleLineMode = true
        addressField.cell?.isScrollable = true
        addressField.target = self
        addressField.action = #selector(addressEntered(_:))
        addressField.delegate = self
        suggestions.onChoose = { [weak self] suggestion in self?.choose(suggestion) }

        // Each tab has its own toolbar. A shared identifier would make AppKit keep them in sync,
        // moving this tab's buttons into toolbars that aren't showing.
        let toolbar = NSToolbar(identifier: "FeatherToolbar-\(tabID.uuidString)")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        self.toolbar = toolbar
    }

    private func toolbarButton(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)!
        let button = NSButton(image: image, target: self, action: action)
        button.bezelStyle = .texturedRounded
        button.isBordered = false
        button.toolTip = label
        return button
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarItemID.back, ToolbarItemID.forward, ToolbarItemID.reload, ToolbarItemID.home, ToolbarItemID.eco, ToolbarItemID.video, .flexibleSpace, ToolbarItemID.address, ToolbarItemID.star, .flexibleSpace, ToolbarItemID.downloads, ToolbarItemID.pins, ToolbarItemID.extensions, ToolbarItemID.shield]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: id)
        switch id {
        case ToolbarItemID.back: item.view = backButton; item.label = "Back"; item.visibilityPriority = .standard
        case ToolbarItemID.forward: item.view = forwardButton; item.label = "Forward"; item.visibilityPriority = .standard
        case ToolbarItemID.reload: item.view = reloadButton; item.label = "Reload"; item.visibilityPriority = .standard
        case ToolbarItemID.home: item.view = homeButton; item.label = "Home"; item.visibilityPriority = .user
        case ToolbarItemID.eco: item.view = ecoButton; item.label = "Eco Memory"; item.visibilityPriority = .user
        case ToolbarItemID.shield: item.view = shieldButton; item.label = "Shields"; item.visibilityPriority = .user
        case ToolbarItemID.pins: item.view = extensionPins; item.label = "Pinned Extensions"; item.visibilityPriority = .low
        case ToolbarItemID.extensions: item.view = extensionsButton; item.label = "Extensions"; item.visibilityPriority = .low
        case ToolbarItemID.video:
            // One compact group, so the video buttons take less room.
            let group = NSStackView(views: [pipButton, saveVideoButton, subtitlesButton, speedButton])
            group.orientation = .horizontal
            group.spacing = 2
            item.view = group
            item.label = "Video"
            item.visibilityPriority = .low
        case ToolbarItemID.newTab:
            item.view = newTabButton
            item.label = "New Tab"
            item.visibilityPriority = .low // the tab bar has its own + button
        case ToolbarItemID.star:
            item.view = starButton
            item.label = "Bookmark"
            item.visibilityPriority = .user
        case ToolbarItemID.downloads:
            item.view = downloadsButton
            item.label = "Downloads"
            item.visibilityPriority = .standard
            item.isHidden = !Self.showsDownloadsButton
        case ToolbarItemID.address:
            item.view = addressField
            item.label = "Address"
            item.visibilityPriority = .user
            // Shrinks smoothly down to 60 pt (half of the original 120 pt minimum) before any button
            // overflows, keeping Home, Eco, Address bar, Bookmark, and Shields always visible.
            addressField.setContentHuggingPriority(.defaultLow, for: .horizontal)
            addressField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addressField.widthAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
            addressField.widthAnchor.constraint(lessThanOrEqualToConstant: 360).isActive = true
            let preferred = addressField.widthAnchor.constraint(equalToConstant: 360)
            preferred.priority = .init(200)
            preferred.isActive = true
        default: return nil
        }
        return item
    }

    func refreshTitle() {
        if let webView {
            let title = webView.title ?? ""
            setTitle(title.isEmpty ? (webView.url?.host ?? "New Tab") : title)
            if !isPrivate { History.shared.updateTitle(title, for: webView.url) }
        } else {
            setTitle(baseTitle)
        }
        notifyExtensions(.title)
    }

    /// Sets the tab's title; the tab strip shows it with the sound and group indicators.
    func setTitle(_ title: String) {
        baseTitle = title
        host?.tabChanged(self)
    }

    func refreshAddress() {
        if let url = webView?.url {
            let key = LiteVideo.contentKey(for: url)
            if Settings.ecoMobileActive(for: url.host), let lite = LiteVideo.liteURL(for: url), key != ecoBypassKey {
                // Catch client-side SPA navigations on YouTube/Twitch and replace the heavy
                // desktop WebContent process with lightweight Mobile Web.
                let returnTarget = lastDesktopURL
                DispatchQueue.main.async { [weak self] in
                    guard let self, Settings.ecoMobileActive(for: url.host), self.webView?.url == url else { return }
                    self.ecoReturnURL = returnTarget
                    self.recreateWebViewAndLoad(lite)
                }
                return
            }
            // Prevent SPA memory leaks across consecutive videos/channels by starting a fresh process.
            if Settings.ecoMemory, LiteVideo.isLiteHost(url.host), let key, let prev = lastEcoContentKey, key != prev {
                DispatchQueue.main.async { [weak self] in
                    guard let self, Settings.ecoMemory, self.webView?.url == url else { return }
                    self.recreateWebViewAndLoad(url)
                }
                return
            }
            if !LiteVideo.isLiteHost(url.host), !isMobileFallback, url.scheme == "http" || url.scheme == "https" {
                if webView?.customUserAgent != nil { webView?.customUserAgent = nil }
                lastDesktopURL = url
                ecoReturnURL = nil
                lastEcoContentKey = nil
                if ecoBypassKey != nil, ecoBypassKey != key {
                    ecoBypassKey = nil
                }
            }
        }
        if !isPrivate, let url = webView?.url {
            History.shared.visit(url, title: webView?.title)
            tabsChanged()
        }
        notifyExtensions(.URL)
        refreshButtons()
        guard window?.firstResponder != addressField.currentEditor() else { return }
        refreshAddressField()
        refreshStar()
    }

    @objc func refreshStar() {
        let saved = Bookmarks.shared.contains(webView?.url)
        starButton.image = NSImage(systemSymbolName: saved ? "star.fill" : "star",
                                   accessibilityDescription: saved ? "Remove Bookmark" : "Bookmark This Page")
        starButton.contentTintColor = saved ? .systemYellow : nil
        starButton.toolTip = saved ? "Remove bookmark (⌘D)" : "Bookmark this page (⌘D)"
        starButton.isEnabled = webView?.url.map { $0.scheme == "http" || $0.scheme == "https" } ?? false
    }

    /// ☆ button and ⌘D: bookmark the page, or remove it if already bookmarked.
    @objc func toggleBookmark(_ sender: Any?) {
        guard let url = webView?.url, url.scheme == "http" || url.scheme == "https" else { return }
        if Bookmarks.shared.contains(url) {
            Bookmarks.shared.remove(url)
        } else {
            Bookmarks.shared.add(title: webView?.title ?? "", url: url)
        }
    }

    func refreshButtons() {
        backButton.isEnabled = (webView?.canGoBack ?? false) || ecoReturnURL != nil
        forwardButton.isEnabled = webView?.canGoForward ?? false
        let loading = webView?.isLoading ?? false
        reloadButton.image = NSImage(systemSymbolName: loading ? "xmark" : "arrow.clockwise",
                                     accessibilityDescription: loading ? "Stop" : "Reload")
        let host = webView?.url?.host
        let active = Settings.shieldsActive(for: host)
        shieldButton.image = NSImage(systemSymbolName: active ? "shield.lefthalf.filled" : "shield.slash",
                                     accessibilityDescription: "Shields")
        shieldButton.contentTintColor = active ? .controlAccentColor : .secondaryLabelColor
        shieldButton.toolTip = !Settings.shieldsEnabled ? "Shields down everywhere"
            : active ? "Shields up: blocking ads & trackers" : "Shields down for \(host ?? "this site")"
        let eco = Settings.ecoMemory
        ecoButton.image = NSImage(systemSymbolName: eco ? "leaf.fill" : "leaf",
                                  accessibilityDescription: "Eco Memory")
        ecoButton.contentTintColor = eco ? .systemGreen : .secondaryLabelColor
        ecoButton.toolTip = eco
            ? "Eco Memory: ON — Lite YouTube player, fast tab sleep & memory trimming (right-click for full page)"
            : "Eco Memory: OFF — Click to aggressively save memory"
        refreshPiPButton()
    }

    // MARK: Downloads button

    /// Shown while anything downloads, and afterwards until the list is cleared.
    static var showsDownloadsButton: Bool { !Downloads.shared.items.isEmpty && downloadsSeenThisRun }

    @objc func refreshDownloadsButton() {
        if Downloads.shared.hasActive { Self.downloadsSeenThisRun = true }
        let show = Self.showsDownloadsButton
        downloadsButton.contentTintColor = Downloads.shared.hasActive ? .controlAccentColor : nil
        if let item = toolbar?.items.first(where: { $0.itemIdentifier == ToolbarItemID.downloads }), item.isHidden == show {
            item.isHidden = !show
        }
    }

    // MARK: Actions

    @objc func addressEntered(_ sender: NSTextField) {
        // Return in the address field: a highlighted suggestion wins over the typed text.
        if let chosen = suggestions.selected { return choose(chosen) }
        suggestions.hide()
        guard let url = URLTools.resolve(sender.stringValue) else { return }
        ecoReturnURL = nil
        ecoBypassKey = nil
        isMobileFallback = false
        ecoMobileOriginalURL = nil
        load(url)
        window?.makeFirstResponder(webView)
    }

    func choose(_ suggestion: Suggestion) {
        suggestions.hide()
        addressField.stringValue = suggestion.url.absoluteString
        ecoReturnURL = nil
        ecoBypassKey = nil
        isMobileFallback = false
        ecoMobileOriginalURL = nil
        load(suggestion.url)
        window?.makeFirstResponder(webView)
    }

    // MARK: Address bar suggestions (NSTextFieldDelegate)

    func controlTextDidChange(_ obj: Notification) {
        guard (obj.object as? NSTextField) === addressField else { return }
        suggestions.update(query: addressField.stringValue, below: addressField, allowRemote: !isPrivate)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        guard (obj.object as? NSTextField) === addressField else { return }
        suggestions.hide()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === addressField else { return false }
        switch selector {
        case #selector(NSResponder.moveDown(_:)): return suggestions.moveSelection(by: 1)
        case #selector(NSResponder.moveUp(_:)): return suggestions.moveSelection(by: -1)
        case #selector(NSResponder.cancelOperation(_:)):
            if suggestions.isVisible { suggestions.hide(); return true }
            // A second Esc puts back the page's address.
            refreshAddressField()
            return true
        default: return false
        }
    }

    func refreshAddressField() {
        let url = webView?.url ?? sleepingURL
        addressField.stringValue = (url?.scheme == "about" || url == nil) ? "" : url!.absoluteString
    }

    // MARK: Find in page

    @objc func showFindBar(_ sender: Any?) {
        wake()
        findBar.webView = webView
        if findBar.isHidden {
            findBar.isHidden = false
            findBarHeight.constant = 32
        }
        findBar.activate()
    }

    @objc func findNextMatch(_ sender: Any?) {
        if findBar.isHidden { showFindBar(sender) } else { findBar.find(backwards: false) }
    }

    @objc func findPreviousMatch(_ sender: Any?) {
        if findBar.isHidden { showFindBar(sender) } else { findBar.find(backwards: true) }
    }

    @objc func closeFindBar(_ sender: Any?) {
        guard !findBar.isHidden else { return }
        findBar.isHidden = true
        findBarHeight.constant = 0
        window?.makeFirstResponder(webView)
        // Clears WebKit's match highlights.
        webView?.evaluateJavaScript("window.getSelection().removeAllRanges()")
    }

    // MARK: Sound

    /// View ▸ Mute Tab (⌃⌘M).
    @objc func toggleMute(_ sender: Any?) {
        setMuted(!isMuted)
    }

    func setMuted(_ muted: Bool) {
        isMuted = muted
        if let webView { applyMute(to: webView) }
        refreshTitle()
        notifyExtensions(.muted)
    }

    /// Mutes every sound from the page using WebKit's own (non-public) page mute when available,
    /// otherwise by muting the page's audio and video elements.
    func applyMute(to webView: WKWebView) {
        let selector = NSSelectorFromString("_setPageMuted:")
        if webView.responds(to: selector) {
            typealias SetMuted = @convention(c) (AnyObject, Selector, UInt) -> Void
            let call = unsafeBitCast(webView.method(for: selector), to: SetMuted.self)
            call(webView, selector, isMuted ? 1 : 0) // 1 = _WKMediaAudioMuted
        } else {
            webView.evaluateJavaScript("document.querySelectorAll('audio,video').forEach(m => m.muted = \(isMuted))")
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleMute(_:)):
            item.title = isMuted ? "Unmute Tab" : "Mute Tab"
            return webView != nil || sleepingURL != nil
        case #selector(openFullPageBypassEco(_:)):
            return Settings.ecoMemory && isShowingLiteSite
        case #selector(findNextMatch(_:)), #selector(findPreviousMatch(_:)):
            return !FindBar.lastQuery.isEmpty || !findBar.isHidden
        case #selector(closeFindBar(_:)):
            return !findBar.isHidden
        default:
            return true
        }
    }

    // MARK: Shields menu

    @objc func showShieldsMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let rawHost = webView?.url?.host
        let host = rawHost.map(Shields.exceptionHost)
        let isWeb = webView?.url.map { $0.scheme == "http" || $0.scheme == "https" } ?? false

        let header = NSMenuItem(title: host.map { "Shields for \($0)" } ?? "Shields", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let site = NSMenuItem(title: "Block Ads & Trackers on This Site", action: #selector(toggleSiteShields(_:)), keyEquivalent: "")
        site.target = self
        site.state = Settings.shieldsActive(for: rawHost) ? .on : .off
        site.isEnabled = Settings.shieldsEnabled && isWeb && host != nil
        menu.addItem(site)
        if Settings.shieldsEnabled, !Settings.shieldsActive(for: rawHost) {
            let note = NSMenuItem(title: "Turned off for this site", action: nil, keyEquivalent: "")
            note.isEnabled = false
            menu.addItem(note)
        }
        menu.addItem(.separator())
        let global = NSMenuItem(title: "Block Ads & Trackers Everywhere", action: #selector(AppDelegate.toggleShields(_:)), keyEquivalent: "")
        global.target = NSApp.delegate
        global.state = Settings.shieldsEnabled ? .on : .off
        menu.addItem(global)
        let manage = NSMenuItem(title: "Manage Site Exceptions…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: "")
        manage.target = NSApp.delegate
        menu.addItem(manage)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// Turns Shields off (or back on) for the current site, then reloads so the change shows.
    @objc func toggleSiteShields(_ sender: Any?) {
        guard let rawHost = webView?.url?.host else { return }
        let host = Shields.exceptionHost(for: rawHost)
        var list = Settings.shieldsAllowlist
        if Settings.shieldsActive(for: rawHost) {
            list.append(host)
        } else {
            // Remove every entry covering this host (it may have been added as a parent domain).
            list.removeAll { Shields.isAllowlisted(host: rawHost, in: [$0]) }
        }
        Settings.shieldsAllowlist = list
        NotificationCenter.default.post(name: Settings.changed, object: nil)
        for tab in Self.all where tab !== self { tab.shieldsChanged() }
        applyShields(for: rawHost)
        reloadPage(nil)
    }

    @objc func focusAddressBar(_ sender: Any?) {
        window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
    }

    /// Pinned extensions sit just left of the extensions button. Rebuilt whenever the
    /// extension list or an action (badge/icon) changes.
    @objc func rebuildPins() {
        // ExtensionManager.changed can fire from a background Task; AppKit needs the main thread.
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.rebuildPins() }
            return
        }
        let oldCount = extensionPins.arrangedSubviews.count
        extensionPins.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard !isPrivate else { return }
        let manager = ExtensionManager.shared
        for record in manager.installed where record.enabled && record.pinned {
            guard let context = manager.contexts[record.id] else { continue }
            extensionPins.addArrangedSubview(ExtensionPinButton(id: record.id, name: record.name, context: context, tab: self))
        }
        // NSToolbarItem snapshots its custom view's size at insertion, so when the
        // button count changes the item must be re-created to pick up the new size.
        if extensionPins.arrangedSubviews.count != oldCount {
            refreshPinsItem()
        }
    }

    /// Re-inserts the pins toolbar item so it re-measures the (possibly resized) button stack.
    private func refreshPinsItem() {
        guard let toolbar,
              let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == ToolbarItemID.pins }) else { return }
        toolbar.removeItem(at: index)
        extensionPins.removeFromSuperview() // detach from the removed item before re-inserting
        toolbar.insertItem(withItemIdentifier: ToolbarItemID.pins, at: index)
    }

    @objc func showExtensionsMenu(_ sender: NSButton) {
        ExtensionManager.shared.popupAnchor = sender
        let menu = ExtensionMenu.shared.build(for: self)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }
}

/// Toolbar button that runs a separate closure on right-click (for Eco Memory's full-page menu).
final class RightClickButton: NSButton {
    var onRightClick: ((NSButton) -> Void)?
    override func rightMouseDown(with event: NSEvent) {
        onRightClick?(self)
    }
}
