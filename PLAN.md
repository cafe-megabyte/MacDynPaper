# MacDynPaper — Design

The design of MacDynPaper 1.0: what it does, how and why. The code refers to its sections
as `PLAN §…`. For an overview, see [README.md](README.md).

## 1. Problem

macOS dynamic wallpapers (`apple_desktop:solar`) store, for every image, the sun position
(altitude `a`, azimuth `z`) at which that image should be shown. macOS computes a sun position
and shows the stored image that matches it: the image of **nearest altitude** in the current
half of the day, for the real sun at the Mac's location **when macOS knows it**, otherwise
for the sun at **latitude 0° on the time-zone meridian** (§13 R1, R6).

The stored positions were captured on **one day at one place**. In `Mojave.heic` they describe
the equinox at ~37° N: sunrise at azimuth 91°, noon altitude 53.4°. Anywhere else, and on any
other day, the sun travels a different path through the sky, so the images no longer appear
at the moments of the day they were made for.

Mojave in Munich (48.1° N):

| Date and time | Real sun | macOS with location | macOS without location |
|---|---|---|---|
| Dec 4, 12:15 (noon) | +19.6° | #9, stored at +11.1° (afternoon) | #7, stored at +53.4° (noon) |
| Dec 4, 18:00 | −15.8° (night) | #12, stored at −12.2° (dusk) | #0, stored at −0.3° (sunset) |
| Jun 21, 21:00 | +1.5° (sunset) | #0, stored at −0.3° (sunset) | #13, stored at −39.5° (night) |

