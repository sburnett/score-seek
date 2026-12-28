# score-seek — Detailed Design Document

## 1. Overview & Goals

**score-seek** is a native macOS application for musicians that synchronizes PDF sheet music with YouTube Music and YouTube audio recordings. It lets you place named, clickable markers (such as rehearsal letters, measure numbers, or movement starts) directly onto pages of a score while listening, then jump instantly to any point in the recording and score during study and practice.

### Core Workflow
1. Import a sheet music PDF into your library (referenced in place on disk).
2. Attach one or more **Recordings** from YouTube Music or YouTube—each recording consisting of one or more ordered **Tracks** (e.g., four separate movement tracks from a YouTube Music album, or a single full-symphony YouTube video).
3. Play the recording while reading the score. Drop markers directly onto the PDF page to record the active track and playback timestamp, giving each marker a name (e.g., `A`, `14`, `Mvt II`, `Coda`).
4. Click any marker on the PDF to seek playback to that moment, or select a marker from the central sidebar list to jump **both** the PDF view and audio playback.
5. Add additional recordings of the same piece and bind existing score markers to the new performance's timestamps—enabling instant side-by-side comparison across interpretations.

### v1 Goals
- Native macOS experience built with **Swift, SwiftUI, `PDFKit`, and `WKWebView`** targeting macOS 14+ (Sonoma/Sequoia), built via an Xcode project as a non-sandboxed personal app.
- Persistent signed-in **YouTube Music** playback (ad-free with YouTube Premium) plus standard **YouTube** URL support, controlled from a compact native playback bar with a toggleable web player drawer.
- **Multi-recording, multi-track architecture** where markers belong to the score and timestamps belong to each recording.
- Responsive practice tools: active marker highlighting, toggleable auto-follow PDF scrolling, pitch-preserving playback speed (`0.5x–1.5x`), quick skip (`±5s`, prev/next marker), keyboard shortcuts, automatic multi-track progression, and seamless recording switching.
- Human-readable JSON persistence in a configurable folder for straightforward backup and sync (e.g., iCloud Drive or git).

### Explicitly Deferred from v1
- Local audio files (MP3, M4A, WAV, FLAC).
- A–B looping between markers.
- Multiple timestamps per marker for musical repeats (in v1, model repeats by placing an additional marker such as `A (2nd time)`).
- Multi-window score viewing (v1 uses a single main window with a quick score switcher to avoid overlapping audio sessions).
- Mac App Store sandboxing and distribution.

---

## 2. User Experience & Interaction Design

### 2.1 Main Window Layout

The application uses a single main window structured with a collapsible left sidebar, a full-height PDF viewport, a compact bottom playback bar, and a toggleable YouTube Music web drawer.

```text
+---------------------------------------------------------------------------------+
| [Sidebar] [Score Switcher v]   [Add Marker] [Follow]   [1p|Cont|2p] [- 100% +]  |
+----------------------+----------------------------------------------------------+
| [Markers | Library]  |                                                          |
| [Search markers... ] |                     PDF Score Viewport                   |
|                      |                                                          |
| v I. Allegro         |              +-------+                                   |
|  * [A]  p.1  T1 0:18 |              |   A   |  <-- Mapped (solid, active ring)  |
|    [B]  p.3  T1 1:42 |              +-------+                                   |
|    [C]  p.5  Unmapped|                                                          |
|                      |                     + - - - +                            |
| v II. Adagio         |                     :   C   :  <-- Unmapped (orange)     |
|    [1]  p.12 T2 0:04 |                     + - - - +                            |
|                      |                                                          |
| [+ Section]          |                                                          |
+----------------------+----------------------------------------------------------+
| [Recording: Karajan 1963 v] [Track: 1/4 Allegro v] [1.0x v] [Web Player Drawer] |
| [|<] [-5s] [ > / || ] [+5s] [>|]  01:42 [====*--------------] 14:20             |
+---------------------------------------------------------------------------------+
```

When the **Web Player Drawer** is toggled open, it slides in as a resizable right-side panel (or sheet/split drawer) displaying the live `WKWebView` pointed at YouTube Music or YouTube, paired with a slim action bar at its top (`[Back] [URL / Home] [+ Add Current Track] [+ Add Current Album/Playlist]`).

Drag the inner edge of the sidebar or the drawer to resize it, or double-click the edge to restore the standard width. Widths are remembered between launches, and are limited so that the score always keeps some space. If the window is too narrow for both panels, the drawer shrinks first, then the sidebar.

### 2.2 Score Library & PDF Management
- **Library View**: Accessible by toggling the left sidebar to **Library** or via the toolbar **Score Switcher** popover. Lists all scores with title, composer (optional), recording count, and marker count.
- **Adding a Score**: Choose a PDF via `NSOpenPanel` (or drag-and-drop a PDF onto the window). Creates a new `Score` whose default title is the PDF filename without extension.
- **PDF Viewing**: Pages are always shown in a single, continuously scrolling column, the only layout that suits auto-follow. Each score remembers its last zoom level, last viewed page, and active recording.
- **Broken PDF Link Recovery**: Because PDFs are referenced in place via macOS file bookmarks (plus a human-readable fallback path), renaming or moving a PDF on the same volume continues to work transparently. If the file cannot be resolved (e.g., deleted or synced to another Mac), the PDF viewport displays an inline recovery state with a **"Relocate PDF…"** button that re-links the bookmark without losing any recordings or markers.

### 2.3 Adding & Managing Recordings and Tracks

A score can have any number of **Recordings** (e.g., `"Karajan / BPO (1963)"`, `"Bernstein / NYP"`). Each recording contains an ordered list of **Tracks**.

