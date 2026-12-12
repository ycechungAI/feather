import AppKit
import UniformTypeIdentifiers
import WebKit

// MARK: - Picture in Picture, Video Download, Subtitles & Playback Speed

extension BrowserWindowController {
    /// Updates the toolbar PiP button to reflect whether this tab currently has a floating video.
    func setPictureInPictureActive(_ active: Bool) {
        guard isInPiP != active else { return }
        isInPiP = active
        refreshPiPButton()
    }

    func refreshPiPButton() {
        guard pipButton != nil else { return }
        pipButton.image = NSImage(
            systemSymbolName: isInPiP ? "pip.exit" : "pip.enter",
            accessibilityDescription: isInPiP ? "Exit Picture in Picture" : "Picture in Picture"
        )
        pipButton.contentTintColor = isInPiP ? .controlAccentColor : nil
        pipButton.toolTip = isInPiP ? "Exit Picture in Picture (⌥⌘P)" : "Picture in Picture (⌥⌘P)"
    }

    /// Pops the page's video into a floating window (or brings it back). Works on any site,
    /// including YouTube, whose own player hides the browser's built-in PiP option, and videos
    /// inside embedded players from other sites (church streams, Vimeo, YouTube embeds).
    @objc func togglePictureInPicture(_ sender: Any?) {
        guard let webView else { return }
        allFrames(of: webView) { [weak self] frames in
            self?.togglePictureInPicture(in: frames)
        }
    }

