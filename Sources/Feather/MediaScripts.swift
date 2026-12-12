import WebKit

/// Page scripts for video: keeping Picture in Picture open through YouTube ads,
/// mirroring YouTube captions into PiP, controlling playback speed, and finding the
/// stream behind a video so it can be downloaded or given subtitles.
enum MediaScripts {
    static let pipMessage = "featherPiP"

    /// Kept empty so Feather doesn't inject video hooks or a buffered PerformanceObserver into
    /// every frame of every website. `pipKeeper` is injected on demand when PiP is started, and
    /// `videoProbe` reads `performance.getEntriesByType('resource')` on demand when downloading.
    static var userScripts: [WKUserScript] { [] }

    /// When an ad starts, YouTube swaps the video's source and sets `disablePictureInPicture`,
    /// which closes the floating window. This keeps that flag off, mirrors YouTube's HTML
    /// captions into a native VTTCue TextTrack while in PiP so macOS displays subtitles in the
    /// floating window, and if the window still closes during an ad or a source swap, asks
    /// Feather to reopen it (see PiPKeeper). Closing the window yourself while the main video
    /// plays leaves it closed. Idempotent so it can be injected on demand when PiP is activated.
    static let pipKeeper = #"""
    (() => {
      const guardKey = Symbol.for('feather.pipKeeper');
      if (window[guardKey]) return;
      Object.defineProperty(window, guardKey, { value: true });

      const desc = Object.getOwnPropertyDescriptor(HTMLVideoElement.prototype, 'disablePictureInPicture');
      if (desc && desc.configurable) {
        Object.defineProperty(HTMLVideoElement.prototype, 'disablePictureInPicture',
          { configurable: true, enumerable: desc.enumerable, get() { return false; }, set() {} });
      }
      const setAttribute = Element.prototype.setAttribute;
      Element.prototype.setAttribute = function (name, value) {
        if (this instanceof HTMLVideoElement && String(name).toLowerCase() === 'disablepictureinpicture') return;
        return setAttribute.call(this, name, value);
      };

      let wanted = null, swappedAt = 0;
      const post = m => window.webkit?.messageHandlers?.featherPiP?.postMessage(m);
      // WebKit's presentation mode is the truth; pictureInPictureElement can go stale.
      const inPip = v => 'webkitPresentationMode' in v
        ? v.webkitPresentationMode === 'picture-in-picture' : document.pictureInPictureElement === v;

      // Mirror YouTube's DOM captions into a native VTTCue TextTrack while in PiP.
      const isYT = /(^|\.)youtube\.com$/.test((location && location.hostname || '').toLowerCase());
      const ytPipTrackKey = Symbol.for('feather.ytPipTrack');
      let captionObserver = null, captionTimer = null, lastCaption = '', captionVideo = null;

      const readYouTubeCaption = () => {
        const container = document.querySelector('.ytp-caption-window-container') || document.querySelector('.caption-window');
        if (!container) return '';
        const lines = container.querySelectorAll ? [...container.querySelectorAll('.caption-visual-line')] : [];
        if (lines.length > 0) {
          return lines
            .map(line => [...(line.querySelectorAll ? line.querySelectorAll('.ytp-caption-segment') : [])]
              .map(s => (s.textContent || '').trim()).filter(Boolean).join(' '))
            .filter(Boolean)
            .join('\n');
        }
        const segs = container.querySelectorAll ? [...container.querySelectorAll('.ytp-caption-segment')] : [];
        if (segs.length > 0) {
          return segs.map(s => (s.textContent || '').trim()).filter(Boolean).join('\n');
        }
        return (container.textContent || '').trim();
      };

      const clearTrackCues = track => {
        if (!track || !track.cues) return;
        for (const cue of [...track.cues]) {
          try { track.removeCue(cue); } catch (e) {}
        }
      };

      const getPipTrack = v => {
        if (v[ytPipTrackKey]) return v[ytPipTrackKey];
        if (typeof v.addTextTrack !== 'function') return null;
        const track = v.addTextTrack('captions', 'YouTube Captions', '');
        track.mode = 'disabled';
        v[ytPipTrackKey] = track;
        return track;
      };

      const syncYouTubeCaption = () => {
        if (!captionVideo || !inPip(captionVideo)) return;
        const track = getPipTrack(captionVideo);
        if (!track) return;
        track.mode = 'showing';
        const text = readYouTubeCaption();
        const now = isFinite(captionVideo.currentTime) ? captionVideo.currentTime : 0;
        const activeCue = track.cues && track.cues.length > 0 ? track.cues[0] : null;
        const cueOutOfRange = activeCue && (now < activeCue.startTime || now > activeCue.endTime - 1);
        if (text === lastCaption && !cueOutOfRange) return;
        lastCaption = text;
        clearTrackCues(track);
        if (!text || typeof VTTCue === 'undefined') return;
        const end = Math.max(now + 30, isFinite(captionVideo.duration) ? captionVideo.duration + 10 : now + 60);
        try {
          track.addCue(new VTTCue(Math.max(0, now - 0.1), end, text));
        } catch (e) {}
      };

      const stopYouTubeCaptions = () => {
        if (captionObserver) { try { captionObserver.disconnect(); } catch (e) {} captionObserver = null; }
        if (captionTimer !== null) {
          if (typeof clearInterval === 'function') { try { clearInterval(captionTimer); } catch (e) {} }
          captionTimer = null;
        }
        if (captionVideo && captionVideo[ytPipTrackKey]) {
          clearTrackCues(captionVideo[ytPipTrackKey]);
          captionVideo[ytPipTrackKey].mode = 'disabled';
        }
        captionVideo = null;
        lastCaption = '';
      };

      const startYouTubeCaptions = v => {
        if (!isYT) return;
        stopYouTubeCaptions();
        captionVideo = v;
        lastCaption = '';
        syncYouTubeCaption();
        const root = document.querySelector('#movie_player')
          || document.querySelector('.html5-video-player')
          || document.body
          || document.documentElement;
        if (root && typeof MutationObserver !== 'undefined') {
          captionObserver = new MutationObserver(syncYouTubeCaption);
          try { captionObserver.observe(root, { childList: true, subtree: true, characterData: true }); } catch (e) {}
        }
        captionTimer = setInterval(syncYouTubeCaption, 250);
      };

      const swapped = e => {
        swappedAt = Date.now();
        if (wanted && e.target === wanted) post(`debug ${e.type}`);
      };
      document.addEventListener('emptied', swapped, true);
      document.addEventListener('loadstart', swapped, true);
      const changed = e => {
        const v = e.target;
        if (!(v instanceof HTMLVideoElement)) return;
        post(`debug ${e.type} mode=${v.webkitPresentationMode} wanted=${v === wanted}`);
        if (inPip(v)) {
          wanted = v;
          post('entered');
          startYouTubeCaptions(v);
          return;
        }
        if (v !== wanted) return;
        stopYouTubeCaptions();
        const ad = document.querySelector('.html5-video-player.ad-showing');
        if (ad || Date.now() - swappedAt < 3000) {
          post('restore');
        } else {
          post('left');
          wanted = null;
        }
      };
      document.addEventListener('webkitpresentationmodechanged', changed, true);
      document.addEventListener('enterpictureinpicture', changed, true);
      document.addEventListener('leavepictureinpicture', e => setTimeout(() => changed(e), 0), true);

      const currentPip = [...document.querySelectorAll('video')].find(inPip);
      if (currentPip) {
        wanted = currentPip;
        startYouTubeCaptions(currentPip);
      }
    })();
    """#
}

extension MediaScripts {
    /// Describes this frame's main video (playing beats paused, bigger beats smaller), reads any
    /// HLS/DASH playlists from the browser's existing resource timing list on demand, and
    /// remembers the video for the subtitle and playback speed scripts below.
    static let videoProbe = #"""
    const videos = [...document.querySelectorAll('video')].filter(v => v.offsetWidth > 0 && v.offsetHeight > 0);
    const area = v => v.offsetWidth * v.offsetHeight;
    const video = videos.find(v => !v.paused) || videos.sort((a, b) => area(b) - area(a))[0];
    if (!video) return JSON.stringify({ score: 0 });
    window[Symbol.for('feather.video')] = video;
    const streams = [];
    try {
      for (const e of performance.getEntriesByType('resource')) {
        if (/\.(m3u8|mpd)([?#]|$)/i.test(e.name) && !streams.includes(e.name)) streams.push(e.name);
      }
    } catch (e) {}
    const kinds = ['subtitles', 'captions', 'forced', ''];
    const tracks = [...(video.textTracks || [])].map((t, i) => ({ index: i, label: t.label, language: t.language,
      kind: t.kind, showing: t.mode === 'showing' })).filter(t => kinds.includes(t.kind));
    return JSON.stringify({ score: area(video) + (video.paused ? 0 : 1e9), src: video.currentSrc || video.src || '',
      streams, title: document.title, page: location.href,
      userAgent: navigator.userAgent, playbackRate: video.playbackRate || 1, tracks });
    """#

    /// Shows subtitle track `index` (-1 = none) of the video found by videoProbe.
    static let showTrack = #"""
    const video = window[Symbol.for('feather.video')];
    if (!video) return 'none';
    const kinds = ['subtitles', 'captions', 'forced', ''];
    [...video.textTracks].forEach((t, i) => { if (kinds.includes(t.kind)) t.mode = i === index ? 'showing' : 'disabled'; });
    return 'ok';
    """#

    /// Adds `cues` ([start, end, text]) as a new subtitle track named `label` and shows it.
    static let addCues = #"""
    const video = window[Symbol.for('feather.video')];
    if (!video) return 'none';
    [...video.textTracks].forEach(t => { if (t.mode === 'showing') t.mode = 'disabled'; });
    const track = video.addTextTrack('subtitles', label, '');
    for (const [start, end, text] of cues) track.addCue(new VTTCue(start, end, text));
    track.mode = 'showing';
    return 'ok';
    """#

    /// Sets playback speed (`rate`) on the probed video (or the main visible video in this frame).
    static let setPlaybackRate = #"""
    let video = window[Symbol.for('feather.video')];
    if (!video || !document.contains?.(video)) {
      const videos = [...document.querySelectorAll('video')].filter(v => v.offsetWidth > 0 && v.offsetHeight > 0);
      const area = v => v.offsetWidth * v.offsetHeight;
      video = videos.find(v => !v.paused) || videos.sort((a, b) => area(b) - area(a))[0];
    }
    if (!video) return 'none';
    video.playbackRate = rate;
    return 'ok';
    """#
}

/// Receives PiP keeper messages to update toolbar state and reopen the floating window when needed.
final class PiPKeeper: NSObject, WKScriptMessageHandler {
    static let shared = PiPKeeper()

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        debugLog("pip \(message.body) from \(message.frameInfo.request.url?.absoluteString ?? "-")")
        guard let action = message.body as? String, let webView = message.webView,
              let tab = BrowserWindowController.all.first(where: { $0.webView === webView }) else { return }
        switch action {
        case "entered":
            tab.setPictureInPictureActive(true)
        case "left":
            tab.setPictureInPictureActive(false)
        case "restore":
            tab.setPictureInPictureActive(false)
            tab.restorePictureInPicture(in: message.frameInfo)
        default:
            break
        }
    }
}