Two first-class import workflows are supported:
1. **Browse in Embedded YouTube Music Drawer**:
   - Open the Web Player Drawer, sign in to YouTube Music (persisted across launches), and search/navigate normally.
   - Click **"+ Add Current Track"** to append the currently playing/viewed track to the active recording (or create a new recording if none exists).
   - Click **"+ Add Current Album/Playlist"** when viewing an album or playlist page in YouTube Music to extract all tracks in order and populate a new (or active) recording in one step.
2. **Paste URL**:
   - Open the **"Add Recording / Track from URL…"** sheet (`⌘U` or from the Recording menu).
   - Paste any supported URL:
     - Single YouTube Music track (`https://music.youtube.com/watch?v=...`)
     - Single YouTube video (`https://www.youtube.com/watch?v=...` or `https://youtu.be/...`)
     - YouTube Music album/playlist or YouTube playlist (`list=...`)
   - For single tracks, metadata (title/duration) is resolved and added immediately. For albums/playlists, the app extracts the ordered track list and presents a quick confirmation preview where the user can name the recording and optionally trim unwanted tracks (e.g., bonus tracks or applause) before saving.

A lightweight **Manage Recordings** popover/sheet allows renaming recordings, adding/removing/reordering tracks within a recording, or deleting a recording.

### 2.4 Marker Placement, Visuals & Editing

#### Placement & Naming
- **Trigger**:
  - **Option-drag** a rectangle anywhere on a PDF page, **or**
  - Toggle **"Add Marker" mode** in the toolbar (`A`) so a plain drag on empty PDF space draws a marker.
  - A click without a drag places a default-sized rectangle (24×24 pt).
