# Changelog

## 0.2.3 (2026-12-12)
Video & Picture in Picture polish, Bookmark Manager, and `BrowserWindowController` modularization.

### Added
- **YouTube subtitles in Picture in Picture:** mirrors active YouTube captions into a native `VTTCue` `TextTrack` while in PiP so macOS displays subtitles inside the floating window (and clears/disables the track when leaving PiP to prevent duplicate inline captions).
- **Volume control on mobile YouTube in Eco Mode:** injects a mute button and volume slider into the `m.youtube.com` player bar, synced two-way with `<video>` and persisted across videos.
- **Playback speed control:** `0.5×`–`2.5×` speed menu in the Video toolbar group (`speedometer` button) and **View ▸ Playback Speed**, working across desktop, mobile YouTube, and embedded iframe players.
- **Active PiP button state:** highlights the toolbar PiP button and swaps to `pip.exit` while a video in the current tab is floating in PiP.
- **Bookmark Manager window (Bookmarks ▸ Manage Bookmarks…, ⌥⌘B):** live search, folder filter, title/URL editing, bulk move to folder, bulk delete, new folder creation, and one-click duplicate cleanup.
- **Expanded test suite (228 tests):** added JavaScriptCore and unit tests for YouTube PiP caption mirroring, mobile YouTube volume controls, playback speed, Eco timestamp preservation, Twitch Eco Mode, YouTube post-ad unmuting, and Bookmark Manager helpers.

### Changed
- **Preserve YouTube playback timestamp when toggling Eco Mode:** reads `video.currentTime` before switching between desktop and mobile YouTube (or bypassing Eco) and appends `t=<seconds>s` so playback resumes where you left off.
- **Modularized `BrowserWindowController`:** split Eco Memory, Media/PiP, and Toolbar logic into focused extensions (`BrowserWindowController+EcoMemory.swift`, `+Media.swift`, `+Toolbar.swift`).

### Fixed
- **Eco Mode YouTube black screen:** `ensureMobileVolumeControl()` now checks `getComputedStyle(hostEl).position` instead of inline style so it never overwrites `#movie_player`'s CSS `position: absolute`.
- **Eco Mode Twitch ad stalls:** removed `invisibleMediaAutoplayNotPermitted` from Eco Mode preferences and scoped MSE `SourceBuffer` eviction to YouTube so Twitch ad transitions start immediately.
- **YouTube return video staying muted after ads:** calls `player.unMute?.()` and re-applies unmute during a short post-ad window if YouTube restores its stale muted state on source swap (cancelled immediately on any user click or key press).
- **`ShieldsAllowlistTests.rulesCompile()` sandbox isolation:** uses a temporary `WKContentRuleListStore` directory instead of writing to the shared user WebKit store.

## 0.2.2 (2026-11-23)
Eco Memory Mode and WebKit memory/CPU overhead fixes (see [docs/RELEASE-0.2.2.md](docs/RELEASE-0.2.2.md) for full release notes).

### Added
- **Eco Memory Mode** toolbar button (leaf icon beside Home), **View ▸ Eco Memory Mode (⌥⌘E)**, and **Settings ▸ Eco Memory Mode**. Off by default (standard `v0.2.1` behavior). When turned on:
  - **Auto-mobile guard (>500 MB):** Monitors every awake tab's `WebContent` physical memory footprint every 15 seconds; any webpage exceeding 500 MB automatically tears down its desktop process and switches to its mobile version (`m.<domain>` if available, otherwise Mobile Safari User-Agent).
  - Switches YouTube (`/watch`, `/shorts`, `/live`, `youtu.be`) and Twitch (`twitch.tv/<channel>`, `/videos/<id>`) immediately to lightweight Mobile Web (`m.youtube.com` / `m.twitch.tv`), evicts played MSE video buffers older than 10 s, prunes heavy non-player DOM bloat, and resets `WebContent` between videos/channels to stop SPA memory leaks.
  - Right-click the Eco button (or use **View ▸ Open Full Page (Bypass Eco)**) to open the desktop page for a single tab without turning Eco off globally; turning Eco off restores desktop pages automatically.
  - Immediately sleeps idle background tabs, lowers background sleep to 30 seconds, trims WebKit's memory cache, tears down `WebContent` processes immediately via `_close`, and enables stricter WebKit media/scheduling preferences.
- **Live memory pill on the tab strip:** Rounded status badge on the right edge of the tab strip showing the active tab's memory footprint (green / amber / red dot), with full browser stats on hover and click-to-trim.

### Changed
- **No unconditional per-frame video scripts:** `streamWatcher` (`PerformanceObserver`) is replaced with on-demand `performance.getEntriesByType('resource')` lookup when downloading video; `pipKeeper` is injected on demand when PiP is triggered.
- **Host-scoped scripts:** YouTube ad-muting script only injects on `youtube.com`, and the add-on install script only injects on `addons.mozilla.org`.

