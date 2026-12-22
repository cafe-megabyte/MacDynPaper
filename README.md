<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/icon-dark.png">
    <img src="docs/images/icon-light.png" width="128" height="128" alt="MacDynPaper icon: the sun's path over desert dunes">
  </picture>
</p>

<h1 align="center">MacDynPaper</h1>

<p align="center"><b>Dynamic wallpapers that follow the real sun – wherever you are, all year round.</b></p>

macOS dynamic wallpapers are meant to show the right picture for the time of day: dawn in the
morning, bright daylight at noon, a sunset in the evening, the night sky after dark. But they
only get it right on a few days of the year, and only in some places.

Every dynamic wallpaper was made for **one day at one place**. Apple's Mojave wallpaper, for
example, describes a day in early spring at the latitude of California. Anywhere else, and on
every other day, the sun runs a different course, and the pictures drift away from what you
see outside your window. In a northern winter, the midday pictures never show up at all,
because the sun never climbs as high as they expect. And when macOS doesn't know where your
Mac is, it calculates the sun for the equator: on a December evening in Germany, the desktop
still glows with sunset light at 6 pm, long after dark; in June it switches to night while
the sun is still up.

**MacDynPaper fixes that.** Every night it adjusts your wallpaper to the next day's sun at
your location. Dawn comes at dawn, the sunset picture at sunset – in Munich in December and
in Madrid in June.

## Features

- **Use the wallpapers you already have.** Import any dynamic wallpaper (`.heic`), including
  Apple's own and third-party ones. Your original files are never changed.
- **Make your own.** Start an empty wallpaper and drop in your photos – a timelapse from
  your balcony, a series from your last trip. Any image format macOS can read works.
- **See and set the time of every picture.** Each picture shows when it appears today. Want
  the sunrise photo at exactly 7:30? Type it in. From then on it follows the seasons
  naturally.
- **Go back any time.** Right-click a picture or a whole imported wallpaper and choose
  *Reset to Default* to take back your changes.
- **Reuse your settings.** Right-click a wallpaper and choose *Copy Settings*, then select one or
  more others and choose *Paste Settings…*: they get the same times and the same choice for
  light and dark mode. If the number of pictures differs, MacDynPaper warns you and goes as far
  as it can.
- **Compare pictures up close.** Click a picture or press Space for a large floating preview.
  It stays in place while you step through the pictures with the arrow keys.
- **Take it to another Mac.** Drag a wallpaper from the list to the Finder, or choose
  *File › Export…*: you get one `.dynpaper` file with all pictures and your changes. On the
  other Mac, double-click it or drop it into the window. In the Finder it shows its own light
  or dark picture as its icon, and Space shows a preview.
- **Look ahead.** A preview slider shows the times on any day of the year, next to the times
  of the original file, so you can see what the app changes.
- **Light and dark mode.** Choose which picture to show when you set a static appearance.
  Optionally, MacDynPaper switches the Mac between light and dark mode itself, at sunrise
  and half an hour before sunset where you are, each shifted by as many minutes as you like.
- **Weather.** Under thick clouds it stays dark longer in the morning and gets dark earlier in
  the evening. Optionally, MacDynPaper moves the pictures and the switch between light and dark
  mode by the clouds around sunrise and sunset, with data from the Deutscher Wetterdienst
  (through Bright Sky, with a choice of station), Open-Meteo (with a choice of weather model) or
  MET Norway. At midday nothing changes.
- **Invisible.** MacDynPaper runs in the background with no Dock icon and no menu bar item.
  Open it again from the Applications folder or Spotlight when you want to change
  something.
- **Private.** Your location stays on your Mac. The map and place search in
  the location settings load data from Apple. If you turn on the weather, the service you choose
  gets your location, rounded to about 1 km. Once a day MacDynPaper asks GitHub for a new
  version; the request contains only the version of the app. You can turn that off.
- **Up to date.** New versions come straight from the releases on GitHub and install themselves
  while the window is closed. If you prefer to be asked first, turn that off.
- **English and German.**

## Requirements

- macOS 27 or later, Apple silicon
- Xcode 27.2 to build

## Installing