- **Timestamp Capture**: On **mouse-down**, before the rectangle is drawn, the app captures the current `(trackId, currentTime)` if the active recording is playing, so time spent drawing doesn't delay the timestamp. While paused, or if no recording is active yet, the marker is created unmapped. This supports marking up a whole score first and syncing it afterwards.
- **Inline Naming Popover**: Anchors to the newly drawn marker on mouse-up with a focused text field, prefilled with any text the PDF has inside the rectangle (e.g., a printed rehearsal letter):
  - Pressing **Return** saves the marker. Leaving the text empty assigns a smart auto-label (incrementing the previous marker's pattern: e.g., `A` → `B`, `14` → `15`, or `M1` → `M2`).
  - Pressing **Escape** cancels placement and removes the draft marker.
  - Optional section picker inside the popover defaults to the section of the preceding marker.

#### Visual Representation on the PDF
- Markers render as **translucent tinted rectangles with no text**, so they can sit on top of printed text such as rehearsal letters. Labels appear in the sidebar and in the hover tooltip.
- **Visual states**:
  - **Mapped (active recording)**: Light accent-color tint with a thin solid border.
  - **Active (currently playing / most recently passed)**: Stronger accent-color tint with a thick border.
  - **Unmapped (not yet timestamped for the active recording)**: Orange tint with a dashed border (visible against grayscale scores, and distinct from the default blue accent with red/green color blindness), signaling that the marker exists on the score (e.g., from another recording) and can be synced to the active recording.
- **Sizing**: Rectangles are fixed to the page and scale with zoom.

#### Seeking & Multi-Recording Syncing
- **Clicking a mapped marker**: Seeks playback to the marker's `(trackId, timeSeconds)` while **preserving the current play/pause state** (if paused, playback moves to that timestamp and remains paused; if playing, playback continues from the new timestamp).
- **Binding an unmapped marker**:
  - **Option-click** an unmapped marker (or normal-click it while **Add/Sync Marker mode** is active and the recording is playing) to immediately bind it to the active recording's current `(trackId, currentTime)`.
  - Normal-clicking an unmapped marker in Add/Sync Marker mode while paused shows a hint instead, so stray clicks while marking up a score don't assign bogus times. Option-click works even while paused.
- **Re-stamping a mapped marker**: **Option-click** overwrites its timestamp with the current time. While Option is held over a mapped marker, the cursor becomes an arrow with a clock badge as a warning, in place of the move/resize cursors (Option-drag still moves or resizes). It is only shown when a stamp is possible, e.g., not during an ad.
  - This makes syncing a second recording effortless: play the new recording and click each orange marker on the score as the music arrives at it.
  - Normal-clicking an unmapped marker outside Sync/Add mode does not accidentally overwrite anything; it shows a subtle hint tooltip (`Option-click to bind to current time`).

#### Repositioning & Fine-Tuning
- **Reposition / Resize**: While in **Add/Edit Marker mode**, or with **Option** held at any time, drag the middle of a marker to move it, or an edge or corner to resize it. The cursor shows which of these a drag would do, except when holding Option over a mapped marker (see below).
- **Right-Click Context Menu / Inspector Popover**:
  - **Rename / Change Section**
  - **Nudge Timestamp** (for active recording): `-1.0s`, `-0.5s`, `+0.5s`, `+1.0s`, or direct numeric `mm:ss.d` entry.
  - **Re-stamp to Current Time**: Updates the active recording's timestamp for this marker to the current playback position. Asks for confirmation, showing the old and new times; the new time is the one when the item was chosen, not when it was confirmed. Binding an unmapped marker and Option-click re-stamping don't ask.
  - **Clear Timestamp (This Recording)**: Unmaps the marker for the active recording without deleting it from the score or other recordings. Asks for confirmation.
  - **Delete Marker**: Removes the marker from the score (and all recordings), with Undo (`⌘Z`) support.

#### Rehearsal Markers
- Selecting the sidebar's **Rehearsal** tab turns on **rehearsal mode**; leaving the tab turns it off. Hiding the sidebar doesn't change it, so the score shows a pink "Rehearsal Mode" badge.
- Rehearsal markers are places to practice. They have a label and optional notes, but no section, and no timestamps in any recording. Playback, auto-follow and next/previous marker ignore them.
- They are only visible in rehearsal mode: a pink tint with a solid bar along the left side, which tells them apart from main markers when the accent color is also pink.
- Main markers stay visible and work as usual. They are drawn above rehearsal markers, which can cover whole passages.
- In rehearsal mode, drawing a rectangle creates a rehearsal marker. Clicking one opens its editor. Moving, resizing and Undo work as for main markers.
- The tab lists them in score order. Clicking a row scrolls the PDF without affecting playback.

### 2.5 Central Marker List
- Located in the left sidebar (with a quick search/filter field for rehearsal marks).
- **Ordering**: Always ordered by **score position** (`pageIndex` ascending, then top-to-bottom `y`, then left-to-right `x`). This guarantees a consistent order even when one recording splits a symphony into four movement tracks and another recording is a single continuous video.
- **Optional User-Defined Sections**: Users may optionally create score-level **Sections** (e.g., `"I. Allegro con brio"`, `"II. Marcia funebre"`) and assign markers to them. Sections act as collapsible headers in the sidebar.
- **Row Display**: Shows marker label (in a rectangle with the same colors and border style as the marker on the score), page number (`p.12`), active-recording track badge (shown when the active recording has multiple tracks, e.g., `T2`), and formatted timestamp (`04:18`)—or a dimmed `Unmapped` indicator.
- **Selection Behavior**: Clicking a row scrolls/turns the PDF to center the marker (with a brief visual highlight pulse) **and** seeks audio to the marker's timestamp if mapped in the active recording (preserving play/pause state).

### 2.6 Playback, Auto-Follow & Recording Switching
- **Active Marker Tracking**: During playback, the app continuously identifies the active marker for the active recording: among markers mapped to the current `trackId`, the marker with the greatest `timeSeconds <= currentTime + 0.15s`. Both the PDF marker and the sidebar row highlight automatically.
- **Auto-Follow Mode (Toggleable)**:
  - When enabled, each change of active marker during playback scrolls the PDF so that the active marker is visible, along with the next marker on the same track where possible:
    - If both are already visible, the PDF stays put. Otherwise it scrolls to fit both, with the upper one about 10% from the top.
    - If both can't fit, the active marker goes about 10% from the top, to show as much upcoming music as possible.
    - If there is no next marker, or it is earlier in the score (a repeat), the PDF scrolls only if the active marker is not already in the upper third.
  - If the user manually scrolls away, auto-follow does not aggressively fight the scroll; it resumes on the next active-marker transition (or can be toggled off with `F`).
- **Automatic Multi-Track Progression**:
  - When the active track finishes, `score-seek` intercepts YouTube Music's own autoplay/queue and automatically loads and plays the next track in the active recording.
  - Clicking a marker that belongs to a different track within the active recording automatically switches tracks and seeks to the target timestamp.
- **Seamless Recording Switching**:
  - When switching from Recording A to Recording B, the app identifies the currently active marker (or, if none is active, the nearest preceding marker in score order that has a timestamp in Recording B) and seeks Recording B to that marker's `(trackId, timeSeconds)`, preserving play/pause state.
  - If Recording B has no mapped markers yet, it loads Recording B's Track 1 at `0:00`.

### 2.7 Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Space` | Play / Pause (when not typing in a text field) |
| `←` / `→` | Skip backward / forward 5 seconds |
| `⇧←` / `⇧→` | Fine skip backward / forward 1 second |
| `[` / `]` | Jump to previous / next mapped marker |
| `A` | Toggle Add / Sync Marker mode |
| `F` | Toggle Auto-Follow PDF scrolling |
| `W` | Toggle YouTube Music Web Player Drawer |
| `⌘F` | Focus Marker List search field |
| `Esc` / `Return` | In the Marker List search field: return focus to the score |
| `⌘U` | Add Recording / Track from URL |
| `⌘+` / `⌘-` / `⌘0` | Zoom In / Zoom Out / Fit Width |
| `⌘Z` / `⇧⌘Z` | Undo / Redo marker edits |

---

## 3. System Architecture

### 3.1 High-Level Component Diagram

```text
+-----------------------------------------------------------------------------+
|                              SwiftUI App Layer                              |
|  MainWindowView  |  SidebarView  |  PlaybackBarView  |  YouTubeDrawerView   |
+------------------+---------------+-------------------+----------------------+
          |                 |                 |                   |
          v                 v                 v                   v
+-----------------------------------+   +-------------------------------------+
|      ScoreSessionController       |   |            LibraryStore             |
| (@Observable @MainActor)          |   | (@Observable @MainActor)            |
| - Active Score / Recording        |<->| - Score index & per-score JSON I/O  |
| - Active marker resolution        |   | - macOS URL bookmark resolution     |
| - Auto-follow coordination        |   | - UndoManager integration           |
| - Recording-switch sync           |   | - Configurable library folder       |
+-----------------+-----------------+   +-------------------------------------+
                  |
       +----------+----------+
       |                     |
       v                     v
+--------------------+  +-----------------------------------------------------+
|   PDFScoreView     |  |                WebPlaybackEngine                    |
| (NSViewRepresent.) |  | (@Observable @MainActor)                            |
| - Custom PDFView   |  | - Persistent WKWebView (always window-attached)     |
| - MarkerOverlay    |  | - WKUserScript (score-seek-bridge.js)               |
| - Norm. coords     |  | - Cross-track seek state machine                    |
| - Option-drag /    |  | - Track-end interception & auto-advance             |
|   drag / popover   |  | - URL & DOM playlist/album extractor                |
+--------------------+  +-----------------------------------------------------+
```

### 3.2 Concurrency & State Ownership
- UI state (`LibraryStore`, `ScoreSessionController`, `WebPlaybackEngine`) is isolated to `@MainActor` using Swift's `@Observable` macro (macOS 14+).
- Disk writes (`JSONEncoder` + atomic file writes) are debounced (e.g., 300ms after edits, plus immediate flush on app termination `applicationWillTerminate`) so rapid marker drags or timestamp nudges never hitch the UI or churn disk I/O.
- `WKWebView` JS messaging (`WKScriptMessageHandler`) delivers events directly on the main thread, eliminating lock contention between playback updates and SwiftUI views.

---

## 4. Data Model & Persistence

### 4.1 Directory Layout

Default location: `~/Library/Application Support/score-seek/` (configurable in **Settings** so the user can point it to an iCloud Drive folder, Dropbox, or a git-tracked directory).

```text
<LibraryFolder>/
├── library.json                 # Schema version, app settings, score index
└── scores/
    ├── <score-uuid-1>.json      # Full score metadata, sections, markers, recordings
    └── <score-uuid-2>.json
```

Splitting each score into its own pretty-printed, sorted-keys JSON file keeps individual files small, minimizes merge/sync conflicts, and ensures editing one score never rewrites unrelated scores.

### 4.2 Swift Data Types

```swift
struct LibraryIndex: Codable {
    var schemaVersion: Int = 1
    var lastOpenedScoreID: UUID?
    var scores: [ScoreSummary]
}

struct ScoreSummary: Codable, Identifiable {
    let id: UUID
    var title: String
    var composer: String?
    var updatedAt: Date
}

struct Score: Codable, Identifiable {
    let id: UUID
    var title: String
    var composer: String?
    var notes: String?
    var pdfReference: PDFFileReference
    var sections: [ScoreSection]
    var markers: [Marker]
    var rehearsalMarkers: [RehearsalMarker]  // Decoded as empty if missing (older files)
    var recordings: [Recording]
    var viewState: ScoreViewState
    var createdAt: Date
    var updatedAt: Date
}

struct PDFFileReference: Codable {
    /// Base64-encoded macOS URL bookmark data (tracks moves/renames on local volume).
    var bookmarkData: Data?
    /// Human-readable fallback path for cross-machine sync and recovery UI.
    var lastKnownPath: String
}

struct ScoreSection: Codable, Identifiable {
    let id: UUID
    var name: String
    var sortOrder: Int
}

struct NormalizedSize: Codable, Equatable {
    var width: Double
    var height: Double
}

struct Marker: Codable, Identifiable {
    let id: UUID
    var label: String
    /// 0-indexed page number in the PDFDocument.
    var pageIndex: Int
    /// Center of the marker: normalized [0, 1] horizontal coordinate relative to page cropBox (left -> right).
    var normalizedX: Double
    /// Center of the marker: normalized [0, 1] vertical coordinate relative to page cropBox (top -> bottom).
    var normalizedY: Double
    /// Fraction of the page cropBox; nil for markers saved before rectangles existed.
    var size: NormalizedSize?
    var sectionID: UUID?
    var notes: String?
}

/// A place to practice, independent of any recording. Coordinates work as in Marker.
struct RehearsalMarker: Codable, Identifiable {
    let id: UUID
    var label: String
    var pageIndex: Int
    var normalizedX: Double
    var normalizedY: Double
    var size: NormalizedSize
    var notes: String?
}

struct Recording: Codable, Identifiable {
    let id: UUID
    var name: String
    var sourceURL: String?           // Optional original album/playlist/video URL
    var tracks: [Track]
    /// Keyed by Marker.id.uuidString for human-readable JSON dictionaries.
    var timestamps: [UUID: MarkerTimestamp]
}

struct Track: Codable, Identifiable {
    let id: UUID
    var title: String
    var videoID: String              // 11-char YouTube video ID
    var source: AudioSource          // .youtubeMusic | .youtube
    var durationSeconds: Double?
}

enum AudioSource: String, Codable {
    case youtubeMusic
    case youtube
}

struct MarkerTimestamp: Codable, Equatable {
    var trackID: UUID
    var timeSeconds: Double
}

struct ScoreViewState: Codable {
    var zoomFactor: Double = 1.0
    var lastPageIndex: Int = 0
    var activeRecordingID: UUID?
}
```

### 4.3 Design Notes on the Schema
- **Normalized top-down coordinates (`normalizedX`, `normalizedY` in `[0, 1]`)**: Storing `normalizedY` top-down (where `0.0` is the top of the page and `1.0` is the bottom) makes score-order sorting intuitive (`(pageIndex, normalizedY, normalizedX)`) and cleanly decouples persistence from `PDFKit`'s bottom-left origin.
- **Timestamp dictionary keyed by `Marker.id`**: Guarantees at most one timestamp per marker per recording, avoids stale duplicate rows, and keeps deleting a marker or clearing a recording's mapping an `O(1)` dictionary operation.
- **Atomic writes & backups**: All JSON saves use `.atomic` writes. On schema version upgrades in future versions, the app copies the pre-migration directory to `backups/v<N>-<timestamp>/` before migrating.

### 4.4 PDF Bookmark Resolution Strategy
Because the app is non-sandboxed:
1. When importing a PDF, create bookmark data via `url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)` and record `url.path`.
2. On open, attempt `URL(resolvingBookmarkData:options:relativeTo:bookmarkDataIsStale:)`. If `isStale` is true, refresh and persist the updated bookmark.
3. If bookmark resolution fails (e.g., library folder synced to another Mac), fall back to `URL(fileURLWithPath: lastKnownPath)` if the file exists at that path, and regenerate the bookmark.
4. If both fail, mark the score's PDF status as `.missing(lastKnownPath)` and display the **"Relocate PDF…"** banner.

---

## 5. YouTube Music / YouTube WebView Playback Engine

This is the most technically sensitive subsystem because YouTube Music has no official third-party player SDK. The engine relies on a persistent `WKWebView` running an injected JavaScript bridge directly against the standard HTML5 `<video>` element, minimizing fragility against YouTube Music UI changes.

### 5.1 `WKWebView` Configuration & Lifecycle
- **Persistent Session**: Uses `WKWebsiteDataStore.default()` so Google / YouTube Music authentication cookies, YouTube Premium status, and library access persist across app launches.
- **Autoplay Permission**: Sets `configuration.mediaTypesRequiringUserActionForPlayback = []` so programmatic `play()` and cross-track transitions succeed without requiring a click inside the web view.
- **User-Agent**: Configures a standard macOS Safari desktop User-Agent string (matching the system WebKit version) so Google Sign-In does not block authentication inside `WKWebView`.
- **Always Window-Attached**: macOS may suspend media playback or throttle JS timers in a `WKWebView` that is removed from the view hierarchy. When the Web Player Drawer is collapsed, the `WKWebView` remains attached to the main window inside a hidden/zero-opacity, non-interactive `1×1` host container (and seamlessly moves/expands into the visible drawer frame when opened).
- **App Nap Prevention**: While playback state is `.playing`, `WebPlaybackEngine` holds a `ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Audio playback in score-seek")` token, releasing it when paused.

### 5.2 JavaScript Bridge (`score-seek-bridge.js`)

Injected at `.atDocumentEnd` via `WKUserScript` (main frame only), communicating with Swift through `window.webkit.messageHandlers.scoreSeek.postMessage(...)`.

#### Video Element Attachment
YouTube and YouTube Music are Single Page Applications (SPAs) that mutate the DOM without full page reloads. The bridge:
1. Locates the primary media element using `document.querySelector('video.video-stream.html5-main-video') || document.querySelector('video')`.
2. Observes DOM mutations (`MutationObserver`) and SPA navigation events (`yt-navigate-finish`, `popstate`) to re-attach listeners whenever a new `<video>` element is mounted.
3. Sets `video.preservesPitch = true` (and `video.webkitPreservesPitch = true`) whenever playback rate changes so slow-down practice retains accurate musical pitch.

#### Ad Detection
To avoid capturing ad timestamps when placing markers or triggering false active-marker jumps for non-Premium users:
- Checks `.ad-showing` / `.ad-interrupting` on `#movie_player` (and `.ytp-ad-player-overlay`).
- Reports `isAd: true` in state payloads; while `isAd` is true, native UI disables marker stamping and pauses active-marker tracking.

#### Bridge Protocol

**Native → JS Commands (`evaluateJavaScript`):**
- `window.__scoreSeek.play()`
- `window.__scoreSeek.pause()`
- `window.__scoreSeek.seek(seconds)`
- `window.__scoreSeek.setPlaybackRate(rate)`
- `window.__scoreSeek.getMetadata()` → returns `{ videoId, title, artist, duration, url, isPlaylistOrAlbum }`
- `window.__scoreSeek.extractTrackList()` → scrapes ordered tracks from an open YouTube Music album/playlist or YouTube playlist page

**JS → Native Messages (`scoreSeek` handler):**
- `playbackState` (emitted every `200ms` while playing, and immediately on `play`, `pause`, `seeked`, `loadedmetadata`, `ratechange`, `ended`):
  ```json
  {
    "type": "playbackState",
    "videoId": "dQw4w9WgXcQ",
    "url": "https://music.youtube.com/watch?v=...",
    "currentTime": 102.45,
    "duration": 860.0,
    "paused": false,
    "playbackRate": 1.0,
    "readyState": 4,
    "isAd": false,
    "title": "I. Allegro con brio"
  }
  ```
- `trackEnded`: emitted when `ended` fires OR when `duration > 0 && duration - currentTime < 0.35 && !paused && !isAd`, giving `WebPlaybackEngine` a clean hook to advance to the Recording's next track before YouTube Music's own autoplay queue loads an unrelated song.

### 5.3 Cross-Track Seek State Machine

```text
                 loadTrack(track, seekTime, shouldPlay)
  [idle / ready] --------------------------------------> [loadingTrack]
        ^                                                      |
        |   readyState >= 1 && !isAd && matching videoId       |
        |   -> seek(seekTime)                                  |
        |   -> setPlaybackRate(currentRate)                    |
        |   -> shouldPlay ? play() : pause()                   |
        +------------------------------------------------------+
```

- **Same-Track Seek**: If `targetTrack.videoID == currentLoadedVideoID`, calls `window.__scoreSeek.seek(timeSeconds)` directly (instant, zero reload) and preserves play/pause state.
- **Different-Track Seek**:
  1. Transitions engine to `.loadingTrack(targetTrack, pendingSeek: timeSeconds, shouldPlay: wasPlaying)`.
  2. Loads `https://music.youtube.com/watch?v=<videoID>` (for `.youtubeMusic`) or `https://www.youtube.com/watch?v=<videoID>` (for `.youtube`).
  3. On receiving `playbackState` with matching `videoId`, `!isAd`, and `readyState >= 1`, executes `seek(pendingSeek)`, reapplies `playbackRate`, and calls `play()` if `shouldPlay` is true or `pause()` if false.
  4. Timeout guard (e.g., 15 seconds): if the video fails to load (offline, deleted, region-locked), transitions to `.error(message)` and displays a non-blocking alert banner in the playback bar with an **"Open Web Player"** button to inspect.

### 5.4 URL Parsing & Album/Playlist Extraction
- **Supported URL Patterns**:
  - `music.youtube.com/watch?v=<ID>[&list=<LIST>]`
  - `www.youtube.com/watch?v=<ID>[&list=<LIST>]`
  - `youtu.be/<ID>[?list=<LIST>]`
  - `music.youtube.com/playlist?list=<LIST>`
  - `music.youtube.com/browse/<BROWSE_ID>` (YouTube Music album pages)
  - `www.youtube.com/playlist?list=<LIST>`
- **Extraction without API Keys**:
  - **From the open Web Player Drawer**: `window.__scoreSeek.extractTrackList()` reads track links (`a[href*="watch?v="]`) and titles inside `ytmusic-responsive-list-item-renderer` (albums/playlists) or `ytd-playlist-video-renderer` (YouTube playlists), deduplicating by `videoID` while preserving order.
  - **From a Pasted Album/Playlist URL**: Loads the URL in a dedicated ephemeral hidden `WKWebView` (sharing `WKWebsiteDataStore.default()` so private playlists and YouTube Music albums work) with a short settle wait for SPA rendering, runs `extractTrackList()`, and returns the ordered `[Track]` list to the confirmation sheet—without interrupting the main player's current playback!
  - **Resilience to DOM Drift**: All YouTube Music / YouTube CSS selectors live in a single well-documented `SELECTORS` block at the top of `score-seek-bridge.js` with ordered fallback chains, making future selector updates a one-file change.

---

## 6. PDF Rendering & Marker Overlay Architecture

### 6.1 Coordinate Math
`PDFKit` pages use a bottom-left origin in PDF points (`page.bounds(for: .cropBox)`). Converting between `PDFPage` points and persisted normalized coordinates:

```swift
// PDFPage point -> Normalized [0, 1] (top-left origin)
func normalizedPoint(from pdfPoint: CGPoint, on page: PDFPage) -> (x: Double, y: Double) {
    let bounds = page.bounds(for: .cropBox)
    let nx = (pdfPoint.x - bounds.minX) / bounds.width
    let ny = 1.0 - ((pdfPoint.y - bounds.minY) / bounds.height)
    return (
        x: min(max(nx, 0.0), 1.0),
        y: min(max(ny, 0.0), 1.0)
    )
}

// Normalized [0, 1] -> PDFPage point
func pdfPoint(from normalizedX: Double, _ normalizedY: Double, on page: PDFPage) -> CGPoint {
    let bounds = page.bounds(for: .cropBox)
    return CGPoint(
        x: bounds.minX + normalizedX * bounds.width,
        y: bounds.minY + (1.0 - normalizedY) * bounds.height
    )
}
```

### 6.2 Overlay Strategy (`PDFScoreView`)
Rather than rasterizing markers into PDF annotations (which would mutate the user's original PDF file or clutter `PDFAnnotation` hit-testing across zoom levels), markers are rendered in a dedicated **transparent overlay `NSView` synchronized to `PDFView`**:

1. `ScorePDFView` subclasses `PDFView` and hosts a `MarkerOverlayView` over the visible part of the score. The overlay is a subview of PDFKit's document view, inside its scroll view, because macOS only blurs scrolled content beneath the toolbar. PDFKit adds page views as they are needed, so `ScorePDFView` moves the overlay back to the front whenever it repositions it, including each time PDFKit asks for a new page's overlay view (`PDFPageOverlayViewProvider`). The overlay's bounds undo PDFKit's zoom, so borders keep the same thickness.
2. Whenever `PDFView` scrolls (`NSView.boundsDidChangeNotification` on the enclosing `NSScrollView.contentView`), zooms (`Notification.Name.PDFViewScaleChanged`), or changes visible pages (`PDFViewPageChanged`, `PDFViewVisiblePagesChanged`), `MarkerOverlayView` repositions marker subviews for **only the currently visible pages**. These are worked out from the page layout, because `pdfView.visiblePages` lags behind scrolling.
   - Limiting rendered marker views to visible pages ensures smooth 60–120fps scrolling even on 300-page orchestral scores with hundreds of markers.
3. Each visible marker's frame is computed by converting its page rectangle with `pdfView.convert(pageRect, from: page)`.
4. **Input Handling in `ScorePDFView`**:
   - **Normal click on a marker rectangle**: Handled directly by the marker view → seeks to marker (if mapped) or shows hint / binds (if unmapped + Sync mode + playing).
   - **Option-click on an unmapped marker**: Immediately binds that marker to the active recording's current `(trackId, currentTime)`.
   - **Option-drag on the PDF canvas (or plain drag when Add Marker mode is active)**: Intercepted in `ScorePDFView.mouseDown(with:)` before `PDFView`'s text selection. It runs its own event-tracking loop until mouse-up, because PDFKit's subviews can otherwise take the drag events. The rectangle is cropped to the page it started on, and an `NSPopover` (hosting a SwiftUI naming view) is then anchored to it.
   - **Dragging a marker** (in Add/Edit mode or Option-drag): Moving keeps the size, can cross to another visible page, and is clamped inside it; resizing stays on the marker's page. Both commit a normalized region on `mouseUp`.
   - **Right-click on a marker**: Opens a native context menu / inspector popover for Rename, Section, Timestamp Nudge, Re-stamp, Clear Timestamp, or Delete.

### 6.3 Navigating to a Marker from the Sidebar
When a marker is selected in the central list:
1. Resolve `PDFPage` at `marker.pageIndex` and `pdfPoint`.
2. Scroll so that the marker is about 10% from the top of the view, the same position auto-follow uses.
3. Trigger a brief scale/glow pulse animation on the marker rectangle so the eye locates it immediately on dense pages.

---

## 7. Key Algorithms & Edge Cases

### 7.1 Active Marker Resolution
Given active `Recording` $R$, current `trackID` $T$, and `currentTime` $t$:
1. Filter score markers to those with a timestamp in $R$ where `timestamp.trackID == T`.
2. Among those, find the marker with the maximum `timestamp.timeSeconds` satisfying `timestamp.timeSeconds <= t + 0.15`.
3. If none exists on $T$ (e.g., before the first marker of Movement II), no marker is highlighted as active (or if $T$ has no markers at all, none is highlighted).

### 7.2 Recording-Switch Target Resolution
When switching from Recording $A$ to Recording $B$:
1. Determine the anchor marker $M$:
   - First preference: the currently active marker in Recording $A$.
   - Fallback: the last marker before the current playback position (or the currently visible PDF page's top-most marker) if Recording $A$ wasn't playing.
2. If $M$ has a timestamp in Recording $B$, seek Recording $B$ to $B.\text{timestamps}[M.\text{id}]$.
3. Otherwise, search backwards from $M$ in **score order** for the nearest preceding marker that *is* mapped in Recording $B$; if found, seek there.
4. If Recording $B$ has no preceding mapped markers, load Recording $B$'s first track at `0:00`.
5. In all cases, preserve the current play/pause state.

### 7.3 Smart Auto-Labeling
When the user presses Enter with an empty label in the placement popover:
- Inspect the label of the immediately preceding marker in score order:
  - Pure integer (e.g., `"14"`) → `"15"`
  - Single uppercase letter (`"A"`..`"Y"`) → next letter (`"B"`..`"Z"`)
  - Prefix + integer (e.g., `"m. 24"`, `"R3"`) → increment suffix (`"m. 25"`, `"R4"`)
  - Fallback → `"Marker <count + 1>"`

If the PDF has text inside the rectangle, the field is prefilled with it instead. Text over 40 characters, with no letters or digits, or containing private-use characters (common in music fonts) is ignored.

### 7.4 Edge Case Matrix

| Edge Case | Handling |
| :--- | :--- |
| **User clicks marker while paused** | Seeks audio (switching tracks if needed) and stays paused. |
| **User places marker while paused** | Marker is created unmapped; can be bound later by clicking it in Sync mode during playback, or via Option-click. |
| **User places marker before adding any recording** | Marker is created as an unmapped score marker; can be bound later via Option-click or Sync mode. |
| **User is on YouTube Music ad during playback** | `isAd == true` suspends active-marker tracking and shows an `"Ad playing…"` indicator; placing a marker creates it unmapped rather than recording an ad timestamp. |
| **Track finishes while playing** | Bridge detects `ended` / near-end, suppresses YTM autoplay, and loads next track in Recording at `0:00` playing. At the end of the final track, stops cleanly at end of track. |
| **User browses to another song inside the Web Drawer** | Playback bar detects the loaded `videoId` is not in the active recording and displays a subtle `"Previewing external track — [+ Add to Recording]"` status without corrupting existing timestamps. |
| **PDF has page rotation (90°/180°/270°)** | Use `PDFView`'s own `convert(_:from:)` / `convert(_:to:)` against `page.bounds(for: .cropBox)` so visual positions remain consistent; test with rotated scanned IMSLP PDFs. |
| **Duplicate timestamps in a recording** | Allowed; tie-break active marker by score order (later marker wins). |
| **Missing / deleted PDF file** | Score remains openable in sidebar (recordings & markers intact); PDF pane shows `"Relocate PDF…"` action. |

---

## 8. Project Structure & Implementation Plan

### 8.1 Proposed Repository Layout

```text
score-seek/
├── docs/
│   └── DESIGN.md
├── project.yml                         # XcodeGen spec (or checked-in ScoreSeek.xcodeproj)
├── ScoreSeek/
│   ├── App/
│   │   ├── ScoreSeekApp.swift
│   │   └── AppCommands.swift           # Menu bar & keyboard shortcuts
│   ├── Models/
│   │   ├── LibraryModels.swift         # Score, Marker, Recording, Track, etc.
│   │   └── URLParser.swift             # YouTube / YouTube Music URL parsing
│   ├── Persistence/
│   │   ├── LibraryStore.swift          # JSON I/O, debounced saves, migrations
│   │   └── PDFBookmarkResolver.swift   # macOS bookmark create/resolve/fallback
│   ├── Playback/
│   │   ├── WebPlaybackEngine.swift     # WKWebView host, state machine, auto-advance
│   │   ├── PlaylistExtractor.swift     # Ephemeral hidden WKWebView playlist scraper
│   │   └── Resources/
│   │       └── score-seek-bridge.js    # Injected HTML5 <video> & DOM bridge
│   ├── PDF/
│   │   ├── PDFScoreView.swift          # NSViewRepresentable wrapper
│   │   ├── ScorePDFView.swift          # Custom PDFView (marker drawing, display modes)
│   │   ├── MarkerAppearance.swift      # Marker colors and borders, shared by score and sidebar
│   │   ├── MarkerOverlayView.swift     # Visible-page marker rectangles, drag, pulse
│   │   └── MarkerPopoverView.swift     # Inline naming & inspector popover
│   ├── Session/
│   │   └── ScoreSessionController.swift # Active marker, auto-follow, recording switch
│   └── Views/
│       ├── MainWindowView.swift
│       ├── MarkerLabelView.swift       # Marker label rectangle in the sidebar
│       ├── PanelDivider.swift          # Draggable edge that resizes a side panel
│       ├── SidebarView.swift           # Marker List + Score Library toggle
│       ├── PlaybackBarView.swift       # Native compact playback controls
│       ├── YouTubeDrawerView.swift     # Toggleable YTM web drawer + action bar
│       ├── RecordingEditorSheet.swift  # Paste URL / manage recordings & tracks
│       └── SettingsView.swift          # Library folder location & preferences
└── ScoreSeekTests/
    ├── LibraryPersistenceTests.swift
    ├── CoordinateMathTests.swift
    ├── URLParserTests.swift
    ├── ActiveMarkerTests.swift
    └── AutoLabelTests.swift
```

### 8.2 Phased Implementation Plan

1. **Phase 1 — Project Scaffold & YouTube Music Playback Spike**
   - Create Xcode project (macOS 14+, non-sandboxed, hardened runtime disabled or configured for personal builds).
   - Build `WebPlaybackEngine` + `score-seek-bridge.js` and verify in a minimal window:
     - Persistent Google / YouTube Music sign-in via `WKWebsiteDataStore.default()`.
     - Reliable `play`, `pause`, `seek`, `playbackRate` (with pitch preservation), and `currentTime` polling.
     - Playback continues uninterrupted when the web drawer is collapsed.
     - Track-end interception suppresses YouTube Music autoplay and transitions cleanly to Track 2.

2. **Phase 2 — Data Model, JSON Library & PDF Viewer**
   - Implement `LibraryModels`, `LibraryStore` (atomic pretty JSON per score), and `PDFBookmarkResolver` (including Relocate PDF flow).
   - Build `MainWindowView`, Score Library picker, and `PDFScoreView` with continuous scrolling and per-score saved view state.

3. **Phase 3 — Marker Overlay, Placement, Editing & Central Marker List**
   - Implement normalized coordinate math and `MarkerOverlayView` synchronized to `PDFView` visible pages.
   - Add Option-drag / Add Marker mode placement with inline naming popover + smart auto-labeling.
   - Add drag repositioning, right-click inspector (rename, section, nudge `±0.5s`/`±1s`, re-stamp, clear, delete), and `UndoManager` support.
   - Build the score-ordered Central Marker List with optional user-defined sections, search, and jump-to-marker (PDF + audio, preserving play/pause state).

4. **Phase 4 — Multi-Recording Sync, Playback Bar & Practice Controls**
   - Implement `PlaybackBarView` (scrubbing, speed selector, `±5s`, prev/next marker, recording & track switchers, keyboard shortcuts).
   - Implement unmapped-marker rendering (dashed orange) and Option-click / Sync-mode binding for additional recordings.
   - Implement active marker highlighting, toggleable Auto-Follow PDF scrolling, and seamless recording switching.

5. **Phase 5 — Album/Playlist Import & Hardening**
   - Implement `URLParser`, Paste URL sheet, and `PlaylistExtractor` (for both in-drawer "+ Add Current Album/Playlist" and pasted playlist/album URLs).
   - Add `SettingsView` for configurable library folder location.
   - Complete unit test suite and real-world practice validation on multi-movement scores.

---

## 9. Testing & Verification Strategy

### Automated Unit Tests (`ScoreSeekTests`)
- **Serialization**: Full JSON round-trip of `LibraryIndex` and `Score`, verifying stable formatting and UUID-keyed timestamp maps.
- **Coordinate Math**: Round-trip conversion between `PDFPage` points and normalized `[0, 1]` coordinates across standard, landscape, and non-zero-origin crop boxes.
- **URL Parsing**: Extraction of `videoID`, `listID`, and `AudioSource` across `music.youtube.com`, `www.youtube.com`, `youtu.be`, and malformed URLs.
- **Session Logic**:
  - Active marker resolution with tolerance boundary (`+0.15s`), unmapped markers, and multi-track boundaries.
  - Recording-switch nearest-marker fallback across recordings with different track counts (e.g., 4-track album vs 1-track full video).
  - Smart auto-labeling sequences (`A` → `B`, `14` → `15`, `m. 32` → `m. 33`).

### Manual Integration Checklist
- Sign in to YouTube Music, quit and relaunch app → verify session persists without re-login.
- Import a 4-movement symphony PDF (e.g., 100+ pages):
  - Add Recording 1 from a 4-track YouTube Music album; place markers across multiple movements; verify automatic track progression at movement end and cross-track seeking.
  - Add Recording 2 from a single full-symphony YouTube video; verify all Recording 1 markers appear orange/unmapped, bind several via Option-click while listening, and verify switching between Recording 1 and Recording 2 jumps smoothly to the matching rehearsal mark.
  - Verify clicking any marker while paused seeks without starting playback; verify clicking while playing continues playing from the new position.
  - Rename the PDF file in Finder while the app is closed, relaunch → verify bookmark resolution still opens the PDF; move/delete it → verify "Relocate PDF…" recovers cleanly.