### Fixed
- **Muted autoplaying videos kept background tabs awake forever:** silent `<video>` loops (e.g. CNN, Reddit, news sites) are now ignored by tab sleep unless in Picture in Picture.
- **Closed tabs held `WebContent` processes longer than necessary:** `WKWebView` teardown now detaches delegates, removes scripts/handlers, and calls `_close`.
- **Bookmarks bar `»` showed all bookmarks:** now hides when everything fits and lists only spilled-over items.
- **Toolbar buttons overflowed on narrow windows:** shrunk address bar (`80–360 pt`) and raised visibility priority on Bookmark (☆), Downloads, Extensions, and Shields so they stay visible at any window size.
- **Bookmark folder popup drag-out:** fixed `NSDragOperation` empty check in `FolderPopup.swift`.

## 0.2.0 (2026-11-01)
The first public release.

### Added
- **214 tests (from 127),** now covering the address bar, tracking removal, HTTPS upgrades, what
  Shields blocks (Amazon, YouTube and GitHub keep working), navigation decisions, downloads, history,
  and the Picture in Picture and YouTube ad scripts, run in JavaScriptCore against a fake page.
- **Feather's own tab strip** replaces macOS window tabs: fixed-width tabs from the left that shrink
  only when full (then a » list), narrow pinned tabs with a site badge, Chrome-style groups (colored
  label, tint and line; click the label to collapse), × and middle-click to close, drag to reorder,
  drag off to a new window or onto another window, ⌘1–9 and ⌃Tab, and ⌘W closes the tab (⇧⌘W the
  window). Only the selected tab's page is in the window, so WebKit throttles the others.
- **Inspect Element** and View ▸ Show Web Inspector (⌥⌘I), turned on in Settings ▸ Developer, for
  reading a page's console when something breaks. It also applies to tabs already open.
