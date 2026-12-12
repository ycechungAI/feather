import Foundation
import JavaScriptCore
import Testing
@testable import Feather

/// Runs Feather's injected page scripts in JavaScriptCore against a small fake page, so the
/// Picture in Picture and YouTube ad behaviour (fixed against real YouTube logs) can't regress.
@MainActor
private final class FakePage {
    let context = JSContext()!

    /// `setup` is JavaScript that builds the page on top of the shared fakes below.
    init(_ setup: String = "") {
        context.exceptionHandler = { _, error in Issue.record("JS error: \(error?.toString() ?? "?")") }
        context.evaluateScript(Self.fakes)
        context.evaluateScript(setup)
    }

    /// Runs `body` as the body of an async function and returns what it resolved to.
    func run(_ body: String) -> String? {
        context.evaluateScript("var __out; (async function () {\n\(body)\n})().then(v => __out = String(v), e => __out = 'throw: ' + e);")
        return waitFor("__out")
    }

    func eval(_ js: String) -> JSValue { context.evaluateScript(js) }

    /// Advances the page's clock in 10 ms steps until the global `name` is defined. Each step
    /// is its own evaluation, so promise callbacks run between timers as they do in a browser.
    func waitFor(_ name: String, timeout: TimeInterval = 20) -> String? {
        for _ in 0..<Int(timeout * 100) {
            if let v = context.objectForKeyedSubscript(name), !v.isUndefined { return v.toString() }
            context.evaluateScript("__advance(10)")
        }
        return nil
    }

    func settle(_ seconds: TimeInterval = 0.5) {
        for _ in 0..<Int(seconds * 100) { context.evaluateScript("__advance(10)") }
    }

