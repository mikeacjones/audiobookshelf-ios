# Handoff: SpokenShelf iOS App

## Overview

This package contains a high-fidelity interactive prototype for SpokenShelf, a native iOS client for [AudiobookShelf](https://www.audiobookshelf.org/) — a self-hosted audiobook/podcast server. The app covers the full playback experience: library browsing, now playing, chapter navigation, collections, playback settings (including lock screen controls), and server authentication.

## About the Design Files

`SpokenShelf iOS.html` is a **design reference built in HTML/React** — it is a prototype showing intended look, feel, and behavior. It is **not production code to ship**. Your task is to **recreate these designs natively in Swift/SwiftUI** (recommended) or React Native, using platform-appropriate patterns, libraries, and APIs.

Open the HTML file in any browser to interact with all screens. Use the **Tweaks** button (top-right toolbar) to jump between screens and switch themes.

## Fidelity

**High-fidelity.** Colors, typography, spacing, component shapes, interactions, and copy are all final. Recreate pixel-precisely using the platform's native design system where it naturally aligns (e.g. iOS native sheets, navigation transitions), and follow the spec exactly where it diverges.

---

## Screens / Views

### 1. Library (Home)

**Purpose:** Entry point. Shows books in progress, full library list, and collections.

**Layout:** Single-column scroll. Safe area top padding 70px.

**Sections (top to bottom):**
- **Header row** — app label ("SpokenShelf", uppercase, accent color, 11px/700) + page title ("My Library", 28px/700) + settings gear icon (top-right, 22×22)
- **"Continue Listening" label** — section label style (see tokens)
- **Horizontal scroll row** — book cards, 186px wide, 16px gap, no scrollbar
  - Card: `t.card` background, 16px radius, 1px `t.border` border
  - Art area: 108px tall gradient block, 2-letter initials centered (42px/800)
  - Body: title (13px/600), author (11px, secondary), progress bar (3px), remaining time (10px, tertiary)
- **"All Books" label**
- **Vertical list card** — `t.card` bg, 16px radius, 1px border
  - Each row: 50px cover + title (15px/600) + author (12px) + 68%-wide progress bar + percentage (right, 11px tertiary)
  - 1px border separator between rows
- **"Collections" label**
- **Horizontal scroll row** — collection chips, 162×76px, 14px radius, gradient background from collection color
- **Mini Player** (pinned above tab bar at bottom=44px) — 42px cover + title/chapter + play/pause button. Full-width 2px progress bar along bottom edge.

---

### 2. Now Playing

**Purpose:** Full-screen playback control for the active book.

**Layout:** Full-bleed dark screen with ambient color bleed from book art.

**Background:** Two radial gradients pulled from the book's cover colors, composited over the theme `bg`.

**Elements (top to bottom):**
- **Nav row** (68px top padding): back chevron + "Library" label (left), "NOW PLAYING" label (center, 11px/700 uppercase tertiary), ellipsis menu (right)
- **Artwork block** (centered, 262×262px, 20px radius):
  - Scales to `scale(1.03)` when playing, `scale(0.98)` when paused — 0.5s ease transition
  - Ambient box shadow: `0 28px 72px rgba(0,0,0,.75)` + colored glow from book's primary color
  - Animated waveform bars overlay (bottom-right corner) — 7 bars, `wavePulse` keyframe animation, visible only while playing
- **Title block** (centered): book title (22px/700), author · narrator (14px secondary / 13px tertiary), chapter pill (accent color, 12px/600, 12px radius badge with 12% accent bg)
- **Waveform scrubber** — 40px tall, 68 bars, bars left of playhead filled with accent color, bars right filled `rgba(255,255,255,.13)`. Tappable/clickable to seek.
- **Time row**: elapsed (left) and remaining with − prefix (right), 12px tertiary
- **Playback controls row** (centered, 38px gap):
  - Rewind 30s — circular arrow SVG with "30" label inside, 38×38
  - Play/Pause — 70×70 filled circle in accent color, `box-shadow: 0 8px 28px rgba(accent,.45)`
  - Forward 30s — same as rewind, mirrored
- **Secondary controls row** (space-between, 42px horizontal padding):
  - Speed pill — current speed (e.g. "1.2×"), `t.pill` bg, 10px radius, cycles through [0.75, 1, 1.2, 1.5, 2] on tap
  - Chapters button — list icon + "Chapters" label
  - Sleep button — clock icon + "Sleep" label

---

### 3. Chapter List

**Purpose:** Browse all chapters, see progress, tap to jump.

**Layout:** Fixed header + scrollable list.

**Header:**
- Back button ("Now Playing"), title "Chapters", subtitle = book title, cover thumbnail (38px, right)
- Progress summary: "Ch. N of M" (left) + "XX% complete" in accent (right)
- 4px progress bar (full width, accent)

**Chapter rows** (scrollable):
- Height: ~54px per row
- Left accent border: 3px solid accent color if current chapter, else transparent
- Background: `rgba(accent, .08)` if current, else transparent
- Left badge (28×28, 14px radius):
  - Done: filled accent circle + white checkmark
  - Current: `rgba(accent, .22)` circle + chapter number in accent color
  - Future: `rgba(255,255,255,.06)` circle + chapter number in tertiary
- Chapter title: 15px, weight 500 (700 if current), accent color if current, secondary if done, primary if future
- Duration: right-aligned, 12px tertiary

**Scroll behavior:** Auto-scroll to current chapter on mount.

---

### 4. Collection / Series View

**Purpose:** View all books within a collection or series.

**Layout:** Gradient banner hero + vertical book list.

**Banner:**
- Full-width gradient: `linear-gradient(180deg, collectionColor@56% → theme.bg)`
- Stacked cover thumbnails (54px, offset -16px each, z-index descending) — up to 3 covers shown
- Collection name (26px/700), book count + type label ("Series" or "Collection", 14px secondary)
- Overall progress bar: label row + 4px bar

**Book rows:**
- 74px cover (10px radius) + title (16px/700) + author (13px secondary) + narrator (12px tertiary) + 82%-wide progress bar + % / time-left row
- 1px border separator

---

### 5. Playback Settings

**Purpose:** Configure lock screen behavior, playback speed, skip interval, downloads, server.

**Layout:** Sectioned list (iOS grouped style). Each section has a label header + rounded card.

**Sections:**

#### Lock Screen
| Row | Control |
|-----|---------|
| Disable Scrubbing | Toggle (detail: "Prevents seeking from the lock screen") |
| Disable Skip Buttons | Toggle (detail: "Hides ±30s buttons on lock screen") |
| Preview Lock Screen | Disclosure row → navigates to Lock Screen Preview |

#### Playback
| Row | Control |
|-----|---------|
| Default Speed | Pill group: 0.75×, 1×, 1.2×, 1.5×, 2× |
| Skip Interval | Pill group: 10s, 15s, 30s, 60s |

#### Offline & Downloads
| Row | Control |
|-----|---------|
| Auto-Download on WiFi | Toggle |
| Download over Cellular | Toggle |

#### Server
| Row | Control |
|-----|---------|
| Server URL | Editable text (disclosure) |
| Username | Editable text (disclosure) |
| Password | Editable secure text, Show/Hide toggle (disclosure) |

**Edit sheet (bottom sheet):** Slides up on row tap. Contains: drag handle, field label (17px/700), text input (full-width, `t.bg` bg, 12px radius, 14px padding), Cancel + Save buttons side-by-side. Password field has Show/Hide inline button.

**Toggle component:** 51×31px, 27px thumb, animates left↔right on tap, background transitions between accent and `rgba(120,120,128,.32)`.

---

### 6. Lock Screen Preview

**Purpose:** Live preview of how the iOS lock screen will look with current settings applied.

**Layout:** Full-bleed simulated lock screen.

**Background:** Two radial gradients from current book's colors over `#0C0E16`, with `rgba(10,10,20,.35)` overlay.

**Elements:**
- Back button ("Settings") top-left
- Large time display: 78px, weight 250, letter-spacing -4px
- Date: 16px, weight 400, secondary white
- **Now Playing widget** (`rgba(28,28,30,.82)` + backdrop blur 40px, 22px radius):
  - 50px book cover (10px radius) + title + chapter
  - **If scrubbing enabled:** native `<input type="range">` slider
  - **If scrubbing disabled:** static progress bar (non-interactive)
  - **If skip buttons enabled:** rewind/forward 30s buttons flank the play/pause button
  - **If skip buttons disabled:** only the play/pause button is shown
  - Play/pause: 44×44 SVG, white
- **Active Settings badge** (bottom): small status dots showing current scrubbing + buttons state

---

## Interactions & Behavior

| Trigger | Action |
|---|---|
| Tap book card (library) | Navigate → Now Playing |
| Tap collection chip | Navigate → Collection view |
| Tap settings gear | Navigate → Playback Settings |
| Tap back | Navigate to previous screen |
| Tap chapter row | Navigate → Now Playing (jump to chapter) |
| Tap "Chapters" in Now Playing | Navigate → Chapter List |
| Tap "Preview Lock Screen" | Navigate → Lock Screen Preview |
| Tap play/pause | Toggle playing state; artwork scales 0.98↔1.03 over 0.5s ease |
| Tap waveform | Seek to tapped position |
| Tap speed pill | Cycle to next speed |
| Toggle lock screen settings | Lock Screen Preview updates reactively |
| Tap server field row | Open edit bottom sheet |
| Tap Save in edit sheet | Persist value, dismiss sheet |
| Tap Cancel / backdrop | Dismiss sheet without saving |

**Animations:**
- Artwork scale on play/pause: `transform 0.5s ease`
- Toggle thumb: `left 0.25s`, background `0.25s`
- Waveform bar fill: `background 0.05s`
- Edit sheet: native iOS sheet presentation (slide up from bottom)

---

## State Management

| State | Type | Notes |
|---|---|---|
| `currentBook` | Book object | Currently loaded/playing book |
| `playing` | Boolean | Playback state |
| `progress` | Float 0–1 | Current position in book |
| `speed` | Float | Playback rate |
| `settings.disableScrubbing` | Boolean | Lock screen scrub toggle |
| `settings.disableSkipButtons` | Boolean | Lock screen skip toggle |
| `settings.defaultSpeed` | Float | Default playback rate |
| `settings.skipInterval` | String | e.g. "30s" |
| `settings.autoDownload` | Boolean | |
| `settings.downloadCellular` | Boolean | |
| `serverConfig.url` | String | e.g. "192.168.1.100:13378" |
| `serverConfig.username` | String | |
| `serverConfig.password` | String | Store in iOS Keychain |

**iOS-specific state to implement:**
- `AVAudioSession` — category `.playback`, background mode enabled
- `MPNowPlayingInfoCenter` — push book title, author, artwork, duration, elapsed time
- `MPRemoteCommandCenter` — register/deregister skip commands based on `disableSkipButtons`; enable/disable seek commands based on `disableScrubbing`
- Keychain — store password securely (never UserDefaults)
- Auth token — POST username+password to `/api/login`, store returned token in Keychain

---

## AudiobookShelf API

Base URL: `http://<serverConfig.url>`

| Endpoint | Method | Purpose |
|---|---|---|
| `/api/login` | POST `{username, password}` | Returns `{user: {token}}` |
| `/api/me` | GET (Bearer token) | Current user + progress |
| `/api/libraries` | GET | All libraries |
| `/api/libraries/:id/items` | GET | Books in library |
| `/api/items/:id` | GET | Book metadata + chapters |
| `/api/me/progress/:id` | PATCH | Update progress |
| `/api/items/:id/play` | POST | Start playback session |

All authenticated requests require header: `Authorization: Bearer <token>`

---

## Design Tokens

### Colors — Obsidian theme (default)
```
bg:        #0B0908
card:      #201C18
accent:    #E8913A
text:      #F5EFE8
textSec:   rgba(245,239,232, .56)
textTer:   rgba(245,239,232, .30)
border:    rgba(245,239,232, .07)
pill:      rgba(245,239,232, .08)
```

### Colors — Noir theme
```
bg:        #08090F
card:      #181B28
accent:    #58A6FF
text:      #E8EDF8
textSec:   rgba(232,237,248, .56)
textTer:   rgba(232,237,248, .30)
border:    rgba(232,237,248, .07)
pill:      rgba(232,237,248, .08)
```

### Colors — Carbon theme
```
bg:        #090909
card:      #1A1A1A
accent:    #FF6B5B
text:      #F4F4F4
textSec:   rgba(244,244,244, .56)
textTer:   rgba(244,244,244, .30)
border:    rgba(244,244,244, .07)
pill:      rgba(244,244,244, .08)
```

### Typography
```
Font family:  DM Sans (weights 300/400/500/600/700/800)
Fallback:     system-ui, -apple-system
```

### Spacing
```
Screen horizontal padding:  20px (16px for list cards)
Section gap:                28px
Row height (list):          52–54px
Card border radius:         16px
Large card radius:          22px
Cover radius (small):       8px
Cover radius (medium):      10px
Cover radius (large):       20px
Progress bar height:        2–4px
```

### Shadows
```
Book cover (large):    0 28px 72px rgba(0,0,0,.75)
Mini player:           0 12px 44px rgba(0,0,0,.65)
Play button:           0 8px 28px rgba(accent, .45)
Tweaks panel:          0 24px 64px rgba(0,0,0,.85)
```

---

## Recommended Tech Stack

**Option A — SwiftUI (recommended for full native feel):**
- `AVFoundation` + `AVAudioSession` for playback
- `MediaPlayer` framework for lock screen / `MPNowPlayingInfoCenter`
- `URLSession` for API calls
- `KeychainServices` / `Security` framework for password storage
- `SwiftUI` for all UI

**Option B — React Native:**
- `react-native-track-player` (handles background audio + lock screen automatically)
- `axios` for API
- `react-native-keychain` for secure storage
- Expo or bare RN workflow

---

## Files in This Package

| File | Description |
|---|---|
| `SpokenShelf iOS.html` | Full interactive prototype — all 6 screens, 3 themes, live toggles |
| `README.md` | This document |

---

## Notes for the Developer

1. **Password security** — never store in UserDefaults. iOS Keychain only.
2. **Lock screen controls** — `MPRemoteCommandCenter.shared()` — add/remove the skip forward/backward commands dynamically when the user toggles `disableSkipButtons`. Disable the `changePlaybackPositionCommand` for `disableScrubbing`.
3. **Offline playback** — download audio files to the app's Documents directory. Store metadata in CoreData or SQLite. Check reachability before hitting the API; fall back to local cache.
4. **Progress sync** — PATCH progress to server on pause/seek, and on a 30s timer during playback.
5. **Artwork** — AudiobookShelf serves cover art at `/api/items/:id/cover`. Cache aggressively.
6. **The prototype uses placeholder gradient covers** — replace with real cover art from the API.