- **More debug logging** when Feather runs with `FEATHER_DEBUG=1`: every page request, each response
  saved as a download, each failed load and each page crash, to track down pages that fail only
  sometimes (such as amazon.ca's cart).
- **One bookmark bar per window** instead of one per tab, which saves memory with many tabs.
- **Pin Tab** in a tab's right-click menu, with Add Tab to Group and the usual close commands. Pinned
  tabs are narrow (about 3 letters) at the left, survive Close Other Tabs, ask before closing, and are
  restored.
- **Saved tab groups,** like Chrome's and Brave's. Make a group from the window's tabs or the
  current tab, with a name and one of 8 colors (Tab Groups menu). Groups show as colored chips at
  the left of the bookmark bar: click one to bring its tabs forward or reopen them in a new window,
  asleep except the first; right-click to rename, recolor, open in a new window, close or delete.
  Grouped tabs show the group's colored dot before their title. Groups are saved in
  `tab-groups.json` and keep up with their open tabs.
- **Download Video (⌥⌘S)**, next to the PiP button. It saves plain video files and HLS streams
  while they play, including streams behind a `blob:` player such as hls.js, with the site's cookies.
  It refuses encrypted, DRM and DASH streams with a message that says why.
- **Subtitles button:** turns the video's own subtitle tracks on or off, and loads `.srt` and `.vtt`
  files onto any video (View ▸ Load Subtitle File…).
- **Find on page:** ⌘F, ⌘G / ⇧⌘G, Esc. (#1)
- **Address bar suggestions** from history and bookmarks. Optional search-engine suggestions are off
  by default. (#2)
- **Reopen closed tab (⇧⌘T)**, up to 20 tabs with their back/forward history. (#3)
- **Restore last session** on launch. Background tabs load only when clicked, and History ▸ Reopen
  Last Session is there when automatic restore is off. (#3)
- **Settings window (⌘,):**
  - Search engine (5 presets or custom) and home page.
  - Tab sleep timer.
  - Shields, HTTPS-Only, suggestions and session restore.
  - Sites with Shields off.
  - A "Make Feather the Default Browser" button. (#4)
- **Downloads window (⌥⌘L):** progress, cancel, Show in Finder, open, and a list of the last 50 downloads;
  a toolbar button appears while downloading. Private-window downloads aren't saved to the list. (#5)
- **Per-site Shields** from the toolbar shield button, covering subdomains. (#6)
- **Tab sound indicator (🔊) and Mute Tab (⌃⌘M, 🔇),** also available to extensions. (#7)
- **App icon and an About panel** showing the Feather, WebKit and macOS versions. (#9)

### Changed
- **Web cache is capped at 500 MB** (Settings ▸ Web cache limit, 250 MB to 5 GB). Every 2 minutes
  Feather drops cached video, audio and large images, which were about 80% of the cache. It keeps
  scripts, styles and fonts at any size, and keeps a cache only for your 20 most visited sites and
  open tabs. On a real profile the cache went from 781 MB to 55 MB. Cookies and site storage are
  never touched.
- **History keeps the last 7 days.**
- **Tabs sleep after 5 minutes** in the background (was 10).
- **No back/forward page cache:** going Back reloads the page instead of keeping old pages in memory.
  Also smaller audio buffers during video and slower timers on hidden pages.
- **The PiP button sits next to Home**, at the top left.
- **The release build is optimized for size** (`-Osize`, dead stripping): the binary is 12% smaller.
- **Builds:** they work with only the Command Line Tools (native SwiftPM build system, Swift Testing
  instead of XCTest) and on ExFAT drives.
- **Size:** the app binary is stripped, keeping the app at about 1 MB including its icon.

### Fixed
- **Removing tracking parameters could change the rest of a link.** On a link with `utm_source`
  or `fbclid`, other parameters were re-encoded: `%2B` (a plus sign) became `+`, which servers read
  as a space, so a search for "c++" or a sign-in redirect could break. They now pass through as sent.
- **Typing a router's or printer's address failed.** `192.168.1.1` or `printer.local` opened over
  HTTPS, which those devices rarely serve. Addresses on your own network now open over HTTP, and
  `localhost.` and IPv6-mapped local addresses are no longer forced to HTTPS.
- **YouTube stopped, or Picture in Picture closed, every few minutes.** Feather skipped YouTube ads
  by jumping to their end, and YouTube answered by interrupting playback. Ads are now muted and play
  to the end. Hidden pages (a video floating in PiP over another app) no longer have their timers
  slowed to minutes, Feather retries reopening PiP for up to 20 seconds, and a tab
  with a playing or floating video never goes to sleep.
- **Picture in Picture closed when YouTube's next video started, and wouldn't reopen until a
  reload.** The floating window closed, but the browser's standard PiP state kept saying the video
  was still floating, so Feather didn't reopen it and the PiP button "opened" PiP without opening
  anything. Feather now goes by WebKit's own PiP state, reopens the window for the next video, and
  the PiP button works even when one of the page's frames never answers.
- **Twitch showed "Error #3000" when an ad ended.** Twitch's player reports each ad to Amazon's ad
  servers and fails when it can't. Twitch may now reach them; they stay blocked on every other site.
- **Restored windows put their tabs out of order.** Every tab after the first came back in reverse.
- **YouTube ads closed Picture in Picture.** YouTube turns PiP off on its player during ads. Feather
  now keeps it allowed, and reopens the floating window if an ad still closes it.
- **Clear History's "cookies and site data" signed you out of Google.** It now keeps the cookies of
  google.com, gmail.com and youtube.com (the `keepSignedIn` setting).
- **Picture in Picture was off again:** a later change set WebKit's PiP setting in a way that left it
  disabled. It's set through KVC again, verified with a headless test.
- **Picture in Picture did nothing (button and extensions):** the App Sandbox blocked the system's
  PIPAgent, so PiP requests hung silently. Feather now has an exception for that one service only.
- **PiP finds videos in embedded players** from other sites (church streams, Vimeo, YouTube embeds),
  and shows a message instead of doing nothing when PiP can't start.
- **Extensions that can't work in WebKit say so** instead of showing a blank popup. Firefox add-ons
  that need `webRequestBlocking` (like the full uBlock Origin) are flagged when you install them, when you
  click their button, and in Manage Extensions. Feather suggests uBlock Origin Lite instead.

## 0.1.0 (2026-10-10)
The first version.

### Added
- **Browsing:** native macOS tabs, an address bar that also searches, a New Tab button, a Home button, private
  windows, downloads to ~/Downloads, printing and zoom.
- **Shields:** ad and tracker blocking compiled into WebKit, YouTube ad skipping, the option to add community
  blocklists, and tracking parameters removed from links.
- **Safety:** App Sandbox, HTTPS-only mode with a warning before falling back to HTTP, fraudulent-site warnings, and
  Gatekeeper quarantine on downloads.
- **Low resource use:** idle background tabs sleep after 10 minutes, and hidden tabs sleep right away when memory
  runs low.
- **Picture in Picture** for any video, including YouTube (⌥⌘P).
- **Bookmarks:** an always-visible bookmark bar, the ☆ button and ⌘D, folders and subfolders, drag-and-drop, Move to,
  and import/export as standard HTML that keeps folders.
- **History:** a searchable history window, deleting single entries or a whole site, and Clear History by time range.
- **Sessions:** save a window's tabs under a name and restore them later.
- **Firefox extensions:** install from addons.mozilla.org ("Add to Feather"), from a `.xpi` file or from a folder;
  a permission prompt before installing; add-ons pinned to the toolbar; turn on/off, open settings, or remove.
- **Tests** for bookmarks and sessions.

### Fixed
- Picture in Picture didn't start in WebKit apps, including on YouTube.
- Crashes and security issues found in an audit.
- Bookmark drag-and-drop reliability, and the width of folder pop-ups.