Download `MacDynPaper.dmg` from the
[latest release](https://github.com/cafe-megabyte/MacDynPaper/releases/latest), open it and drag
MacDynPaper to the Applications folder. Or build it yourself:

## Building

```bash
git clone <this repository>
open MacDynPaper.xcodeproj
```

Choose **Product › Run**. That's it: without a team the app is signed to run locally, so you
don't need an Apple developer account.

To sign with your own team, choose it in the *Signing & Capabilities* tab of the app and of
both Quick Look extensions. If Xcode reports that the bundle ID is taken, change it there too.

The version is set in one place, `MARKETING_VERSION` in `Config/Version.xcconfig`; please don't
change it in a target's *General* tab. Every build gets a new build number (date and time),
which a pre-action of the scheme writes to `Config/BuildNumber.xcconfig`. To keep the number for
the next build only, set `KEEP_BUILD_NUMBER = YES` in that file. If you add a scheme, give it
the same build pre-action.

The project builds offline. Its only third-party code, the update framework
[Sparkle](https://sparkle-project.org), is included in `Vendor/Sparkle`.

The engine is a Swift package with its own tests. Run them with the wrapper, which builds in
Xcode's DerivedData instead of a `.build` folder in the project:

```bash
Scripts/swiftpm.sh test
```

## Releasing

Everything needed comes with macOS, Xcode and this repository.

**Once:** create the key that signs the updates. The private key goes to your login keychain, the
public key into the app:

```bash
Vendor/Sparkle/bin/generate_keys
/usr/libexec/PlistBuddy -c "Set :SUPublicEDKey $(Vendor/Sparkle/bin/generate_keys -p)" Support/MacDynPaper-Info.plist
```

Keep a copy of the private key in a safe place (`generate_keys -x <file>` exports it, `-f <file>`
imports it on another Mac), and never put it into the repository. While the public key is empty,
the app has no update function.

**For every version:**

1. Raise `MARKETING_VERSION` in `Config/Version.xcconfig`, commit and push.
2. In Xcode choose *Product › Archive*, then *Distribute App › Direct Distribution*, and export the
   notarized app, for example to the desktop.
3. Make the disk image and the update feed. The notes for the update window are optional:

   ```bash
   Scripts/release.sh ~/Desktop/MacDynPaper.app notes.md
   ```

4. On GitHub create the release `v<version>`, attach `MacDynPaper.dmg` **and** `appcast.xml`, and
   publish it as the latest release. Older releases can stay.

Installed copies read `appcast.xml` from the latest release, so a release without it stops the
updates until the next one.

To update Sparkle itself, run `Scripts/update_sparkle.sh`. It loads the latest release from GitHub
and checks it; then build, test and commit `Vendor/Sparkle`.

---

## How it works

The rest of this page is for the curious and for contributors.

### What a dynamic wallpaper stores

A dynamic wallpaper is a HEIC file with several images. Its XMP metadata
(`apple_desktop:solar`) holds a sun position – altitude and azimuth – for each image. macOS
computes where the sun is right now and shows the image whose stored position matches best.

Those positions were taken on one day at one place. Apple's Mojave file, for example, fits
the sun path of the March equinox at 37° N almost exactly (0.15° error). Third-party
wallpapers usually copy Apple's numbers and arrange their photos to roughly fit. So the
numbers really mean *"this picture belongs to this moment of the day"*, not physical truth.

### What MacDynPaper does

1. **On import** it fits the file's sun positions to a real sun path and turns each image's
   position into a **phase**: before or after noon, and a level between deepest night (−90)
   and the highest sun (+90). Twilight keeps its astronomical meaning (sun 0° to 18° below the
   horizon); day and night are scaled to the day's range. A phase means the same moment of
   the day anywhere, in any season – also in polar summer and winter, where the bands are
   squeezed instead of vanishing.
2. **Every night** (one hour after solar midnight, and after wake or a move of more than
   25 km) it maps each phase onto the coming day's real sun path at the Mac's location. That
   gives each image its time of day. Each image is due from halfway after the previous
   image's time to halfway before the next one's.
3. It writes these intervals as new sun positions – positions for **the sun macOS will
   compute**, so that macOS switches images at exactly those times – and sets the result as
   the wallpaper.

The images are encoded only when you add, replace or delete pictures. The daily update
clones the file (APFS, no extra space) and rewrites only the few hundred bytes of metadata
inside it.

### How macOS picks the image

Apple doesn't document this. We measured it with a test wallpaper of 722 numbered images
(`mdp probe`):

- macOS looks only at the images stored for the current half of the day (afternoon: azimuth
  above 180°) and picks the one whose **altitude** is nearest to the sun's. The azimuth
  counts only for choosing the half.
- macOS computes the **real sun at the Mac's location** when it knows that location in time.
  System Settings › Wallpaper then says the wallpaper changes "based on your location".
  Otherwise it computes the sun for **latitude 0° on the meridian of your time zone's UTC
  offset** (for UTC+1, 15° E) – an equatorial sun, which in a European winter is far off.

The same altitude belongs to different times in these two models, so one file can't serve
both. The setting **Sun position in macOS** in every wallpaper view decides which one the
app writes for: *Automatic* (with location while Location Services are on), *With location*
or *Without location*. If the pictures change at the wrong times, try the other one.

### Project layout

```
MacDynPaper/       the app: AppKit lifecycle, SwiftUI window, scheduling, location
Extensions/        Finder icon and Quick Look preview for exported wallpapers
MacDynPaperKit/    Swift package with the engine
  Solar/           sun calculator (NOAA), phase mapping, sun-path fit, macOS' sun model
  HEIC/            metadata codec, HEIC reader and builder, in-place metadata patcher
  Wallpaper/       import, daily projection, output files, applying the wallpaper
  mdp/             command-line tool for testing and diagnosis
Config/            version, build number and code signing settings
Scripts/           build number, tests, disk image, release, update of Sparkle
Support/           Info.plist files, app icon and disk image art
Vendor/Sparkle/    the update framework and its tools, unchanged
docs/images/       images for this page
PLAN.md            the full design: data model, phases, HEIC pipeline, measurements
```

### The `mdp` tool

`mdp` uses the same engine and the app's data. A few useful commands:

```bash
Scripts/swiftpm.sh run mdp info <wallpaper.heic>   # metadata and sun-path fit
Scripts/swiftpm.sh run mdp diagnose     # what macOS shows now and what it should show
Scripts/swiftpm.sh run mdp probe        # measure where macOS places the sun
Scripts/swiftpm.sh run mdp weather      # how the weather moves sunrise and sunset
```

Run `Scripts/swiftpm.sh run mdp` without arguments for the full list.

### Limitations

- One wallpaper for all screens and Spaces.
- Not supported within about half a degree of the poles.
- Wallpapers with fixed clock times (`h24`) can be imported but are always written as
  sun-based wallpapers. No `h24` sample file has been available to test the import.

## License

MIT – see [LICENSE](LICENSE).

---

Proudly generated with Claude.