    /// A DOM just big enough for the scripts: one YouTube-style player with one video whose
    /// WebKit presentation mode changes 50 ms after it's asked to (as WebKit's does).
    static let fakes = #"""
    // A virtual clock: timers run only when the test advances time, so tests are exact and fast.
    var __now = 0, __timers = [];
    function setTimeout(fn, ms) { __timers.push({ at: __now + (ms || 0), fn }); }
    function __advance(ms) {
      const end = __now + ms;
      for (;;) {
        __timers.sort((a, b) => a.at - b.at);
        const t = __timers[0];
        if (!t || t.at > end) break;
        __timers.shift();
        __now = t.at;
        t.fn();
      }
      __now = end;
    }
    class ClassList extends Set { contains(c) { return this.has(c); } }
    var messages = [];
    var window = globalThis;
    window.webkit = { messageHandlers: { featherPiP: { postMessage: m => messages.push(m) } } };
    var location = { hostname: 'www.youtube.com' };
    class Element {
      constructor() { this.listeners = {}; this.classList = new ClassList(); this.children = []; }
      setAttribute(name, value) { this['attr_' + name] = value; }
      removeAttribute(name) { delete this['attr_' + name]; }
      addEventListener(type, fn) { (this.listeners[type] ||= []).push(fn); }
      fire(type) {
        const fns = this.listeners[type] || [];
        this.listeners[type] = fns.filter(f => !f.once);
        fns.forEach(f => f());
        document.dispatch(type, this);
      }
      querySelector(sel) { return this.children.find(c => c.matches?.(sel)) || null; }
    }
    class HTMLVideoElement extends Element {}
    Object.defineProperty(HTMLVideoElement.prototype, 'disablePictureInPicture',
      { configurable: true, enumerable: true, get() { return this._dpip || false; }, set(v) { this._dpip = v; } });
    function makeVideo(props = {}) {
      const v = new HTMLVideoElement();
      Object.assign(v, { readyState: 4, offsetWidth: 640, offsetHeight: 360, paused: false, muted: false,
        duration: 30, currentTime: 0, webkitPresentationMode: 'inline', modeCalls: 0 }, props);
      v.addEventListener = function (type, fn, opts) { if (opts?.once) fn.once = true; Element.prototype.addEventListener.call(this, type, fn); };
      v.webkitSupportsPresentationMode = m => true;
      v.webkitSetPresentationMode = function (mode) {
        this.modeCalls++;
        setTimeout(() => { this.webkitPresentationMode = mode; this.fire('webkitpresentationmodechanged'); }, 50);
      };
      return v;
    }
    var video = makeVideo();
    var player = new Element();
    player.matches = sel => sel.includes('html5-video-player');
    player.querySelector = sel => sel === 'video' ? video : null;
    var document = {
      pictureInPictureElement: null,
      head: { appendChild() {} }, documentElement: { appendChild() {} },
      createElement: () => ({}),
      capture: {},
      addEventListener(type, fn) { (this.capture[type] ||= []).push(fn); },
      dispatch(type, target) { (this.capture[type] || []).forEach(fn => fn({ type, target })); },
      querySelectorAll: sel => sel === 'video' ? [video] : [],
      querySelector(sel) {
        if (sel.includes('ad-showing')) return player.classList.has('ad-showing') ? player : null;
        if (sel.includes('html5-video-player')) return player;
        if (sel.includes('video')) return video;
        return null;
      },
      exitPictureInPicture: () => new Promise(() => {}), // a stale PiP element never exits
    };
    class MutationObserver { constructor(fn) { this.fn = fn; } observe() {} disconnect() {} }
    var intervals = [];
    var setInterval = fn => intervals.push(fn);
    """#
}

@MainActor
struct PictureInPictureScriptTests {
    /// The state YouTube's next video left behind: the window closed (WebKit mode is inline)
    /// but the standard PiP element still points at the video.
    private let staleNextVideo = "document.pictureInPictureElement = video; video.webkitPresentationMode = 'inline';"

    @Test func probeIgnoresStaleStandardPiPState() throws {
        let page = FakePage(staleNextVideo)
        let json = try #require(page.run("\(BrowserWindowController.pipProbeScript)"))
        #expect(json.contains("\"active\":false"))
    }

    @Test func buttonOpensPiPAfterNextVideoClosedIt() {
        let page = FakePage(staleNextVideo)
        #expect(page.run(BrowserWindowController.pipScript) == "entered")
        #expect(page.eval("video.webkitPresentationMode").toString() == "picture-in-picture")
    }

    @Test func buttonClosesOpenPiP() {
        let page = FakePage("video.webkitPresentationMode = 'picture-in-picture';")
        #expect(page.run(BrowserWindowController.pipScript) == "exited")
        #expect(page.eval("video.webkitPresentationMode").toString() == "inline")
    }

    @Test func restoreReopensAfterNextVideo() {
        let page = FakePage(staleNextVideo)
        #expect(page.run(BrowserWindowController.pipRestoreScript) == "entered")
        #expect(page.eval("video.webkitPresentationMode").toString() == "picture-in-picture")
    }

    @Test func restoreLeavesOpenPiPAlone() {
        let page = FakePage("video.webkitPresentationMode = 'picture-in-picture';")
        #expect(page.run(BrowserWindowController.pipRestoreScript) == "entered")
        #expect(page.eval("video.modeCalls").toInt32() == 0)
    }

    /// During YouTube's countdown the next video has no data yet; restore retries on "none".
    @Test func restoreWaitsForTheNextVideosData() {
        let page = FakePage("video.readyState = 0;")
        #expect(page.run(BrowserWindowController.pipRestoreScript) == "none")
    }

    @Test func clearsYouTubesDisablePiPFlag() {
        let page = FakePage("video.disablePictureInPicture = true; video.setAttribute('disablepictureinpicture', '');")
        _ = page.run(BrowserWindowController.pipRestoreScript)
        #expect(page.eval("video.disablePictureInPicture").toBool() == false)
        #expect(page.eval("'attr_disablepictureinpicture' in video").toBool() == false)
    }

    @Test func fallsBackToStandardAPIWithoutWebKitModes() {
        let page = FakePage("""
            video = makeVideo(); delete video.webkitPresentationMode;
            video.webkitSupportsPresentationMode = undefined;
            video.requestPictureInPicture = async function () { document.pictureInPictureElement = this; };
            """)
        #expect(page.run(BrowserWindowController.pipScript) == "entered")
    }

    /// The stale case for the standard API: requestPictureInPicture "succeeds" without opening
    /// anything. That must be reported, not taken as success.
    @Test func reportsAStandardAPIRequestThatDidNothing() throws {
        let page = FakePage("""
            video = makeVideo(); video.webkitSupportsPresentationMode = () => false;
            video.requestPictureInPicture = async () => {};
            """)
        let result = try #require(page.run(BrowserWindowController.pipScript))
        #expect(result.hasPrefix("error:"))
    }
}

@MainActor
struct PictureInPictureKeeperTests {
    /// Loads the keeper and puts the video into PiP the way WebKit reports it.
    private func pageInPiP() -> FakePage {
        let page = FakePage()
        page.eval(MediaScripts.pipKeeper)
        page.eval("video.webkitSetPresentationMode('picture-in-picture');")
        page.settle()
        page.eval("messages = [];")
        return page
    }

    private func requests(_ page: FakePage) -> [String] {
        (page.eval("messages.filter(m => !m.startsWith('debug'))").toArray() as? [String]) ?? []
    }

    @Test func nextVideoClosingPiPAsksToReopen() {
        let page = pageInPiP()
        page.eval("video.fire('emptied'); video.webkitSetPresentationMode('inline');")
        page.settle()
        #expect(requests(page) == ["restore"])
    }

    @Test func staleStandardStateStillAsksToReopen() {
        let page = pageInPiP()
        page.eval("document.pictureInPictureElement = video; video.fire('emptied'); video.webkitSetPresentationMode('inline');")
        page.settle()
        #expect(requests(page) == ["restore"])
    }

    @Test func closingDuringAnAdAsksToReopen() {
        let page = pageInPiP()
        page.eval("player.classList.add('ad-showing'); video.webkitSetPresentationMode('inline');")
        page.settle()
        #expect(requests(page) == ["restore"])
    }

    @Test func closingItYourselfStaysClosed() {
        let page = pageInPiP()
        page.eval("video.webkitSetPresentationMode('inline');")
        page.settle()
        #expect(requests(page) == ["left"])
    }

    /// Ads swap the video's source without closing PiP; that alone must not close and reopen it.
    @Test func adSourceSwapAloneDoesNothing() {
        let page = pageInPiP()
        page.eval("video.fire('emptied'); video.fire('loadstart'); video.fire('playing');")
        page.settle()
        #expect(requests(page).isEmpty)
    }

    @Test func keepsDisablePiPOff() {
        let page = FakePage()
        page.eval(MediaScripts.pipKeeper)
        page.eval("video.disablePictureInPicture = true; video.setAttribute('disablePictureInPicture', '');")
        #expect(page.eval("video.disablePictureInPicture").toBool() == false)
        #expect(page.eval("'attr_disablePictureInPicture' in video").toBool() == false)
    }
}

@MainActor
struct YouTubeAdScriptTests {
    private func pageWithAd() -> FakePage {
        let page = FakePage("player.classList.add('ad-showing'); video.duration = 30; video.currentTime = 2;")
        page.eval("var skip = { clicks: 0, click() { this.clicks++; } }; player.querySelector = sel => sel === 'video' ? video : skip;")
        page.eval(Blocklist.youtubeScript)
        page.eval("intervals.forEach(f => f());")
        return page
    }

    /// Jumping to the ad's end made YouTube interrupt playback and close PiP every few minutes.
    @Test func adsPlayToTheEnd() {
        let page = pageWithAd()
        #expect(page.eval("video.currentTime").toDouble() == 2)
        #expect(page.eval("skip.clicks").toInt32() == 0)
    }

    @Test func adsAreMutedAndUnmutedAfter() {
        let page = pageWithAd()
        #expect(page.eval("video.muted").toBool())
        page.eval("player.classList.delete('ad-showing'); intervals.forEach(f => f());")
        #expect(page.eval("video.muted").toBool() == false)
    }

    @Test func leavesYourOwnMuteAlone() {
        let page = FakePage("video.muted = true; player.classList.add('ad-showing');")
        page.eval(Blocklist.youtubeScript)
        page.eval("intervals.forEach(f => f()); player.classList.delete('ad-showing'); intervals.forEach(f => f());")
        #expect(page.eval("video.muted").toBool())
    }

    @Test func unmutesReturnVideoIfYouTubeReMutesAfterAdEnds() {
        let page = pageWithAd()
        page.eval("player.unMuteCalls = 0; player.unMute = () => { player.unMuteCalls++; };")
        #expect(page.eval("video.muted").toBool())
        // Ad ends -> unmuted.
        page.eval("player.classList.delete('ad-showing'); intervals.forEach(f => f());")
        #expect(page.eval("video.muted").toBool() == false)
        #expect(page.eval("player.unMuteCalls").toInt32() >= 1)
        // YouTube swaps back to the main video and re-applies muted state on loadeddata/playing.
        page.eval("video.muted = true; video.fire('playing');")
        #expect(page.eval("video.muted").toBool() == false)
    }
}

@MainActor
struct VideoTabSleepTests {
    private func isActive(_ setup: String) -> Bool? {
        FakePage(setup).run("return \(BrowserWindowController.videoActiveScript)").map { $0 == "true" }
    }

    @Test func playingVideoKeepsTabAwake() { #expect(isActive("video.paused = false;") == true) }
    @Test func floatingPausedVideoKeepsTabAwake() {
        #expect(isActive("video.paused = true; video.webkitPresentationMode = 'picture-in-picture';") == true)
    }
    @Test func pausedVideoLetsTabSleep() { #expect(isActive("video.paused = true;") == false) }
}

struct MemoryPreferenceTests {
    /// Auto-increasing timer throttling stretched hidden pages' timers to minutes and stalled
    /// video floating in PiP over another app.
    @Test func noAutoIncreasingTimerThrottling() {
        let keys = BrowserWindowController.memoryPreferences.map(\.0)
        #expect(!keys.contains("hiddenPageDOMTimerThrottlingAutoIncreases"))
        #expect(keys.contains("hiddenPageDOMTimerThrottlingEnabled"))
    }

    /// Blocking invisible media autoplay stalls mobile ad players (e.g., Twitch) that start an
    /// ad on a hidden `<video>` element before revealing it.
    @Test func ecoModeDoesNotBlockInvisibleMediaAutoplay() {
        let keys = BrowserWindowController.ecoMemoryPreferences.map(\.0)
        #expect(!keys.contains("invisibleMediaAutoplayNotPermitted"))
    }
}

@MainActor
struct PiPSubtitlesTests {
    private let captionDOMSetup = #"""
    class VTTCue {
      constructor(startTime, endTime, text) { this.startTime = startTime; this.endTime = endTime; this.text = text; }
    }
    var captionText = '';
    var captionContainer = {
      querySelectorAll(sel) {
        if (!captionText) return [];
        if (sel === '.caption-visual-line') {
          return captionText.split('\n').map(line => ({
            querySelectorAll: () => [{ textContent: line }]
          }));
        }
        return [{ textContent: captionText }];
      },
      get textContent() { return captionText; }
    };
    video.textTracks = [];
    video.addTextTrack = function (kind, label, language) {
      const track = {
        kind, label, language, mode: 'disabled', cues: [],
        addCue(c) { this.cues.push(c); },
        removeCue(c) { this.cues = this.cues.filter(x => x !== c); }
      };
      this.textTracks.push(track);
      return track;
    };
    const origQS = document.querySelector.bind(document);
    document.querySelector = function (sel) {
      if (sel === '.ytp-caption-window-container' || sel === '.caption-window') return captionContainer;
      return origQS(sel);
    };
    """#

    @Test func mirrorsYouTubeCaptionsIntoNativeVTTCueInPiP() {
        let page = FakePage(captionDOMSetup)
        _ = page.eval(MediaScripts.pipKeeper)
        _ = page.eval("captionText = 'Hello world\\nLine two'; video.currentTime = 12; video.webkitSetPresentationMode('picture-in-picture');")
        page.settle()
        #expect(page.eval("video.textTracks.length").toInt32() == 1)
        #expect(page.eval("video.textTracks[0].mode").toString() == "showing")
        #expect(page.eval("video.textTracks[0].cues.length").toInt32() == 1)
        #expect(page.eval("video.textTracks[0].cues[0].text").toString() == "Hello world\nLine two")

        // Updating captions replaces the cue; clearing removes it.
        _ = page.eval("captionText = 'Next line'; intervals.forEach(f => f());")
        #expect(page.eval("video.textTracks[0].cues[0].text").toString() == "Next line")
        _ = page.eval("captionText = ''; intervals.forEach(f => f());")
        #expect(page.eval("video.textTracks[0].cues.length").toInt32() == 0)

        // Exiting PiP disables the track so YouTube doesn't double-render inline captions.
        _ = page.eval("captionText = 'After'; intervals.forEach(f => f()); video.webkitSetPresentationMode('inline');")
        page.settle()
        #expect(page.eval("video.textTracks[0].mode").toString() == "disabled")
        #expect(page.eval("video.textTracks[0].cues.length").toInt32() == 0)
    }

    @Test func postsEnteredEventOnPiPStart() {
        let page = FakePage(captionDOMSetup)
        _ = page.eval(MediaScripts.pipKeeper)
        _ = page.eval("messages = []; video.webkitSetPresentationMode('picture-in-picture');")
        page.settle()
        let nonDebug = (page.eval("messages.filter(m => !m.startsWith('debug'))").toArray() as? [String]) ?? []
        #expect(nonDebug == ["entered"])
    }

    @Test func skipsCaptionMirroringOutsideYouTube() {
        let page = FakePage("location.hostname = 'vimeo.com';\n" + captionDOMSetup)
        _ = page.eval(MediaScripts.pipKeeper)
        _ = page.eval("captionText = 'Hello'; video.webkitSetPresentationMode('picture-in-picture');")
        page.settle()
        #expect(page.eval("video.textTracks.length").toInt32() == 0)
    }
}

@MainActor
struct EcoDietScriptTests {
    private func mobileYouTubePage(_ extra: String = "") -> FakePage {
        let setup = #"""
        location.hostname = 'm.youtube.com';
        video.volume = 1;
        video.muted = false;
        var storage = {};
        var localStorage = {
          getItem: k => (k in storage ? storage[k] : null),
          setItem: (k, v) => { storage[k] = String(v); }
        };
        var elementsById = {};
        var pruned = [];
        var playerHost = {
          style: {},
          children: [],
          appendChild(el) { el.parentElement = this; this.children.push(el); if (el.id) elementsById[el.id] = el; }
        };
        document.readyState = 'complete';
        document.getElementById = id => elementsById[id] || null;
        document.createElement = tag => {
          const el = {
            tagName: tag.toUpperCase(),
            listeners: {},
            children: [],
            style: {},
            attrs: {},
            setAttribute(k, v) { this.attrs[k] = v; },
            addEventListener(t, fn) { (this.listeners[t] ||= []).push(fn); },
            fire(t, ev = {}) { (this.listeners[t] || []).forEach(fn => fn(ev)); },
            appendChild(c) { c.parentElement = this; this.children.push(c); if (c.id) elementsById[c.id] = c; }
          };
          return el;
        };
        document.head = { appendChild(el) { if (el.id) elementsById[el.id] = el; } };
        const origQS = document.querySelector.bind(document);
        document.querySelector = sel => {
          if (sel === '#movie_player') return playerHost;
          return origQS(sel);
        };
        document.querySelectorAll = sel => {
          if (sel === 'video') return [video];
          if (sel.includes('ytm-comment-section-renderer')) return [{ remove() { pruned.push('bloat'); } }];
          return [];
        };
        """#
        return FakePage(setup + "\n" + extra)
    }

    @Test func injectsVolumeControlOnMobileYouTubeAndSyncsVideo() {
        let page = mobileYouTubePage()
        _ = page.eval(LiteVideo.ecoDietScript)
        #expect(page.eval("!!document.getElementById('feather-ytm-volume')").toBool() == true)
        #expect(page.eval("!!document.getElementById('feather-ytm-mute')").toBool() == true)
        #expect(page.eval("!!document.getElementById('feather-ytm-slider')").toBool() == true)
        #expect(page.eval("pruned.length").toInt32() == 1)

        // Clicking mute toggles video.muted and persists to localStorage.
        _ = page.eval("document.getElementById('feather-ytm-mute').fire('click', { stopPropagation() {} });")
        #expect(page.eval("video.muted").toBool() == true)
        #expect(page.eval("storage['feather.ytm.muted']").toString() == "1")

        // Dragging slider sets video.volume, unmutes, and persists.
        _ = page.eval("const s = document.getElementById('feather-ytm-slider'); s.value = '0.4'; s.fire('input', { stopPropagation() {} });")
        #expect(abs(page.eval("video.volume").toDouble() - 0.4) < 0.001)
        #expect(page.eval("video.muted").toBool() == false)
        #expect(page.eval("storage['feather.ytm.volume']").toString() == "0.4")
    }

    @Test func doesNotInjectMobileVolumeOnDesktopYouTube() {
        let page = mobileYouTubePage("location.hostname = 'www.youtube.com';")
        _ = page.eval(LiteVideo.ecoDietScript)
        #expect(page.eval("!!document.getElementById('feather-ytm-volume')").toBool() == false)
    }

    @Test func preservesAbsolutePositionOnMobileYouTubePlayer() {
        // m.youtube.com styles #movie_player as position: absolute via CSS (inline style is empty).
        // Overwriting it with inline position: relative collapses the player to 0px (black screen).
        let page = mobileYouTubePage("var getComputedStyle = () => ({ position: 'absolute' });")
        _ = page.eval(LiteVideo.ecoDietScript)
        #expect(page.eval("!!document.getElementById('feather-ytm-volume')").toBool() == true)
        #expect(page.eval("playerHost.style.position === undefined").toBool() == true)

        // Only a genuinely static container gets promoted to relative.
        let staticPage = mobileYouTubePage("var getComputedStyle = () => ({ position: 'static' });")
        _ = staticPage.eval(LiteVideo.ecoDietScript)
        #expect(staticPage.eval("playerHost.style.position").toString() == "relative")
    }

    @Test func doesNotHookMediaSourceOnTwitch() {
        let page = FakePage(#"""
            location.hostname = 'm.twitch.tv';
            document.readyState = 'complete';
            document.getElementById = () => null;
            document.createElement = () => ({ style: {} });
            var origAdd = function () { return {}; };
            var MediaSource = function () {};
            MediaSource.prototype.addSourceBuffer = origAdd;
            """#)
        _ = page.eval(LiteVideo.ecoDietScript)
        #expect(page.eval("MediaSource.prototype.addSourceBuffer === origAdd").toBool() == true)
    }
}

@MainActor
struct PlaybackSpeedScriptTests {
    @Test func probeReadsAndScriptUpdatesPlaybackRate() throws {
        let page = FakePage("video.playbackRate = 1.25; video.textTracks = []; var navigator = { userAgent: 'UA' }; var performance = { getEntriesByType: () => [] }; document.title = 'T'; document.contains = () => true;")
        let probed = try #require(page.run(MediaScripts.videoProbe))
        #expect(probed.contains("\"playbackRate\":1.25"))
        let res = page.run("const rate = 1.75;\n" + MediaScripts.setPlaybackRate)
        #expect(res == "ok")
        #expect(page.eval("video.playbackRate").toDouble() == 1.75)
    }
}

struct LiteVideoTimestampTests {
    private func makeWatchURL(host: String, query: [URLQueryItem]) -> URL {
        var c = URLComponents()
        c.scheme = "https"
        c.host = host
        c.path = "/watch"
        c.queryItems = query
        return c.url!
    }

    @Test func withTimestampAppliesAndReplacesOnYouTube() {
        let mobile = makeWatchURL(host: "m.youtube.com", query: [.init(name: "v", value: "abc123XYZ00"), .init(name: "app", value: "m")])
        let stamped = LiteVideo.withTimestamp(145, appliedTo: mobile)
        #expect(stamped.absoluteString.contains("t=145s"))

        let withOld = makeWatchURL(host: "www.youtube.com", query: [
            .init(name: "v", value: "abc123XYZ00"), .init(name: "start", value: "10"), .init(name: "t", value: "20s")
        ])
        let replaced = LiteVideo.withTimestamp(300, appliedTo: withOld)
        #expect(replaced.absoluteString.contains("t=300s"))
        #expect(!replaced.absoluteString.contains("start=10"))
        #expect(!replaced.absoluteString.contains("t=20s"))

        #expect(LiteVideo.withTimestamp(0, appliedTo: mobile) == mobile)
        let other = makeWatchURL(host: "example.com", query: [.init(name: "v", value: "123")])
        #expect(LiteVideo.withTimestamp(90, appliedTo: other) == other)
    }
}