    private func togglePictureInPicture(in frames: [WKFrameInfo?]) {
        guard let webView else { return }
        // Ask every frame what it has, then act in the one frame that matters.
        var probes: [(frame: WKFrameInfo?, active: Bool, score: Double)] = []
        var pending = frames.count, acted = false
        // A frame that never answers (a stale or suspended iframe) must not leave the button
        // doing nothing, so act after 2 seconds with whichever frames answered.
        func finish() {
            guard !acted else { return }
            acted = true
            act()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if !acted { debugLog("pip probes timed out with \(pending) frames unanswered") }
            finish()
        }
        for frame in frames {
            webView.callAsyncJavaScript(Self.pipProbeScript, arguments: [:], in: frame, in: .page) { result in
                if case .success(let value as String) = result,
                   let data = value.data(using: .utf8),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    probes.append((frame, json["active"] as? Bool ?? false, json["score"] as? Double ?? 0))
                } else if case .failure(let error) = result {
                    debugLog("pip probe failed: \(error)")
                }
                pending -= 1
                if pending == 0 { finish() }
            }
        }
        func act() {
            debugLog("pip probes \(probes.map { "\($0.frame?.request.url?.absoluteString.prefix(60) ?? "-") active=\($0.active) score=\($0.score)" })")
            let target = probes.first(where: \.active) ?? probes.filter { $0.score > 0 }.max { $0.score < $1.score }
            guard let target else {
                return self.showNotice("No video found on this page",
                                       "Start the video playing, then try Picture in Picture again.")
            }
            // Inject PiP keeper on demand into the video's frame instead of every frame on every site.
            let script = MediaScripts.pipKeeper + "\n" + Self.pipScript
            webView.callAsyncJavaScript(script, arguments: [:], in: target.frame, in: .page) { [weak self] result in
                debugLog("pip toggle: \(result)")
                switch result {
                case .success(let value as String) where value == "none":
                    self?.setPictureInPictureActive(false)
                    self?.showNotice("No video found on this page", "Start the video playing, then try again.")
                case .success(let value as String) where value.hasPrefix("error:"):
                    self?.setPictureInPictureActive(false)
                    self?.showNotice("This video can't play in Picture in Picture", String(value.dropFirst(6)))
                case .success(let value as String) where value == "entered":
                    self?.setPictureInPictureActive(true)
                    self?.confirmPictureInPicture(in: target.frame)
                case .success(let value as String) where value == "exited":
                    self?.setPictureInPictureActive(false)
                case .failure(let error):
                    self?.setPictureInPictureActive(false)
                    self?.showNotice("Picture in Picture didn't start", error.localizedDescription)
                default:
                    break
                }
            }
        }
    }

    /// The page can report success while macOS never shows the floating window; say so instead
    /// of failing silently.
    private func confirmPictureInPicture(in frame: WKFrameInfo?) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let webView = self?.webView else { return }
            webView.callAsyncJavaScript(Self.pipProbeScript, arguments: [:], in: frame, in: .page) { [weak self] result in
                debugLog("pip confirm: \(result)")
                guard case .success(let value as String) = result, !value.contains("\"active\":true") else { return }
                self?.setPictureInPictureActive(false)
                self?.showNotice("Picture in Picture didn't start",
                                 "macOS didn't open the floating window for this video. Try pausing and playing it, then try again.")
            }
        }
    }

    /// The main frame plus every embedded frame, so videos in iframes can be reached.
    /// Uses WebKit's private frame tree; falls back to just the main frame.
    func allFrames(of webView: WKWebView, _ completion: @escaping ([WKFrameInfo?]) -> Void) {
        let selector = NSSelectorFromString("_frames:")
        guard webView.responds(to: selector) else { return completion([nil]) }
        typealias Frames = @convention(c) (AnyObject, Selector, @escaping @convention(block) (NSObject?) -> Void) -> Void
        let call = unsafeBitCast(webView.method(for: selector), to: Frames.self)
        call(webView, selector) { root in
            var frames: [WKFrameInfo?] = []
            func collect(_ node: NSObject) {
                if let info = node.value(forKey: "info") as? WKFrameInfo { frames.append(info) }
                for child in (node.value(forKey: "childFrames") as? [NSObject]) ?? [] { collect(child) }
            }
            if let root { collect(root) }
            DispatchQueue.main.async { completion(frames.isEmpty ? [nil] : frames) }
        }
    }

    /// Whether a video is in PiP, and a way to switch it. WebKit's own presentation mode is the
    /// truth: the standard `document.pictureInPictureElement` can keep pointing at a video after
    /// its floating window closed (YouTube's next video), and `requestPictureInPicture()` then
    /// succeeds without opening anything.
    static let pipStateScript = """
        const inPip = v => 'webkitPresentationMode' in v
            ? v.webkitPresentationMode === 'picture-in-picture' : document.pictureInPictureElement === v;
        const setMode = (v, mode) => new Promise(resolve => {
            const done = () => resolve(inPip(v) === (mode === 'picture-in-picture'));
            v.addEventListener('webkitpresentationmodechanged', done, { once: true });
            setTimeout(done, 1000);
            v.webkitSetPresentationMode(mode);
        });
        """

    /// Reports whether this frame has a video in PiP, and how good its best candidate is
    /// (playing beats paused, bigger beats smaller).
    static let pipProbeScript = pipStateScript + """
        const videos = [...document.querySelectorAll('video')];
        const active = videos.some(inPip);
        let score = 0;
        for (const v of videos) {
            if (v.readyState === 0 || v.offsetWidth === 0 || v.offsetHeight === 0) continue;
            score = Math.max(score, v.offsetWidth * v.offsetHeight + (v.paused ? 0 : 1e9));
        }
        return JSON.stringify({active, score});
        """

    static let pipScript = pipStateScript + """
        const active = [...document.querySelectorAll('video')].find(inPip);
        if (active) {
            if ('webkitPresentationMode' in active) await setMode(active, 'inline');
            else await document.exitPictureInPicture().catch(() => {});
            return 'exited';
        }
        """ + pipEnterScript

    /// Reopens the floating window after YouTube closed it (an ad or the next video); does
    /// nothing if it's open.
    static let pipRestoreScript = pipStateScript + """
        if ([...document.querySelectorAll('video')].some(inPip)) return 'entered';
        """ + pipEnterScript

    static let pipEnterScript = """
        // Candidate videos: must have data and be visible.
        let videos = [...document.querySelectorAll('video')]
            .filter(v => v.readyState > 0 && v.offsetWidth > 0 && v.offsetHeight > 0);
        // On YouTube, prefer the main player video over ads/previews.
        const ytVideo = document.querySelector('#movie_player video, .html5-main-video');
        if (ytVideo && videos.includes(ytVideo)) {
            videos = [ytVideo, ...videos.filter(v => v !== ytVideo)];
        }
        const area = v => v.offsetWidth * v.offsetHeight;
        const video = videos.find(v => !v.paused)
            || videos.sort((a, b) => area(b) - area(a))[0];
        if (!video) return 'none';
        // YouTube disables PiP on its video element; clear both the property and the attribute.
        video.disablePictureInPicture = false;
        video.removeAttribute('disablepictureinpicture');
        let lastError = '';
        try {
            if (video.webkitSupportsPresentationMode?.('picture-in-picture')) {
                if (await setMode(video, 'picture-in-picture')) return 'entered';
                lastError = 'the floating window did not open';
            }
        } catch (e) { lastError = e.message || String(e); }
        if (typeof video.requestPictureInPicture === 'function') {
            try {
                await video.requestPictureInPicture();
                if (inPip(video)) return 'entered';
                lastError += ' | requestPictureInPicture had no effect';
            } catch (e) { lastError += ' | ' + (e.message || e); }
        }
        return 'error:' + (lastError || 'Picture in Picture is not available');
        """

    /// Called by PiPKeeper when an ad or the next video closed the floating window. The video may
    /// still be loading its new source (YouTube counts down for several seconds before the next
    /// video), so this tries once a second for up to 20 seconds.
    func restorePictureInPicture(in frame: WKFrameInfo, attempt: Int = 0) {
        guard attempt > 0 || !restoringPictureInPicture else { return }
        restoringPictureInPicture = true
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.4 : 1)) { [weak self] in
            guard let self, let webView = self.webView else { self?.restoringPictureInPicture = false; return }
            webView.callAsyncJavaScript(Self.pipRestoreScript, arguments: [:], in: frame, in: .page) { [weak self] result in
                debugLog("pip restore attempt \(attempt): \(result)")
                guard let self else { return }
                if case .success(let value as String) = result, value == "entered" {
                    self.restoringPictureInPicture = false
                    self.setPictureInPictureActive(true)
                } else if attempt >= 19 {
                    self.restoringPictureInPicture = false
                    self.setPictureInPictureActive(false)
                } else {
                    self.restorePictureInPicture(in: frame, attempt: attempt + 1)
                }
            }
        }
    }

    // MARK: Video download, subtitles & playback speed

    struct VideoInfo: Decodable {
        struct Track: Decodable { var index: Int; var label: String; var language: String; var kind: String; var showing: Bool }
        var score: Double
        var src: String?
        var streams: [String]?
        var title: String?
        var page: String?
        var userAgent: String?
        var playbackRate: Double?
        var tracks: [Track]?
    }

    static let playbackSpeeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5]

    /// The page's main video across all frames, and the frame it's in.
    func findVideo(_ completion: @escaping (WKFrameInfo?, VideoInfo?) -> Void) {
        guard let webView else { return completion(nil, nil) }
        allFrames(of: webView) { frames in
            var found: [(WKFrameInfo?, VideoInfo)] = []
            let group = DispatchGroup()
            for frame in frames {
                group.enter()
                webView.callAsyncJavaScript(MediaScripts.videoProbe, arguments: [:], in: frame, in: .page) { result in
                    if case .success(let value as String) = result,
                       let info = try? JSONDecoder().decode(VideoInfo.self, from: Data(value.utf8)), info.score > 0 {
                        found.append((frame, info))
                    }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let best = found.max { $0.1.score < $1.1.score }
                completion(best?.0, best?.1)
            }
        }
    }

    /// The download button: saves the page's video while it plays. A plain video file goes through
    /// WebKit's downloads; an HLS stream is saved by StreamDownloader.
    @objc func downloadVideo(_ sender: Any?) {
        guard let webView else { return }
        findVideo { [weak self] _, info in
            guard let self else { return }
            guard let info else {
                return self.showNotice("No video found on this page", "Start the video playing, then try again.")
            }
            let page = info.page.flatMap(URL.init(string:))
            let src = info.src.flatMap(URL.init(string:))
            let streams = (info.streams ?? []).compactMap(URL.init(string:))
            let isPlaylist = { (url: URL) in url.pathExtension.lowercased() == "m3u8" }
            if let src, src.scheme == "http" || src.scheme == "https", !isPlaylist(src) {
                var request = URLRequest(url: src)
                if let page { request.setValue(page.absoluteString, forHTTPHeaderField: "Referer") }
                webView.startDownload(using: request) { [weak self] download in
                    Downloads.shared.track(download, isPrivate: self?.isPrivate ?? false)
                }
            } else if let playlist = (src.map { isPlaylist($0) ? $0 : nil } ?? nil) ?? streams.first(where: isPlaylist) {
                self.saveStream(playlist, info: info, referer: page)
            } else if !streams.isEmpty {
                self.showNotice("This video can't be downloaded",
                                "It streams as DASH, with picture and sound in separate parts, which Feather can't join.")
            } else {
                self.showNotice("This video can't be downloaded",
                                "Feather couldn't find a file or stream for it. Videos protected with DRM can't be saved.")
            }
        }
    }

    private func saveStream(_ playlist: URL, info: VideoInfo, referer: URL?) {
        guard let webView else { return }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        let isPrivate = self.isPrivate
        Task { @MainActor [weak self] in
            let cookies = await store.allCookies()
            let downloader = StreamDownloader(referer: referer, userAgent: info.userAgent, cookies: cookies)
            do {
                try await downloader.start(playlist: playlist, title: info.title ?? "Video", isPrivate: isPrivate)
            } catch {
                self?.showNotice("This video can't be downloaded", error.localizedDescription)
            }
        }
    }

    /// The playback speed button: lets the user pick 0.5×–2.5× on any page video (including mobile YouTube).
    @objc func showPlaybackSpeedMenu(_ sender: NSButton) {
        findVideo { [weak self] frame, info in
            guard let self else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            guard let info else {
                let none = NSMenuItem(title: "No video on this page", action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
                return
            }
            let current = info.playbackRate ?? 1.0
            for rate in Self.playbackSpeeds {
                let label = rate == 1.0 ? "1× (Normal)" : "\(Self.formatSpeed(rate))×"
                let item = NSMenuItem(title: label, action: #selector(self.choosePlaybackSpeed(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = SpeedChoice(frame: frame, rate: rate)
                item.state = abs(current - rate) < 0.01 ? .on : .off
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        }
    }

    private static func formatSpeed(_ rate: Double) -> String {
        rate.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(rate))" : "\(rate)"
    }

    private final class SpeedChoice: NSObject {
        let frame: WKFrameInfo?
        let rate: Double
        init(frame: WKFrameInfo?, rate: Double) { self.frame = frame; self.rate = rate }
    }

    @objc private func choosePlaybackSpeed(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? SpeedChoice else { return }
        webView?.callAsyncJavaScript(MediaScripts.setPlaybackRate, arguments: ["rate": choice.rate],
                                     in: choice.frame, in: .page)
    }

    /// View ▸ Playback Speed submenu items (`tag` stores `Int(rate * 100)`).
    @objc func setPlaybackSpeedFromMenu(_ sender: NSMenuItem) {
        let rate = Double(sender.tag) / 100.0
        guard rate > 0 else { return }
        findVideo { [weak self] frame, info in
            guard info != nil else {
                return self?.showNotice("No video found on this page", "Start the video playing, then change playback speed.") ?? ()
            }
            self?.webView?.callAsyncJavaScript(MediaScripts.setPlaybackRate, arguments: ["rate": rate],
                                               in: frame, in: .page)
        }
    }

    /// The subtitles button: the video's own subtitle tracks, Off, and Load Subtitle File….
    @objc func showSubtitlesMenu(_ sender: NSButton) {
        findVideo { [weak self] frame, info in
            guard let self else { return }
            let menu = NSMenu()
            menu.autoenablesItems = false
            guard let info else {
                let none = NSMenuItem(title: "No video on this page", action: nil, keyEquivalent: "")
                none.isEnabled = false
                menu.addItem(none)
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
                return
            }
            let tracks = info.tracks ?? []
            let off = NSMenuItem(title: "Off", action: #selector(self.chooseSubtitleTrack(_:)), keyEquivalent: "")
            off.representedObject = SubtitleChoice(frame: frame, index: -1)
            off.state = tracks.contains(where: \.showing) ? .off : .on
            menu.addItem(off)
            // Subtitles inside the video file usually have only a language, and often come as a pair:
            // full subtitles and "forced" ones (only for foreign-language lines).
            for track in tracks {
                var name = !track.label.isEmpty ? track.label
                    : !track.language.isEmpty ? Locale.current.localizedString(forIdentifier: track.language) ?? track.language
                    : "Track \(track.index + 1)"
                if track.kind == "forced" { name += " (forced only)" }
                if track.kind == "captions", track.label.isEmpty { name += " (CC)" }
                let item = NSMenuItem(title: name, action: #selector(self.chooseSubtitleTrack(_:)), keyEquivalent: "")
                item.representedObject = SubtitleChoice(frame: frame, index: track.index)
                item.state = track.showing ? .on : .off
                menu.addItem(item)
            }
            if tracks.isEmpty {
                let note = NSMenuItem(title: "This video has no subtitles of its own", action: nil, keyEquivalent: "")
                note.isEnabled = false
                menu.addItem(note)
            }
            menu.addItem(.separator())
            let load = NSMenuItem(title: "Load Subtitle File…", action: #selector(self.loadSubtitleFile(_:)), keyEquivalent: "")
            load.representedObject = SubtitleChoice(frame: frame, index: -1)
            menu.addItem(load)
            menu.items.forEach { $0.target = self }
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
        }
    }

    private final class SubtitleChoice: NSObject {
        let frame: WKFrameInfo?
        let index: Int
        init(frame: WKFrameInfo?, index: Int) { self.frame = frame; self.index = index }
    }

    @objc private func chooseSubtitleTrack(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? SubtitleChoice else { return }
        webView?.callAsyncJavaScript(MediaScripts.showTrack, arguments: ["index": choice.index],
                                     in: choice.frame, in: .page)
    }

    /// View ▸ Load Subtitle File… and the subtitles menu: adds an .srt or .vtt file to the video.
    @objc func loadSubtitleFile(_ sender: Any?) {
        if let choice = (sender as? NSMenuItem)?.representedObject as? SubtitleChoice {
            return pickSubtitleFile(for: choice.frame)
        }
        findVideo { [weak self] frame, info in
            guard info != nil else {
                return self?.showNotice("No video on this page", "Open the video first, then add its subtitles.") ?? ()
            }
            self?.pickSubtitleFile(for: frame)
        }
    }

    private func pickSubtitleFile(for frame: WKFrameInfo?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.message = "Choose a subtitle file (.srt or .vtt)"
        panel.allowedContentTypes = ["srt", "vtt"].compactMap { UTType(filenameExtension: $0) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url, let self else { return }
            let data = (try? Data(contentsOf: url)) ?? Data()
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let cues = Subtitles.parse(text)
            guard !cues.isEmpty else {
                return self.showNotice("No subtitles found in that file", "Feather reads .srt and .vtt subtitle files.")
            }
            let label = url.deletingPathExtension().lastPathComponent
            self.webView?.callAsyncJavaScript(MediaScripts.addCues,
                                              arguments: ["cues": cues.map { [$0.start, $0.end, $0.text] as [Any] }, "label": label],
                                              in: frame, in: .page) { [weak self] result in
                if case .success(let value as String) = result, value == "ok" { return }
                self?.showNotice("Couldn't add the subtitles", "The video may have changed. Start it playing and try again.")
            }
        }
    }
}