With the location, an image appears when the real sun reaches its stored altitude. In winter
the images for high sun (#6–#8) never appear, because the sun stays below 20°; in summer the
noon image covers three hours. Without the location, macOS evaluates an equatorial sun, and
the images are off by hours: a sunset at 18:00 in a German December, night at 21:00 in June.
The further from the equinox and from 37° N, the worse it gets.

## 2. Findings from the sample files

- Metadata lives in an XMP packet: `apple_desktop:solar="<base64 binary plist>"`.
- Plist layout:
  - `ap`: `{ l: <light-mode image index>, d: <dark-mode image index> }`
  - `si`: array of `{ a: altitude°, z: azimuth°, i: image index }`, in arbitrary order.
- Image index order is **not** chronological. In Mojave, index 0 is the sunset image
  (`a = −0.34°`, `z = 270.9°`); `ap = { l: 0, d: 15 }`.
- All 16 Mojave points lie on one real sun path: a least-squares fit gives latitude 37.0°,
  declination +0.34°, RMS error 0.15° (geometric altitude, no refraction). The highest image
  (#7, `z = 182.2°`) is 5 minutes after solar noon, and the lowest (#14, `z = 2.2°`) is
  5 minutes after solar midnight.
- `24hr-CatalinaWhalesTail.heic` (third party) carries **byte-identical** `solar` data to
  `Mojave.heic`. Authors reuse Apple's numbers and arrange their photos to roughly fit.
  The numbers therefore encode *intended position in the day*, not physical truth. We
  preserve that intent and re-project it onto the real sun path.
- HEIF layout: `ftyp`, `meta` (~56 KB), `mdat` (~135 MB). The XMP item sits inside `mdat`
  and is referenced via `iloc`. The XMP packet is 3,254 bytes including ~2.3 KB of whitespace
  padding (`<?xpacket end="w"?>`). The binary plist is 665 bytes (888 bytes base64).
- Image count is variable. Both samples have 16; the app must handle any count ≥ 2.
- Other metadata kinds exist: `h24` (fixed clock times) and `apr` (light/dark only, e.g.
  `Sonoma.heic`). We **read** `solar`, `apr` and `h24` for import. We only ever **write**
  `solar`.
- `apr` is a plain `{ l, d }` dictionary (verified with `/System/Library/Desktop Pictures/Sonoma.heic`).
  No `h24` sample was available; its layout `{ ap: { l, d }, ti: [{ t, i }] }` is taken
  from public documentation and is unverified (§13 R9).

## 3. Goals

1. Each day, re-project every image's intended phase onto today's sun path at the current
   location, so macOS picks the right image all year, anywhere.
2. Show each image with the local time it will appear today and a small sun-position glyph.
   The time is editable: editing it rewrites that image's phase so that it appears at
   exactly that time today at the current location, and moves naturally with the seasons
   afterwards.
3. Build and edit dynamic wallpapers: create an empty wallpaper, import existing `.heic`
   files (`solar`, `apr`, `h24`), add, replace and delete images, and choose the light-mode
   and dark-mode images.
4. Never modify the user's source files. Never re-encode images more often than necessary.
5. Run invisibly in the background (no Dock icon, no menu bar extra). While the window is
   open, behave like a regular Mac app (menu bar, Dock icon, ⌘Q, ⌘W).
6. Take a wallpaper with all its changes to another Mac as one file (§16).

### Non-goals

- Fixed clock-time metadata (`h24`) as output.
- Different wallpapers per screen or per Space.
- Simulating a location other than the Mac's actual one (see §11).
- Latitudes within ~0.5° of the poles (degenerate sun path, §6.1).
- iOS, Intel Macs, macOS < 27.

## 4. Platform and conventions

- Name `MacDynPaper`, bundle ID `de.cafe-megabyte.MacDynPaper`.
- Swift 6 (strict concurrency), SwiftUI, Xcode 27.2, macOS 27.0+, arm64 only.
- All code, comments and docs in English. UI localized to German (development language
  English) with a String Catalog (`Localizable.xcstrings`, plus `InfoPlist.xcstrings` for
  permission texts).
- No dependency that is loaded while building: the project builds offline. Sparkle (§18) is in the
  repository. Scripts use only tools of macOS and Xcode.
- Hardened runtime, no sandbox. Without a team "Sign to Run Locally", so a fresh clone builds
  as is. The team is chosen in the targets' *Signing & Capabilities* tab. Releases
  are signed with a Developer ID and notarized (§13 Q1). Signed to run locally, the login item breaks with every new
  build (§13 R10).
- Versioning: `Config/Version.xcconfig` is the base configuration of the project and applies
  to all targets. `MARKETING_VERSION` is set only there, by hand; no target has a value of
  its own.
  The build number `yyyyMMdd.HHmmss` (`CURRENT_PROJECT_VERSION`) is in
  `Config/BuildNumber.xcconfig` (ignored by git), which `Version.xcconfig` includes.
  `Scripts/bump_build_number.sh` writes it before every build. It runs as a build pre-action
  of the shared scheme, because a script phase would come too late: build settings are read
  when the build starts. `KEEP_BUILD_NUMBER = YES` in that file keeps the number for exactly
  one build. New schemes need the same pre-action. Log: `/tmp/MacDynPaper-build-number.log`.
- Info.plists are generated by Xcode (`GENERATE_INFOPLIST_FILE`). The files in `Support/`
  contain only the keys Xcode doesn't generate; both are merged.

## 5. App lifecycle

- `LSUIElement = YES`. Activation policy:
  - `.accessory` while no window is open: no Dock icon, no menu bar.
  - `.regular` while the window or an update (§18) is open: Dock icon and a full menu bar (app menu with
    About and **Quit MacDynPaper ⌘Q**, File, Edit, Window, Help).
  - Switch to `.regular` before showing the window, then `NSApp.activate()`. Switch back to
    `.accessory` when the window closes. Closing the window never quits the app
    (`applicationShouldTerminateAfterLastWindowClosed` → `false`).
- **AppKit lifecycle throughout:** `main.swift` creates `NSApplication`, the `AppDelegate`
  builds the main menu in code and owns one `NSWindow` whose content is SwiftUI
  (`NSHostingController`). There is no SwiftUI `App` or `Scene`.
- There is **no Quit button** in the window. Quitting happens through the menu bar.
  Quitting leaves the current wallpaper in place; the login item stays registered.
- Login item via `SMAppService.mainApp`, registered on first launch, with an "Open at login"
  toggle in General (§12). If macOS refuses the change, the toggle shows the actual state and
  an alert points to System Settings › General › Login Items & Extensions, where a stale entry
  can be removed.
- Launch behavior:
  - Launch as login item: start silently.
  - Relaunch after an update installed while no window was open: start silently (§18).
  - Every other launch (first launch, double-click after quitting): open the window.
  - Detection (§13 R7): the launch Apple event carries `keyAELaunchedAsLogInItem`
    (checked in `applicationWillFinishLaunching`), or the app was launched within 120 s of
    the user session's start (the Dock's start time).
- Reopen (double-click while running, or Dock icon click while the window is open):
  `applicationShouldHandleReopen` shows the window.
- Opening files (double-click on a `.dynpaper` file, or files dropped on the app's icon):
  `application(_:open:)` shows the window and treats them like files dropped on the sidebar
  (§12). Files that launch the app arrive before `applicationDidFinishLaunching`, so they wait
  until the app is ready.
- Pause / Resume lives in General (§12).

## 6. Data model

Storage root: `~/Library/Application Support/MacDynPaper/`

```
Projects/<uuid>.dynpaper/        one folder per wallpaper project
    project.json                 manifest (see below)
    Source/imported.heic         APFS clone of the imported file (imported projects only)
    Images/<uuid>.<ext>          added images, byte-identical to the original file
    Build/master.heic            the wallpaper container (see §8)
    Thumbs/<entry-uuid>.jpg      thumbnail cache, regenerable
Output/<random>.heic             the file currently set as wallpaper
settings.json                    app state (see below)
```

`project.json`:

```swift
struct PixelSize: Codable, Equatable { var width: Int; var height: Int }

struct WallpaperProject: Codable {
    var id: UUID
    var name: String
    var pixelSize: PixelSize?          // set by the first image ever added, then fixed
    var entries: [ImageEntry]          // order has no meaning; UI sorts by phase
    var lightEntryID: UUID?            // → ap.l; nil → entry closest to noon
    var darkEntryID: UUID?             // → ap.d; nil → entry closest to midnight
    var importedFrom: String?          // original file name, informational only
    var favoriteStored: Bool?          // star in the sidebar; nil → no
    var masterIsCurrent: Bool          // false → Build/master.heic needs a rebuild
}

struct ImageEntry: Codable, Identifiable {
    enum Source: Codable {
        case imported(index: Int)      // image index in Source/imported.heic
        case file(name: String)        // Images/<uuid>.<ext>
        case fileImage(name: String, index: Int)  // image `index` inside Images/<uuid>.heic,
                                                  // a dynamic wallpaper dropped into a project
    }
    var id: UUID
    var source: Source
    var masterIndex: Int?              // image index in Build/master.heic; nil until built
    var phase: SolarPhase
    var original: OriginalTiming?      // how the imported file timed it; nil for added images
    var importedIndex: Int?            // set when an imported image is replaced (§6.6)
}

enum OriginalTiming: Codable {         // for the year preview (§12)
    case sun(altitude: Double, azimuth: Double)   // from `solar`
    case clock(secondsOfDay: Double)              // from `h24`
}
```

`settings.json`:

```swift
struct AppSettings: Codable {
    enum LocationMode: String, Codable { case automatic, manual }
    enum PauseReason: String, Codable { case user, invalidProject }
    var activeProjectID: UUID?
    var locationMode: LocationMode
    var manualLocation: Place?         // coordinate + place name
    var lastFix: Fix?                  // coordinate + timestamp from CoreLocation
    var pauseReason: PauseReason?      // nil = running
    var currentOutputFile: String?     // file name in Output/
    var previousOutputFile: String?    // kept for one more cycle (§9)
    var lastProjection: ProjectionStamp?  // solar day + location + project revision + macOS sun coordinate used
    var macOSSun: MacOSSun.Setting        // automatic | withLocation | withoutLocation (§11)
}
```

### 6.1 SolarPhase: storing "when in the day", independent of date and place

```swift
struct SolarPhase: Codable, Comparable {
    enum Half: String, Codable { case rising, setting }  // before / after solar noon
    var half: Half
    var level: Double  // canonical elevation in −90 … +90, see below
}
```

**Solar day.** "Today" always means the current *solar day*: from solar midnight to the next
solar midnight at the current location. `rising` is solar midnight → solar noon, `setting` is
solar noon → next solar midnight. The half is derived from the hour angle (negative → rising),
never from the azimuth, so it works in both hemispheres. At `level` ±90 the halves meet.

Sort order: rising by ascending `level`, then setting by descending `level`.

**Canonical scale.** `level` uses four canonical anchors that map to today's real altitudes:

| Anchor | Canonical | Real value today |
|---|---|---|
| nadir | −90 | `m` = minimum altitude (solar midnight) |
| astronomical twilight | −18 | `T` |
| horizon | 0 | `H` |
| zenith | +90 | `M` = maximum altitude (solar noon) |

Each half uses its own `m`: the altitude at the solar midnight that starts (rising) or ends
(setting) it. The two differ by at most ~0.4° because the declination changes during the day;
using the exact endpoint keeps level −90 exactly at that midnight.

With `R = M − m` and a minimum band share `s = 0.05`:

```
T = clamp(−18, lower: m + s·R,  upper: M − 2·s·R)
H = clamp(  0, lower: T + s·R,  upper: M − s·R)
```

Mapping canonical → real is piecewise-linear over `[−90, −18] → [m, T]`,
`[−18, 0] → [T, H]`, `[0, 90] → [H, M]`. Properties:

- Wherever the real day has a full twilight band, `T = −18°` and `H = 0°` exactly
  (twilight in absolute degrees, day and night scaled).
- Where it doesn't, bands are squeezed proportionally instead of collapsing. Each band keeps
  at least 5 % of today's range, so all images stay distinct. Examples:
  - Hamburg, Jun 21: `m = −13.0°` → `T = −9.4°`, `H = 0°`.
  - Tromsø, Jun 21 (polar day): `m = 3.1°` → `T = 5.1°`, `H = 7.2°`.
  - Tromsø, Dec 21 (polar night): `M = −3.1°` → `T = −18°`, `H = −5.1°`.
- Continuous in `m` and `M`, so phases drift smoothly with the seasons. Strictly
  monotonic, so it can be inverted (needed for §6.2 and §6.4).
- If `R < 0.5°` (within ~0.5° of a pole), the day is unsupported: keep the previous output
  and show a status message.

### 6.2 Import

**From `solar`:**

1. Fit the reference day: for a candidate latitude φ, convert every `(a, z)` to
   (declination δᵢ, hour angle hᵢ). Choose the φ that minimizes the variance of δᵢ
   (coarse grid, then refine). δ = mean of δᵢ. Mojave: φ = 37.0°, δ = +0.34°,
   RMS 0.15°.
2. Reference anchors from φ and δ: `M_ref = 90 − |φ − δ|`, `m_ref = −(90 − |φ + δ|)`.
   Then `T_ref` and `H_ref` from the §6.1 formulas.
3. Per image: `half` from the sign of hᵢ; `level` = inverse mapping of `a` (clamped to
   `[m_ref, M_ref]`).
4. If the fit RMS exceeds 2° (hand-made metadata): fall back to using the highest image
   as noon, `half` from the signed azimuth difference to it, and image extremes as
   anchors. Show a notice that the times should be checked.
5. `ap.l` / `ap.d` → `lightEntryID` / `darkEntryID`.

Expected Mojave order (test): rising 14, 15, 1, 2, 3, 4, 5, 6; setting 7, 8, 9, 10, 0, 11,
12, 13.

**From `apr`** (light/dark only): the light image gets `(rising, +90)` (noon), the dark image
gets `(rising, −90)` (midnight). Both can be edited afterwards.

**From `h24`:** every `t ∈ [0, 1)` is read as local *apparent solar time* (0.5 = solar
noon) on an equinox day (δ = 0) at 45° N. Hour angle = (t − 0.5) · 360°. Altitude, `half`
and `level` follow from the §6.1 mapping with that day's anchors.

Files without any of these kinds are rejected with a message that points to
"New Empty Wallpaper".

Every imported entry keeps its original timing (`ImageEntry.original`): the stored `(a, z)`
for `solar`, the clock time `t · 24 h` for `h24`, nothing for `apr`. It never affects the
output; it only feeds the comparison in the year preview (§12).

### 6.3 Daily projection (phase → today's metadata)

For each entry, at the current location and solar day:

1. Compute today's `m`, `M`, `T`, `H` (§6.1) and convert `level` to a target altitude.
2. Find the time on today's half at which the sun reaches that altitude. Altitude is
   monotonic within a half, so bisection works.
3. Compute the sun's azimuth at that time.
4. That time is the "appears today at" value shown in the UI. The image is due **around**
   it: shown from halfway after the previous image's time to halfway before the next one's
   (around the clock).
5. The metadata describes these display intervals for **macOS' own evaluation**
   (`MacOSSun`, §13 R1/R6): per interval, two stored positions `{a, z, i = masterIndex}`
   on macOS' sun path (`MacOSSun.Model`: the real sun at the location, or without a location
   latitude 0° on the meridian of the UTC offset at the day's noon; chosen per §11), the model
   sun 1 s after the interval's start and 1 s before its end. Intervals are split where the
   model's half of the day changes (its solar noon and midnight) and at the solar day's
   borders. Between the positions of two neighboring intervals the model sun is nearer to
   the one of the interval it is in, so macOS switches at the interval borders. The points
   lie on the model path, so this also holds for nearest-neighbor matching.
   macOS accepts several entries with the same image index.

The real-sun position of step 3 is only used for the UI (sun glyph). A test evaluates the
written metadata the way macOS does, minute by minute, on four dates of the year. Measured
macOS altitudes were 0.1–0.5° above the model (§13 R6), so a switch can come about 1–2 min
early or late.

### 6.4 Editing the time

The user enters a time `t` within today's solar day. A solar day belongs to the calendar date
of its noon. Times on the previous calendar date (e.g. Berlin in winter: solar midnight 23:56)
are shown with "−1", times on the next date with "+1". The app
computes the sun's altitude and hour angle at `t`, derives `half` and `level` via the inverse
mapping, and stores them.

- A time within 5 minutes of another entry's time today is rejected, because the two images
  would be indistinguishable for macOS.
- A phase change only re-patches the XMP (§8.2). There is no rebuild.
- Tomorrow the image appears at a slightly different, season-correct time.

### 6.5 Default phase for new images

- The first image goes to noon `(rising, +90)`, the second to midnight `(rising, −90)`.
- Each further image goes to the middle of the largest gap between today's times (circular
  over the solar day). When several images are added at once, they are placed one after
  another in file-name order.

### 6.6 Reset to default

Takes back changes to one image (image context menu) or to the whole wallpaper (sidebar context
menu, asks first). The default is the state right after the import, derived from
`Source/imported.heic` (`ImportStandard`), so it needs no stored copy and works for projects
imported earlier.

- Reset are: the phase, a replaced image, and the choice for light and dark mode. The name stays.
- Deleted images do not come back. Images added later have no default: their menu item is
  disabled, and resetting the wallpaper leaves them as they are.
- Wallpapers made from scratch only have the light and dark choice to reset (→ automatic).
- The menu items are disabled when nothing differs from the default.
- A single image is refused if its default time is within 5 minutes of an image that was moved
  or added (§6.4).
- If only imported images remain, the master becomes a clone of the imported file again (§8.3)
  instead of being re-encoded.

### 6.7 Copying settings to other wallpapers

*Copy Settings* and *Paste Settings…* (sidebar context menu, Edit menu with ⇧⌘C / ⇧⌘V) carry the
settings of one wallpaper (`WallpaperSettings`) over to one or several others.

- Copied are the phases of the images and the choice for light and dark mode, where automatic
  stays automatic. Not copied: images, name, favorite mark, and the imported timing (`original`).
- Images are matched by their order in the day. With the same number of images, a night image may
  come just before midnight in one wallpaper and just after it in the other; the order is then
  shifted so that the remaining images still match.
- With different numbers, the settings reach as far as possible, starting at the first image. The
  question warns and lists these wallpapers.
  - Fewer images than times: the last times are left out. If the light or dark image is among
    them, the wallpaper keeps its own choice.
  - More images than times: the last images keep their times. Those that would not come at least
    5 minutes (today, §6.4) after the one before them move back just as far as needed. If the
    solar day ends first, they go on after midnight, up to the first image; if even that is too
    short, they share the time evenly.
- Pasting asks first, as it replaces the times set there. The master stays usable (§8.1).
- The copy is a snapshot: later changes to the source don't matter. It is kept in memory until the
  app quits and leaves the clipboard alone.

## 7. Solar engine

- `SolarCalculator`: NOAA algorithm (declination, equation of time, hour angle,
  altitude/azimuth). Pure Swift, no dependencies.
- **Geometric altitude, no refraction**, both in the metadata and in the UI. The Mojave
  data fit a geometric path with 0.15° RMS. macOS' own altitudes measured 0.1–0.5° above
  the geometric model (§13 R6), at high sun too, so not refraction; not modeled.
- Derived values: solar noon and midnight, today's `m`/`M`, solar-day bounds, inverse
  altitude → time per half.
- `PhaseMapper`: anchor function, canonical ↔ real mapping and its inverse (§6.1).
- `SunPathFit`: reference-day fit for import (§6.2).
- Unit tests against NOAA reference values: Munich on 2026-12-04 and 2026-06-21, Hamburg,
  Tromsø (polar day and night), a southern-hemisphere city, DST change days, and the Mojave
  fit and order.

## 8. HEIC pipeline

### 8.1 Build (only when images are added, replaced or deleted)

- An unedited import needs no build: `Build/master.heic` is an APFS clone of
  `Source/imported.heic`, and `masterIndex = index`.
- Otherwise decode each entry from its source (`Source/imported.heic` at its index, or
  `Images/<file>`), scale to fill and center-crop to `pixelSize`, and encode **once** into a
  new master with `CGImageDestination` (`UTType.heic`, quality ≈ 0.9). Attach the XMP to the
  primary image (`CGImageDestinationAddImageAndMetadata`, `apple_desktop` namespace). Set
  `masterIndex` and replace the old master atomically.
- `pixelSize` is set when the first image is ever added (for imports: the source's primary
  image) and stays fixed after that.
- Runs as a background task with progress in the UI. The current wallpaper stays active
  until the build finishes.
- The project can be edited during a build. Only the encoding runs in the background; it
  never writes `project.json`. At the end the current project is loaded again and only gets
  the new `masterIndex` values, so edits are kept. If images were added or replaced meanwhile,
  the result is discarded and the build starts over.

### 8.2 Daily update (`HEIFPatcher`, no re-encoding)

1. `clonefile()` `master.heic` → `Output/<random>.heic`. Fallback: a regular copy.
2. Parse the box tree: `meta` → `iinf` (find the `mime` item with
   `application/rdf+xml`) → `iloc` (that item's extent).
3. Produce the new XMP packet: the existing packet with only the `solar` attribute
   replaced.
4. Write it:
   - If it fits into the existing extent, overwrite it in place, padding with spaces
     before `<?xpacket end`.
   - Otherwise append it at the end of the file and rewrite the `iloc` extent offset and
     length in place (using the field widths from the `iloc` header).
   - Supported: `construction_method` 0 (file offset). `idat` (1) works only in place.
5. `fsync`, apply as wallpaper (§9), then delete the previous output.

Fallback, only if parsing fails: a full rebuild through ImageIO at background priority.
The previous wallpaper stays until it is done.

The master is never patched. Only clones in `Output/` are.

### 8.3 Import

- Clone the source to `Source/imported.heic` (fallback: copy). The source is opened
  read-only and never written.
- Read the image count, pixel size and `solar`/`apr`/`h24` metadata via `CGImageSource`.
- Create entries with `.imported(index:)` and phases per §6.2. The master is a clone (§8.1),
  so import is instant and lossless.
- Generate thumbnails in the background (`CGImageSourceCreateThumbnailAtIndex` →
  `Thumbs/`).

## 9. Applying the wallpaper

- `NSWorkspace.shared.setDesktopImageURL(_:for:options:)` for every `NSScreen`, with scaling
  to fill (`imageScaling: .scaleProportionallyUpOrDown`, `allowClipping: true`).
- `setDesktopImageURL` takes effect asynchronously: `desktopImageURL(for:)` can return the
  old file for a moment. The previous output file is therefore kept for one cycle.
- Re-apply (without recomputing) on `NSApplication.didChangeScreenParametersNotification`
  and `NSWorkspace.activeSpaceDidChangeNotification`, because the call only affects the
  current Space.
- **Every Space gets the wallpaper:** wallpapers are per Space (§13 R2), and an
  app can only read or set the current Space's. MacDynPaper re-applies the current output
  whenever the active Space changes, whatever that Space showed before. There is no
  foreign-wallpaper detection and no automatic pause: to use another wallpaper, pause
  MacDynPaper first. New Spaces inherit the current Space's wallpaper.
- **Settling checks:** after login, wake or a system update, macOS can put its own wallpaper
  back after MacDynPaper has set its own (seen after a macOS update: the Apple wallpaper was
  shown, every reboot again). So 5, 15, 30, 60, 120 and 300 s after launch and after wake,
  MacDynPaper compares `desktopImageURL(for:)` of every screen with the current output and
  re-applies if one differs. Not while an update runs, not while paused.
- A random file name each time, because macOS caches wallpapers by path.
- Older output files are deleted only after the new one is set, keeping the current and the
  previous file. The same cleanup runs at startup, before the first update. It never runs in the
  background: it would delete an output made in the meantime.

## 10. Scheduling

The app recomputes and re-applies when one of these happens:

- the timer fires at **solar midnight + 1 h** of the current location: a wall-clock timer,
  re-armed after wake, clock changes and time-zone changes;
- **launch and wake from sleep** (`NSWorkspace.didWakeNotification`): if
  `lastProjection` belongs to a different solar day, location, project revision or macOS
  sun coordinate (model switch, or the UTC offset after a time-zone change),
  recompute immediately (catch-up after a night asleep);
- system clock or time-zone change (`NSSystemClockDidChange`, `NSSystemTimeZoneDidChange`):
  re-arm the timer and catch up if the solar day changed. `NSCalendarDayChanged` is
  **not** used;
- location change > 25 km;
- daylight saving time needs no extra trigger: the projection uses the UTC offset at the
  day's noon, so the output made after solar midnight already has the new meridian. Between
  that update and the clock change (≤ ~1.5 h at night) macOS' sun is off by one hour and
  only moves between night images;
- phase edit (patch only), image change (rebuild, then patch), active project change,
  change of the macOS sun setting (§11).

Pending updates are coalesced. Nothing runs while paused.

**Invalid active project:** if the active project is deleted or has fewer than 2 images, the
wallpaper stays in place, updates stop (`pauseReason = .invalidProject`) and General shows
the reason. Activating a project requires ≥ 2 images. Deleting the active project asks for
confirmation. Importing a dynamic wallpaper while no project is active activates it, so the
first import has an immediate effect.

## 11. Location

The images should follow the real sun where the Mac is. MacDynPaper computes the times for
that place and translates them into the sun macOS evaluates (§6.3). macOS uses the Mac's
location when it gets one in time, otherwise its equator model (§13 R6). No file can serve
both: the same altitude belongs to different times in the two models. So the app has a
setting **"Sun position in macOS"**: *Automatic* (default: with location while Location
Services are on system-wide, else without), *With location*, *Without location*. It is
global but shown in every wallpaper view, in the header next to "Active" with a desktop
icon (the header holds what acts on the desktop), so its effect on the times and the
desktop is visible at once; the tooltip explains that System Settings › Wallpaper
says "based on your location" when macOS uses it. Manual selection is a substitute for a
missing automatic fix, not a way to simulate another place; with location, macOS uses its
own fix, so a manual place should be close to the real one.

Source priority:

1. **Manual**, if selected: SwiftUI `Map` (MapKit) with zoom/scroll, tap to place a pin, and
   a search field backed by `MKLocalSearchCompleter`. Stored as coordinate plus place name.
   A hint explains: "The images follow the sun at this place. Choose the place where this
   Mac is."
2. **Automatic** (default): `CLLocationManager`, reduced accuracy, significant-change
   monitoring. The last fix is persisted.
3. **Last persisted fix.**
4. **Time-zone reference location:** coordinates of the current time zone's principal city
   from `/usr/share/zoneinfo/zone.tab`
   (`zone1970.tab` does not exist on macOS 27). Only a fallback for our own times; macOS
   itself does not use it (§13 R6).

- If permission is denied, General offers to switch to manual and shows which source is in
  use.
- City-level precision is enough. 50 km ≈ 2–3 min of solar time.
- No third-party geolocation APIs. MapKit search queries go to Apple.

## 12. Window (SwiftUI)

One AppKit `NSWindow` (§5) whose SwiftUI content is a `NavigationSplitView`. The window
title follows the selection ("General" or the project name) via scene bridging.

**Sidebar:**

- A fixed **General** item at the top.
- Section **Wallpapers**: the projects, the active one marked. Actions in the context menu,
  the toolbar and the File menu: New Empty Wallpaper, Import Dynamic Wallpaper…, Export…
  (§16), Duplicate, Rename, Copy Settings and Paste Settings… (§6.7), Reset to
  Default… (§6.6, asks first), Delete, Set Active, Mark as Favorite. With several selected:
  Export, Paste Settings… and Delete. Rows can be dragged out as files (§16).
  Favorites have an outlined star in front of the name; the order stays alphabetical, and a
  duplicate does not inherit the mark.

**Detail – General:**

- Status: active project, last and next update, location source in use, errors, pause
  reason. After a relaunch with a still-valid output, "last update" is that output file's
  modification time. While paused, "next update" shows "—".
- Pause / Resume.
- Open at login.
- Updates (§18): version, check automatically, install automatically, last check, Check Now.
- Storage (§19): clean up macOS' wallpaper cache, hint while access is missing.
- Location: mode picker, inline map with search, coordinates, place name, hint (§11).

**Detail – project:**

- Image list, sorted by phase, one row per entry:
  - thumbnail (from `Thumbs/`);
  - "today at HH:mm" (with "−1"/"+1" per §6.4), editable via time picker. Shown rounded to
    the nearest minute: the phase → time inversion may land a fraction of a second early,
    and 8:00 must not read as 7:59;
  - sun glyph;
  - phase label (night / twilight / day, rising or setting; "sun at its highest/lowest"
    for level ±90);
  - light/dark badges;
  - a "Now" badge, an accent row background and an accent frame around the thumbnail on the
    image whose time is nearest to now (counted around the clock), i.e. the image macOS
    shows right now (§6.3). Rechecked every 30 s. In a project that is not active the help text
    says "would be shown now". Hidden while the year preview shows another day;
  - context menu: Replace Image…, Use for Light Mode, Use for Dark Mode, Reset to Default
    (§6.6), Delete.
- **Floating preview:** one panel (`PreviewPanelController`) with the large view of the
  selected image. Switching images keeps its place and size, so they can be compared.
  - Opens with a click on a thumbnail (a magnifying glass appears on hover) or with Space;
    Space, Esc or its close button close it. ↑/↓ and clicks on rows switch the image.
  - Floats above the main window without taking the keyboard, so times can be set while it is
    open. While the time popover is open, the list ignores Space and Esc.
  - Shows the image cropped to the wallpaper's format, with its time on the day shown in the
    list and its phase. Decoded at up to 3840 px; the last 6 images stay in memory while open.
  - Position and size are remembered; the first time it opens beside the main window.
  - Not `QLPreviewPanel`: that shows files, but imported images share one file.
- Add images via `+` button, file importer or drag & drop (any image type ImageIO reads).
  Placement per §6.5.

**Drag & drop** (whole window; dropped folders are searched recursively, hidden files and
packages skipped, only files ImageIO reads as images count; a file is "dynamic" if it
carries `solar`/`apr`/`h24` metadata; `.dynpaper` bundles (§16) count as dynamic wallpapers
unless noted otherwise):

- **Sidebar and General** (expectation: every file becomes its own wallpaper):
  - only dynamic wallpapers → import each as a project; the first is activated if none is
    active, the last imported one is selected;
  - exactly one single image and nothing else → a new project named after the file with
    that image;
  - any other mix with single images → abort with an explanation, nothing is imported.
- **Project image list** (expectation: single images for this project):
  - one dropped file that is a dynamic wallpaper → ask whether to extract its images into
    the project. Extracted images keep their phases from the file; a phase closer than
    5 minutes (today) to an existing one goes to the largest gap (§6.5). They reference
    the file via `Source.fileImage` and carry no `original` timing;
  - only `.dynpaper` bundles → import them as wallpapers of their own, as in the sidebar;
  - any dynamic wallpaper among several files or inside a folder → abort with an
    explanation, nothing is added;
  - otherwise add the single images.
- More than 5 files ask for confirmation first, listing up to 5 names ("and N more"), so a
  wrongly dropped folder does no harm.
- If a new wallpaper would get the name of an existing one (compared ignoring case), the app
  warns first: import anyway or cancel, and for several files also import only the new ones.
  This replaces the question about more than 5 files. It also applies to Import Dynamic
  Wallpaper…, but not to images added to a project: their file names are not kept.

**Year preview** (below the project header, separated by a divider: it changes only the
list, never the desktop):

- Labeled "Preview" with an eye icon: a slider from 1 Jan to 31 Dec of the current year and
  the chosen date. On another day than today a banner reads "Preview of 21 Jun. The desktop
  still shows today." with "Back to Today", and the list is tinted.
  The whole list (times, ±1 markers, sun glyphs) then shows that day at the current
  location. Editing a time sets it for the shown day ("Show this image on 21 June at").
- Projects with imported images get an extra grayed column left of our time, with an
  arrow: **when the original file shows the image** on that day.
  - `solar`: simulate macOS (`MacOSSun`: the sun of the current model, nearest altitude in the current
    half) minute by minute over the solar day. Per image, take the moment of smallest
    altitude difference to its stored position among the minutes in which macOS picks it,
    refined to the second.
  - Prefix "≈" when macOS' sun stays more than 3° away from the stored altitude.
  - "—" when the original does not show the image at all on that day.
  - `h24`: the stored clock time.
  - Deleted imported images no longer compete in the simulation.

**Sun glyph** (~36 × 20 pt):

- x = time of the solar day: solar midnight on the left, noon in the middle, solar
  midnight on the right;
- y = altitude, with a horizon line and today's altitude curve;
- a dot at this entry's position, colored by band (night / twilight / day).

**Menu bar** (only while the window is open, §5): app menu (About, Quit), File (New Empty
Wallpaper, Import…, Add Images…, Export… ⌘E), Edit, Window, Help.

## 13. Findings and open points

| # | Topic | Finding |
|---|---|---|
| R1 | How macOS picks the image (undocumented). | Measured with `mdp probe` and test wallpapers: macOS picks the image of **nearest altitude** among the images of the current half (afternoon = stored azimuth > 180°; ties → lowest index). Azimuth counts only for the half. Used in `MacOSSun`, the projection (§6.3), the "Now" marker and the original times (§12). |
| R2 | `setDesktopImageURL` affects only the current Space. | Wallpapers are per Space; a new Space inherits the current one; deleting a Space's file does not blank it immediately (cached). Handled by re-applying on every Space change (§9). |
| R3 | Does macOS 27 accept a multi-image HEIC written by ImageIO with custom XMP as dynamic? | Yes. |
| R4 | `HEIFPatcher` on ImageIO-written files (item layout, `iloc` field widths, `idat`). | The in-place patch works on Apple and ImageIO files, the append path on Mojave. A patched Mojave clone shows the correct image. |
| R5 | Polar regions and degenerate days. | Covered by the §6.1 anchor function; `R < 0.5°` unsupported. Tests. |
| R6 | Which sun macOS computes. | Measured with `mdp probe` on two Macs. When macOS gets the Mac's location in time, it computes the **real sun at that location** (4 samples, rms 0.45°; the original files and the probe changed together). Otherwise it computes the sun for **latitude 0° at the time-zone meridian** (UTC+1 → 15° E), not for the time-zone city: 11 samples, with Location Services off and on, all 0.1–0.5° above the model, while the real sun was 13–45° away. The wallpaper extension's strings confirm both modes ("changes throughout the day, based on your location" vs. "changes throughout the day", plus a log "Querying for location services timed out"). Implemented as `MacOSSun.Model` plus the setting in §11. |
| R7 | Detecting a login-item launch with `SMAppService.mainApp`. | The launch Apple event's flag, else the session-start heuristic (§5). |
| R8 | Switching `.accessory` ↔ `.regular`: menu bar appears, window comes to the front, focus returns. | Switch before showing the window, then `NSApp.activate()` (§5). |
| R9 | No `h24` sample file. (`apr` verified with Sonoma.) | Implemented per the documented layout; unverified. |
| R10 | Login item after rebuilding a locally signed app. | macOS stores the login item with the designated requirement of the registering build, by default `cdhash …`. A rebuilt app then fails validation (`-67050`), status `.notFound`, is not opened at login, and `register()`/`unregister()` fail with error 1. With a team the requirement survives rebuilds. Signed to run locally: remove the entry in System Settings › General › Login Items & Extensions and switch "Open at login" on again; the alert says so (§5). |
| Q1 | Distribution. | Notarized app in a disk image, as a GitHub release; updates through Sparkle (§18). Built from source it is signed to run locally by default and has the same updates. |

## 14. Project layout

The engine is a local Swift package, so it can be tested with `swift test` and shared by the
app and the `mdp` debug command.

```
README.md                   overview for GitHub
docs/images/                README images (app icon, light and dark)
Config/                     Version.xcconfig, BuildNumber.xcconfig (generated, ignored by git)
Scripts/                    bump_build_number.sh (build pre-action of the scheme, §4),
                            swiftpm.sh (swift build/test/run for MacDynPaperKit, built in
                            DerivedData instead of MacDynPaperKit/.build),
                            release.sh (disk image and update feed), make_dmg.sh,
                            dmg_layout.swift, update_sparkle.sh (§18)
MacDynPaper.xcodeproj
MacDynPaper/                app target
    App/                    main.swift, AppDelegate, MainMenu, MainWindowController,
                            AppUpdater (§18), PreviewPanelController, LoginItem, LaunchDetector
    Model/                  AppModel (observable UI state), ErrorText, ExportStaging (§16)
    Scheduling/             UpdateScheduler
    Appearance/             SystemAppearance (reads and sets light/dark mode, §15)
    Location/               LocationProvider, PlaceSearch
    Weather/                WeatherService (loads the weather and keeps it current, §17)
    UI/                     MainView, SidebarView, GeneralView, LocationView, ProjectView,
                            UpdatesView (§18), StorageView (§19),
                            WeatherView (source, station, model, §17),
                            ImageRow, PreviewView (floating preview), SunGlyph,
                            SolarPhase+Text, FileDrop (drop target modifier)
    Resources/              Assets.xcassets, AppIcon.icon, Localizable.xcstrings,
                            InfoPlist.xcstrings
Extensions/                 app extensions for `.dynpaper` files (§16)
    Thumbnail/              ThumbnailProvider (Finder icon, if the file has lost its own)
    Preview/                PreviewController (Quick Look)
Support/                    Info.plist files of the app and the extensions (only the keys Xcode
                            doesn't generate), AppIcon.swift (draws the icon art, see below),
                            DMGArt.swift and DMG/ (background and icon of the disk image, §18)
Vendor/Sparkle/             Sparkle.framework, its tools (bin/), LICENSE, VERSION; unchanged from
                            the official release
MacDynPaperKit/             local Swift package
    Package.swift
    Sources/MacDynPaperKit/
        Solar/              SolarCalculator, SolarDay, PhaseMapper, SunPathFit, MacOSSun,
                            AppearanceSchedule (§15)
        Model/              WallpaperProject, ImageEntry, SolarPhase, AppSettings, ProjectStore,
                            ProjectBundle (`.dynpaper`, §16), ImageScan (classifies dropped
                            files and folders)
        HEIC/               DesktopMetadata (solar/apr/h24 plist + XMP), ISOBMFF, HEICReader,
                            HEICBuilder, HEIFPatcher
        Wallpaper/          Projector (incl. PhaseRules), Importer, OriginalTiming,
                            WallpaperUpdater (output files and rotation), WallpaperApplier,
                            WallpaperCacheCleaner (§19),
                            BundleIcon (light and dark Finder icon, §16)
        Location/           TimeZoneLocation
        Weather/            SkyDimming (weather → felt sun altitude), WeatherSettings,
                            WeatherClients (Bright Sky, Open-Meteo, MET Norway, §17)
    Sources/mdp/            debug command (info, import, list, project, apply, current, set,
                            weather: fetches the weather and shows how it moves the times,
                            fixture, probe: measures where macOS places the sun,
                            probe-file: writes the probe wallpaper for manual tests,
                            diagnose: current wallpaper, its metadata and macOS's schedule
                            next to the app's prediction; --ab sets a re-encoded copy)
    Tests/MacDynPaperKitTests/
                            SolarTests (solar, mapper, fit, rules, calendar helpers,
                            original timing, macOS sun model), HEICTests (metadata,
                            patcher, build, store, import, drop scan and extract, current
                            image, written metadata evaluated like macOS),
                            AppearanceTests (light/dark switch times, §15),
                            BundleTests (export, import, damaged bundles, icon, §16),
                            WeatherTests (darkening model, parsing of the three services, §17),
                            WallpaperCacheTests (which cache entries go, retired outputs, §19)
    Tests/Fixtures/         SolarSample.heic: 16 desert scenes, 160 × 90, 17 KB, with the sun
                            positions of Apple's Mojave wallpaper (written by `mdp fixture`)
```

**App icon:** `MacDynPaper/Resources/AppIcon.icon` (Icon Composer format, macOS 26+) with
two flat layers (glass off): *Sunrise* (light: sun low in the east, dawn sky, sand dunes)
and *Dusk* (dark: sun high in the west, violet sky). `hidden-specializations` show exactly
one of them per appearance (an `AppIcon.appiconset` would ignore appearance variants on
macOS). The README shows exports of both in `docs/images/`. Regenerate the layers with
`swift Support/AppIcon.swift light|dark <out.png>` (1024 px, full bleed).

## 15. Light and dark mode

macOS' own "Auto" appearance switches at times that often do not match sunrise and sunset at
the Mac's location, like its handling of the wallpapers (§13 R6). MacDynPaper can take over:
a switch in General, off by default (`AppSettings.appearance`).

- **Times.** Light mode starts at sunrise, dark mode half an hour before sunset
  (`AppearanceSchedule.darkLead`: by then it is too dim for light mode), at the resolved location
  (§11, not macOS' sun model). Sunrise and sunset are the standard ones (geometric altitude
  −0.833°: refraction plus the sun's radius), so they match published times. They are taken
  as the phase `level = −0.833` on the canonical scale (§6.1): on days with a full twilight
  band that is exactly the standard time; in polar day and night the squeezed bands still
  give one switch to light before noon and one to dark after it.
- **Offsets.** Each switch has its own offset in minutes, relative to the computed time
  (for dark mode: relative to half an hour before sunset)
  (−180 … +180, steps of 5). General shows today's sunrise and sunset, the resulting switch
  times and the next switch.
- **Applying.** There is no public API, so the app asks System Events
  (`tell appearance preferences to set dark mode to …`) through `NSAppleScript` on a
  background queue. This needs the `com.apple.security.automation.apple-events`
  entitlement, `NSAppleEventsUsageDescription` and the user's consent (Privacy & Security ›
  Automation); a denial shows a notice with a button to that pane. Nothing is sent when the
  system already shows the due mode.
- **Manual changes hold** until the next switch: the app applies a mode only when a switch
  has passed since the one it last applied (same mode within 6 h counts as the same switch,
  so small location or clock changes do not re-apply). Switching the feature on or changing
  an offset applies the mode due now.
- **Triggers:** a timer at the next switch (5 s tolerance), launch, wake, clock and time-zone
  changes, location changes. Pause (§10) affects only the wallpaper.
- If macOS' Appearance is set to Auto, General warns that macOS will switch as well and
  links to the Appearance settings; the app does not change that setting itself.

## 16. Export and import

A wallpaper can be taken to another Mac with all its changes, as one file with the extension
`.dynpaper` (`ProjectBundle`).

**Format.** A package (a folder the Finder shows as one file) with the layout of a project
folder (§6):

```
Name.dynpaper/
    project.json            the project, as in the store
    Source/imported.heic    the imported original, if there is one (Reset to Default needs it)
    Images/                 added images
    Thumbs/                 small images for the Finder and Quick Look
    Icon\r                  the Finder icon (hidden)
```

- Image files are copied byte for byte, including any metadata such as a photo's place.
- Left out: `Build/` (the importing Mac makes it again), the favorite mark and everything that
  belongs to the Mac rather than the wallpaper (§11, §15).
- The type `de.cafe-megabyte.dynpaper` is declared in the app's Info.plist. It is fixed, even if
  a developer changes the bundle ID.

**Export:**

- File menu and context menu "Export…": one wallpaper → save panel; several → choose a folder.
  In a folder nothing is replaced: a taken name gets a number.
- Dragging rows out of the sidebar. The files are written when the drag starts, into a temporary
  folder (`ExportStaging`; cleared of folders older than a day). No file promises, because not
  every app takes them. The images are cloned, so even a 6K wallpaper takes less than half a
  second. Dropping the rows on the app's own window does nothing.
- Empty wallpapers cannot be exported.

**Import:** Import Dynamic Wallpaper…, drag & drop into the window (§12), double-click, or drop
on the app's icon (§5).

- The wallpaper gets a new ID, so the same file can be imported twice, and the name it had, or
  the file's name if the file was renamed. The question about taken names (§12) applies.
- If all images come from the imported original, that file becomes the master at once (§8).
  Otherwise the images are encoded first, as after adding images.
- Bundles come from other Macs, so nothing in them is trusted: only the files the manifest refers
  to are copied; symbolic links, paths out of the bundle, missing images, impossible values and
  duplicate IDs are refused, and nothing is left behind.

**Finder icon:** the light image, and in dark mode the dark one.

- `BundleIcon` writes a custom icon into the bundle (`Icon\r`, type `icns`). An `icns` can
  contain a second set of images for dark mode; macOS switches by itself. It needs no app, so
  the icon also shows on a Mac without MacDynPaper.
- The mark "has a custom icon" is an extended attribute of the bundle folder. Some ways of
  sending lose it, e.g. a zip archive. Then the thumbnail extension draws the icon from the
  images. It looks at the appearance when it draws, and macOS caches the result, so this icon
  may keep the old appearance for a while after a switch.

**Quick Look** (preview extension): the image for the current appearance, up to 16 images
through the day, name, number of images and size.

Both extensions are sandboxed, as macOS requires, and read only the file they are given.

**Testing:** LaunchServices does not offer apps inside temporary folders as the default app, so
double-clicking finds no app for a build in `/private/tmp`.

## 17. Weather

The sun alone fits a clear sky. Under thick clouds it is still dark at sunrise and gets dark
early in the evening; at noon it makes no difference which image is due. So the weather moves
the times around sunrise and sunset, for the wallpaper and for light and dark mode. Off by
default (`AppSettings.weather`).

- **Felt sun.** The weather gives a factor by which it is darker than under a clear sky
  (`SkyDimming`):
  - from radiation, where the clear sky would give at least 50 W/m² (sun above about 5°):
    clear sky by Haurwitz, factor = clear / measured or forecast, at most 20;
  - otherwise from the clouds: cover `N = 1 − (1 − low)(1 − 0.7 · middle)(1 − 0.2 · high)`,
    or the total cover where there are no layers; share of light `1 − 0.75 · N^3.4` (Kasten
    and Czeplak, at most 4 × darker); fog (or visibility below 2 km) up to × 2, rain up to × 1.5.
  - Near the horizon the clear sky gets about 2.2 × darker per degree (about 700 lx at sunset,
    3 lx at −6°). So the factor is a sun lower by `log(factor) / log(2.2)` degrees (at most 4°).
  - The shift applies in full from −8° to +5° and fades out to +12° and −18°, so the felt
    altitude stays monotonic and noon in winter and the night are unchanged.
  - Measurements (station, satellite) win up to 15 minutes after the last one. After that the
    forecast is used, corrected by its error at the last measurement, which fades with 90
    minutes. Values between samples are interpolated, radiation over gaps of up to 2 h, clouds
    up to 7 h.
- **Times.** `SolarDay.time(for:dimming:)` finds when the felt altitude reaches the phase's
  altitude. The projection of the wallpaper (`Projector`, `weatherShift` per image) and the
  light/dark switches (`AppearanceSchedule`, `weatherShift` per switch) use it. Editing stays
  by the sun alone: the image list shows the time by the sun, and below it, with a cloud, the
  time the weather gives today. The year preview ignores the weather.
- **Sources** (`WeatherClients`), chosen in the wallpaper header next to "Sun position in macOS"
  (global, but where its effect shows), details in a popover:
  - *Bright Sky* (brightsky.dev, DWD data, Germany): hourly observations of the nearest stations
    and MOSMIX forecasts, plus the latest 10/30-minute observation. Automatic asks by place, and
    Bright Sky fills missing values from other stations; a chosen station gives only its own
    values. The station list shows the nearest observing stations that report clouds or
    radiation themselves (asked one by one). Attribution: Deutscher Wetterdienst.
  - *Open-Meteo*: model forecast (hourly cloud layers, visibility, rain; radiation every 15
    minutes), model selectable (automatic, ICON-D2, ICON-EU, Météo-France, ECMWF), plus satellite
    radiation of the past hours. The satellite API also returns values for later hours, filled
    from models: only hours that have ended count. Free for non-commercial use, CC BY 4.0.
  - *MET Norway* (Locationforecast, CC BY 4.0): cloud layers, fog, rain; forecast only. Asks for
    a User-Agent that names the app.
  - Places are sent rounded to 0.01° (about 1 km). One retry on 502/503/504.
- **Loading** (`WeatherService`): every 15 minutes while the sun is between −20° and +15° (MET
  Norway: 30), otherwise when it gets there, at the latest after 3 hours; also on wake, on a
  change of source and after a move of 2 km. Data older than 12 hours is dropped; a failed load
  keeps the last data until then.
- **Applying.** New weather moves the light/dark timer. A switch already made is not taken back
  when the weather moves it into the future again. The wallpaper is rewritten when an image moves
  by 2 minutes or more (`ProjectionStamp.weatherShifts`).
- `mdp weather [--source brightsky|openmeteo|met] [--model M] [--station ID] [--stations]`
  prints the darkening through the day and the moved sunrise and sunset.

## 18. Distribution and updates

**Feed.** `SUFeedURL` is `…/releases/latest/download/appcast.xml`: GitHub redirects it to the file
of the latest release, so there is no server and no GitHub Pages. Each release has two files,
`MacDynPaper.dmg` and `appcast.xml`; the feed lists only its own version and points to the image at
`…/releases/download/v<version>/`. No delta updates: the app is only a few MB.

**Trust.** The image and the feed are signed with an EdDSA key (`SUVerifyUpdateBeforeExtraction`,
`SURequireSignedFeed`). The private key is in the login keychain of the Mac that makes releases. If
it is lost, installed copies can't trust a feed signed with a new key right away. With an empty
`SUPublicEDKey` the app has no updater and shows no update settings.

**Privacy.** No system profile (`SUEnableSystemProfiling` off). The request has the app's version in
the User-Agent and a fixed `Accept-Language`, so not even the languages of the Mac are sent. GitHub
sees the IP address, as with any download.

**In the app** (`AppUpdater`):

- Checks once a day, on by default (`SUEnableAutomaticChecks`), without asking first.
- With *Install automatically* off, an update found in the background opens behind other windows. The app becomes `.regular` until the
  update session ends, with a badge on its Dock icon; a click on the icon brings up the update.
- *Install automatically* (on by default, `SUAutomaticallyUpdate`): Sparkle would wait until the app quits, which for this
  app means never. So the app installs as soon as its window is closed and no wallpaper is being
  built, and relaunches. `SilentRelaunchDate` in the defaults tells the new version to start
  without a window; it is valid for 5 minutes.
- Debug builds turn off library validation (`RUNTIME_EXCEPTION_DISABLE_LIBRARY_VALIDATION`), because
  signed to run locally the app and Sparkle have no team in common.

**Disk image.** `make_dmg.sh` fills a writable image, `dmg_layout.swift` gives it its look, and the
result is compressed (ULMO). The layout is written directly as `.DS_Store`, not by Finder and
AppleScript: no permission, no windows, no timing. Finder shows the names below the icons in black
even in dark mode when a window has a background picture, so they lie on a dune of medium
brightness. Tested on macOS 27.3.

## 19. macOS' wallpaper cache

**The bug.** The wallpaper agent stores an uncompressed bitmap of every image it has shown, for every
screen size, in `~/Library/Containers/com.apple.wallpaper.agent/Data/Library/Caches/com.apple.wallpaper.caches/extension-com.apple.wallpaper.extension.image`,
and never deletes it (FB13536275, fixed in macOS 15.1; back since macOS 26, FB20636593; seen on
27.3.1). Every output has a new name (§9), on purpose: macOS must take it for a new file. So each one
leaves up to one bitmap per image, 27 MB each at 3456 × 1944 and 59 MB at 5K.

**Which entries are ours.** An entry is named `<SHA-256 of the image file's path>-<width>-<height>-<image
index>-<modification date as hex double>.bmp`. `WallpaperCacheCleaner` deletes the entries whose hash
is that of a *retired* output, and nothing else.

**Retired outputs** (`AppSettings.retiredOutputs`): when an output is set, the one before the previous
one retires. The list is cleaned at launch and after every update. A cleaned output is forgotten 7
days after it retired, not at once: a Space or display that still has it can make macOS cache it
again (seen 5 h after it was replaced). While cleaning is off, no outputs are remembered. Without
access the list keeps the newest 1000. Entries from before this feature are not known and stay.

**Access.** macOS 27 doesn't ask whether an app may access the container of another one: it refuses and
shows "Data Access Blocked" for every attempt. So the app doesn't touch the folder until the user has
chosen it in an open panel, which gives access. `AppSettings.cacheAccess` remembers that; if an
attempt is refused later, it goes back to denied and there are no more attempts.

**In the app.** A switch in General, on by default. When the window opens and there is something to clean
up, the app asks once; after that General shows a hint with *Allow Access…*.

Apple doesn't support changing this folder. If macOS deletes old entries itself again, remove this.
