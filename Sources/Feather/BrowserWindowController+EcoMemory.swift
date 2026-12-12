import AppKit
import Darwin
import WebKit

// MARK: - Eco Memory Mode & Process Footprint

extension BrowserWindowController {
    /// Applies Eco Memory across all open tabs immediately: sleeps background tabs and reloads
    /// awake tabs with the new WebKit configuration (switching YouTube to/from Mobile Web).
    static func applyEcoMemoryChange() {
        let eco = Settings.ecoMemory
        if eco { TabSuspender.sweep(force: true) }
        for tab in all {
            tab.refreshButtons()
            guard tab.webView != nil else { continue }
            tab.reloadForEcoMemory(enabled: eco)
        }
    }

    /// Physical memory footprint (bytes) for a given PID, matching Activity Monitor.
    static func memoryBytes(for pid: pid_t) -> UInt64? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return rc == 0 ? info.ri_phys_footprint : nil
    }

    /// Physical memory footprint (bytes) of Feather's main AppKit process.
    static func appMemoryBytes() -> UInt64 {
        memoryBytes(for: getpid()) ?? 0
    }

    /// Reads a `pid_t` property from `webView` by selector (for WebKit's XPC helper PIDs).
    private func helperPID(_ selectorName: String) -> pid_t? {
        guard let webView else { return nil }
        let sel = NSSelectorFromString(selectorName)
        guard webView.responds(to: sel) else { return nil }
        typealias PidGetter = @convention(c) (AnyObject, Selector) -> pid_t
        let getPid = unsafeBitCast(webView.method(for: sel), to: PidGetter.self)
        let pid = getPid(webView, sel)
        return pid > 0 ? pid : nil
    }

    /// PID of this tab's WebContent XPC process, if awake.
    func webContentPID() -> pid_t? { helperPID("_webProcessIdentifier") }

    /// PID of WebKit's GPU (video decoding & graphics) XPC process.
    func gpuProcessPID() -> pid_t? { helperPID("_gpuProcessIdentifier") }

    /// PID of WebKit's Networking XPC process.
    func networkProcessPID() -> pid_t? { helperPID("_networkProcessIdentifier") }

    /// Physical memory footprint (bytes) of this tab's WebContent XPC process, matching Activity Monitor.
    func webContentMemoryBytes() -> UInt64? {
        webContentPID().flatMap(Self.memoryBytes(for:))
    }

    /// In Eco Memory mode, if this awake tab's WebContent process exceeds `limitBytes` (500 MB),
    /// switches it to its mobile version (dedicated `m.` site if available, or Mobile Safari UA).
    func switchToMobileIfHeavy(limitBytes: UInt64) {
        guard Settings.ecoMemory, !isMobileFallback, !ecoMobileProbing,
              let webView, let url = webView.url,
              url.scheme == "http" || url.scheme == "https",
              let host = url.host?.lowercased(), !LiteVideo.isLiteHost(host),
              Settings.ecoMobileActive(for: host),
              !ecoBypassHosts.contains(host), ecoBypassKey == nil,
              webView.cameraCaptureState == .none, webView.microphoneCaptureState == .none,
              let bytes = webContentMemoryBytes(), bytes > limitBytes else { return }
        debugLog("eco: \(host) using \(bytes / 1_000_000) MB (> \(limitBytes / 1_000_000) MB), switching to mobile")
        ecoMobileProbing = true
        Task { @MainActor [weak self] in
            let mobileURL = await LiteVideo.resolveMobileURL(for: url)
            guard let self else { return }
            self.ecoMobileProbing = false
            guard Settings.ecoMobileActive(for: host), !self.isMobileFallback, self.webView?.url == url else { return }
            self.ecoMobileOriginalURL = url
            self.isMobileFallback = true
            self.recreateWebViewAndLoad(mobileURL, forceMobileUA: true)
        }
    }

    /// Reads the current YouTube video's playback position (in whole seconds) before recreating the
    /// web view so toggling Eco Mode or bypassing Eco resumes where the user left off.
    private func currentYouTubePlaybackSeconds(_ completion: @escaping (Int?) -> Void) {
        guard let webView, let url = webView.url, LiteVideo.videoID(for: url) != nil else {
            return completion(nil)
        }
        let script = """
            (() => {
              const v = document.querySelector('#movie_player video, .html5-main-video, video');
              return v && isFinite(v.currentTime) && v.currentTime >= 1 ? Math.floor(v.currentTime) : null;
            })()
            """
        webView.evaluateJavaScript(script) { result, _ in
            if let num = result as? NSNumber {
                completion(num.intValue)
            } else {
                completion(nil)
            }
        }
    }

    func reloadForEcoMemory(enabled: Bool) {
        ecoBypassKey = nil
        ecoBypassHosts.removeAll()
        guard let current = webView?.url else { return }
        let target: URL
        if enabled, Settings.ecoMobileActive(for: current.host), let lite = LiteVideo.liteURL(for: current) {
            isMobileFallback = false
            ecoMobileOriginalURL = nil
            target = lite
        } else if !enabled || !Settings.ecoMobileActive(for: current.host) {
            let restore = ecoMobileOriginalURL ?? LiteVideo.desktopURL(for: current) ?? current
            isMobileFallback = false
            ecoMobileOriginalURL = nil
            target = restore
        } else {
            target = current
        }

        if LiteVideo.videoID(for: current) != nil, LiteVideo.videoID(for: target) != nil {
            currentYouTubePlaybackSeconds { [weak self] seconds in
                guard let self else { return }
                let finalTarget = seconds.map { LiteVideo.withTimestamp($0, appliedTo: target) } ?? target
                self.recreateWebViewAndLoad(finalTarget)
            }
        } else {
            recreateWebViewAndLoad(target)
        }
    }

    func recreateWebViewAndLoad(_ url: URL, forceMobileUA: Bool = false) {
        if isPlayingAudio { isPlayingAudio = false; refreshTitle() }
        teardownWebView(closeProcess: true)
        let fresh = makeWebView()
        let isLite = Settings.ecoMemory && (forceMobileUA || LiteVideo.isLiteHost(url.host))
        fresh.customUserAgent = isLite ? LiteVideo.mobileUserAgent : nil
        lastEcoContentKey = isLite ? LiteVideo.contentKey(for: url) : nil
        applyShields(for: url.host)
        fresh.load(URLRequest(url: url))
    }

    /// Toolbar leaf button beside Home: toggles Eco Memory mode immediately.
    @objc func toggleEcoMemory(_ sender: Any?) {
        Settings.ecoMemory.toggle()
        NotificationCenter.default.post(name: Settings.changed, object: nil)
        Self.applyEcoMemoryChange()
    }

    /// Right-click menu on the Eco button: global toggle, per-site Mobile Mode toggle, and per-tab bypass.
    func showEcoMenu(_ sender: NSButton) {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let toggle = NSMenuItem(title: "Eco Memory Mode", action: #selector(toggleEcoMemory(_:)), keyEquivalent: "")
        toggle.target = self
        toggle.state = Settings.ecoMemory ? .on : .off
        menu.addItem(toggle)

        if let rawHost = webView?.url?.host {
            let site = SiteRank.site(for: rawHost)
            menu.addItem(.separator())
            let siteToggle = NSMenuItem(title: "Mobile Mode on \(site)", action: #selector(toggleSiteEcoMobile(_:)), keyEquivalent: "")
            siteToggle.target = self
            siteToggle.state = Settings.ecoMobileActive(for: rawHost) ? .on : .off
            siteToggle.isEnabled = Settings.ecoMemory
            menu.addItem(siteToggle)
        }

        let canBypass = Settings.ecoMemory && isShowingLiteSite
        let fullPage = NSMenuItem(title: "Open Full Page for This Tab", action: #selector(openFullPageBypassEco(_:)), keyEquivalent: "")
        fullPage.target = self
        fullPage.isEnabled = canBypass
        menu.addItem(fullPage)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    /// Persistently turns Eco Mobile Mode off (or back on) for the current site (e.g. twitch.tv).
    @objc func toggleSiteEcoMobile(_ sender: Any?) {
        guard let rawHost = webView?.url?.host else { return }
        let site = SiteRank.site(for: rawHost)
        var list = Settings.ecoAllowlist
        if Settings.ecoMobileActive(for: rawHost) {
            list.append(site)
        } else {
            list.removeAll { Shields.isAllowlisted(host: rawHost, in: [$0]) || $0 == site }
        }
        Settings.ecoAllowlist = list
        NotificationCenter.default.post(name: Settings.changed, object: nil)
        reloadForEcoMemory(enabled: Settings.ecoMemory)
    }

    var isShowingLiteSite: Bool {
        isMobileFallback || webView?.url.flatMap(LiteVideo.desktopURL(for:)) != nil
    }

    /// Bypasses Mobile mode for just this video/channel/site in this tab, preserving YouTube playback time.
    @objc func openFullPageBypassEco(_ sender: Any?) {
        guard let current = webView?.url else { return }
        let desktop = ecoMobileOriginalURL ?? LiteVideo.desktopURL(for: current) ?? current
        ecoBypassKey = LiteVideo.contentKey(for: desktop)
        if let host = desktop.host?.lowercased() { ecoBypassHosts.insert(host) }
        isMobileFallback = false
        ecoMobileOriginalURL = nil
        ecoReturnURL = nil
        if LiteVideo.videoID(for: current) != nil, LiteVideo.videoID(for: desktop) != nil {
            currentYouTubePlaybackSeconds { [weak self] seconds in
                guard let self else { return }
                let target = seconds.map { LiteVideo.withTimestamp($0, appliedTo: desktop) } ?? desktop
                self.recreateWebViewAndLoad(target)
            }
        } else {
            recreateWebViewAndLoad(desktop)
        }
    }
}
