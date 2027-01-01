# PosterKit field notes

What we learned while building a third-party lock screen / home screen wallpaper for iOS with Apple's private `PosterKit` framework: no jailbreak, no exploit, no private entitlement, ordinary development signing.

Last updated: 2027-01-01. Tested with Xcode 27.3 (27C47) and iOS 27.3.

The findings come from building **iDynPaper** (`iOS/`), the wallpapers of MacDynPaper on an iPhone, and from experiments with animated wallpapers before it. How iDynPaper is built and why is in §3; how its app and its poster work together is described in the code, starting with `PosterStore.swift` and `Poster.swift`.

**How to read this.** Every finding carries one of these marks:

| Mark | Meaning |
|---|---|
| 📱 | Seen on a real iPhone (iOS 27.3, not jailbroken) |
| 🖥 | Seen in the iOS 27.3 simulator only |
| 🔎 | Read from the runtime or from Apple's own bundles, not exercised |
| 🌐 | Reported by someone else, not reproduced here |
| ❓ | Assumption or open question |

PosterKit is private API. Anything here can change with any iOS update, and App Store review does not accept private API.

---

## 1. The short version

1. A normal app can ship an ExtensionKit extension for the extension point `com.apple.posterkit.provider`. iOS lists it in the wallpaper gallery, and the user can pick it like one of Apple's. 📱
2. No private entitlement is needed on our side. The one that matters, `com.apple.runningboard.posterkit.host`, belongs to the *host*, and PosterBoard already has it. 📱
3. **iOS suspends the poster process a few seconds after the last event, but keeps rendering its layers.** An endless animation therefore runs forever, even behind an open app, and no timer of ours can stop it. Every animation must be finite. 🖥
4. The app can hand configurations to the wallpaper, and the user can pick one while setting it. 🖥
5. iOS can wake the poster at an exact time and can deliver taps. 🖥 But a wake-up costs the still image for the locked phone (§8). 📱
6. On a **locked** phone with the screen on, only Apple's posters run live. Ours is killed at once, and iOS shows a stored still image. 📱 The poster can ask for a new one with `noteContentSignificantlyChanged` (§8). 🖥

---

## 2. Architecture

```
SpringBoard ── shows the wallpaper scene
PosterBoard ── gallery, switcher, editor host, snapshots, data store
   │  starts and hosts (holds the entitlement)
   ▼
Poster.appex ── our code; renders into UIViews given to us
   │  layer tree
   ▼
backboardd / render server ── draws, also while our process is suspended
```

- Our code never asks for a privileged operation. The system launches the extension and gives it views, so no entitlement check hits us.
- `EXExtensionPointIsPublic = false` in PosterKit's `NSExtensionSDK` dictionary does not block third parties. 📱
- Several instances run at the same time: one live renderer, separate ones for each snapshot, and one for the editor. Never assume a singleton, and do not share mutable files between them without coordination. 🖥

## 3. Project setup

| Item | Value |
|---|---|
| Product type | `com.apple.product-type.extensionkit-extension` |
| Location in the app | `App.app/Extensions/Poster.appex` |
| Entry point | `LD_ENTRY_POINT = _NSExtensionMain` |
| Linking | `PosterKit.tbd` stub plus hand-written `.swiftinterface` files and an Objective-C module |
| Optimisation of the poster target | **`-Onone` and `singlefile`, also in Release** |

Why no optimisation: with it, the compiler calls Apple's `cfc` initialisers directly and allocates Apple's classes with the size known from our stub. If the stub is smaller than the real class, that corrupts memory. Unoptimised code goes through the normal allocating initialiser.

### Extension structure

```swift
@main struct Poster: _AppExtension {
    var body: PRProviderConfiguration<[_AnySceneConfiguration]> {
        PRProviderConfiguration(updatingDelegate: Updater()) {
            [_AnySceneConfiguration(erasing: PRRenderingConfiguration { Renderer() }),
             _AnySceneConfiguration(erasing: PREditingConfiguration { Editor() })]
        }
    }
}
```

### iDynPaper

Only for one's own iPhone, signed with one's own team: no App Store, no TestFlight. To build it, choose your team and replace the bundle IDs and the App Group with your own (in the project, both entitlements files and `PosterStore.swift`).

These settings look like mistakes, but are needed:

- **Only the poster target is unoptimised**, for the reason above. The Swift package linked into it is compiled normally. 📱
- **Only the poster target has `iOS/PosterKit` in its search path.** The declarations there also replace the real modules ExtensionFoundation and ExtensionKit, which the app must not see.
- **The poster uses the Swift 5 language mode**, app and package Swift 6. Swift 6 adds checks at run time to callbacks, and we don't know for sure on which threads PosterKit calls. 📱
- **`ENABLE_DEBUG_DYLIB = NO`**: otherwise Xcode moves the code of debug builds to a separate library. The extension goes to `$(EXTENSIONS_FOLDER_PATH)`.

### Info.plist keys

| Key | Purpose |
|---|---|
| `EXAppExtensionAttributes/EXExtensionPointIdentifier` | `com.apple.posterkit.provider` |
| `PRSupportedRoles`, `PRDefaultRole` | `PRPosterRoleLockScreen`. Others seen in Apple's bundles: `…IncomingCall`, `…Ambient` (StandBy), `…Backdrop` 🔎 |
| `PRSupportsGallery` | Show up in the gallery |
| `PRStaticDescriptors` | Fixed list of gallery entries |
| `PRHasDynamicDescriptors` | `true`: entries come from `updateDescriptors` in code |
| `PRDescriptorRefreshFrequency` | `DEFAULT` in Apple's Photos poster 🔎 |
| `PRWantsLocation` | Used by Weather and Astronomy 🔎 |
| `UIApplicationShowsViewsWhileLocked`, `UIApplicationSystemWindowsSecureKey` | Lock screen rendering |
| `CFBundleDevelopmentRegion` | Apple's editor UI runs *inside our extension*, so without this its buttons are English |

### The round button at the top of the gallery

`hero: true` in `PRStaticDescriptorGalleryOptions` asks for the round button. The picture is a **separate** key. Without it the circle stays empty, which is what we saw on the phone. 📱

```xml
<key>PRStaticDescriptorGalleryOptions</key>
<dict><key>hero</key><true/></dict>
<key>PRStaticDescriptorSnapshot</key>
<dict><key>Hero</key><string>NameInAssetCatalog</string></dict>
```

The name refers to an image in the **extension's own** asset catalog. Apple's Photos poster is built this way (`CreateAFacePhotos`, 192 px at 3x). 🔎 `Hero-Mica` names an animated Core Animation package instead. The simulator never shows the button for third-party posters, so the fix still has to be confirmed on the phone. ❓

---

## 4. Lifecycle and state

`renderer:didUpdateEnvironment:withTransition:` is the main source of information. The environment object answers these keys through KVC (always check `responds(to:)` first):

| Event | What arrives 🖥 |
|---|---|
| Unlock | `unlockProgress` 0 → 1, one callback per frame, about 0.7 s |
| Lock | `unlockProgress` 1 → 0, about 1.3 s |
| Screen off | First `isLowLuminance = 1`, `luminance = 1`, then `backlightProgress` 1 → 0 over about 1.2 s |
| Screen on | `isLowLuminance = 0`, `luminance = 2`, then `backlightProgress` 0 → 1 over about 1.2 s |
| Pull down notification centre | `unlockProgress` runs back to 0, as if locking |
| **App opened** | No documented signal. See below |
| Snapshot | A separate instance with `isSnapshot = 1`; lock and home previews differ in `unlockProgress` 0 / 1 |

`isWallpaperObscured` stayed 0 in everything we tried, including an app in front.

### Detecting an app in front

When an app opens, iOS lowers the memory priority of our scene, and the change reaches us as an environment update about 0.5 s later: 🖥

```
windowScene._FBSScene.settings.jetsamMode   0  → nothing in front
                                            ≠0 → an app is in front
```

This is a side effect, not an API. Use it as a shortcut only, never as the only thing that stops an animation.

### The process gets suspended

`runningboardd` log after waking the screen at 12:53:20.6: 🖥

```
12:53:24.938  …poster… Suspending task.   →  running-suspended
```

- Timers, `DispatchQueue.asyncAfter` and `CADisplayLink` do not fire after that.
- Layer animations already committed keep running, because the render server draws them.
- So a timer cannot stop an endless animation: one that should have ended after 6 s was still running 18 s later.

### Other behaviour

- After a restart of the simulator the poster comes back by itself. 🖥
- If the poster process is killed, iOS starts it again within seconds. 🖥
- A cross-fade needs no second layer: set `contents` of a `CALayer` to the new image and add a finite `CABasicAnimation` for `contents` from the old one. Started in a wake-up on the home screen, it ran smoothly to the end. 🖥
- **A change can be put on the screen in advance.** Lay the next image on top, with a finite `opacity` animation from 0 to 1 whose `beginTime` lies in the future and whose `fillMode` is `.backwards`. The render server starts it on time while the poster process is suspended. Tested on the home screen, 53 s ahead. While it waited, both `backboardd` and the poster used 0.0 % CPU. 🖥 Take it away when the screen goes off or an app covers the wallpaper, unless it has begun.
- An ordinary timer is no help: the process is suspended a few seconds after the last event, and the timer only fires with the next one. 🖥
- Reinstalling the app while its poster is active switches the phone to the previous wallpaper. The configuration stays in the switcher. 🖥
- A poster that crashes at every start is given up after about 15 attempts, and iOS uses another wallpaper. 🖥
- Deleting the app removes the poster and restores the previous wallpaper. 🖥
- `renderer:shouldDropExcessResourcesWithCompletionHandler:` arrives about 1 to 2 s after transitions. It is a good moment to free memory. 🖥

---

## 5. Performance

### Measurements

Simulator, CPU of the render process (`backboardd`), 100 % = one core. Useful for comparison only; these are not battery figures for a phone. 🖥

| State | Endless particle animation | The same with finite motion |
|---|---|---|
| Home screen, at rest | 11.1 % | **0.0 %** |
| **App in front** | **8.1 %** | **0.0 %** |
| Screen off | 0.6 % | 0.2 % |
| Home screen, during motion | n/a | 6.4 % |
| Lock screen, at rest | 14.5 % | 4.6 % (Apple's still wallpaper: 5.4 %) |

iDynPaper, a still image that then changed by `nextWakeDate`, measured the same way over 8 s each: app in front 0.0 %, screen off 0.5 %, lock screen at rest 6.4 %; its own process 0 % throughout. Memory of the poster process: 17 MB after the start with one image in screen size, up to 48 MB around a cross-fade. 🖥 The limit on a phone is in §10.

- The rest on the lock screen is the lock screen itself, not the wallpaper.
- The poster process stays near 0 % in every state. **Measuring only your own process hides the entire cost.**
- iOS does stop everything when the screen is off, but it does *not* stop a wallpaper behind an open app.

Someone else's figures from a real iPhone point the same way 🌐 ([source][iceorange]): still image 5.7 %, endless animations 32 to 38 %, one single rotating 29 pt star 26.3 %, an animated layer with opacity 0 still 34.7 %, motion only during transitions 4.0 %. The size of the moving thing barely matters; whether *anything* moves does.

### Rules

1. **No endless animations.** No `repeatCount = .infinity`, no `CAEmitterLayer`, no `CADisplayLink`, no video loop.
2. **Every motion carries its own end.** Set the model value to the final state, add a finite, slowing-down animation, let it be removed on completion.
3. **Move for a reason only:** screen on, unlock, lock, return from an app, tap, scheduled time.
4. **Trigger on edges.** `didUpdateEnvironment` arrives per frame during a transition; do not rebuild animations each time.
5. **Freeze at once** when `isLowLuminance`, `isWallpaperObscured` or the app-in-front hint shows up. Compute the current position, set it, remove the animation.
6. **Cap the frame rate** (`preferredFrameRateRange`, 30 fps is plenty for slow motion).
7. **Snapshots are still images.** With `isSnapshot`, never start a motion.
8. **Respect the user:** no motion with Reduce Motion or Low Power Mode.
9. **Never poll.** Look at the clock whenever iOS calls anyway, put the next change on the screen in advance, or ask for `nextWakeDate` (section 7, but mind “Locked iPhone” in §8).

iDynPaper has a single motion, the cross-fade in `WallpaperView.swift`, which may be put there before its time (see above).

---

## 6. Letting the app configure the wallpaper

Tested end to end in the simulator: the app writes presets, the gallery offers them, the user swipes between them in the editor, the choice is saved and rendered. 🖥

**Share data.** App and extension use the same App Group and a JSON file in its container.

**The poster can also write** to the App Group, e.g. a log. Give every process its own file. 🖥 Reading and writing work on a locked phone. 📱 And files written with `.noFileProtection` should be readable even before the first unlock ❓.

**Is the phone locked?** The app writes a small file with `.completeFileProtection`; if the poster cannot read it although it exists, the phone is locked. That works on the phone; the simulator never locks files. 📱

**Way A: one gallery entry per preset.** Set `PRHasDynamicDescriptors` to `true` and build the entries in code:

```swift
let d = PRMutablePosterDescriptor.mutableDescriptor(withIdentifier: preset.id)
d.setDisplayNameLocalizationKey(preset.name)
try d.storeUserInfo(["hue": preset.hue])     // comes back in the renderer
```

Catch: iOS asks for the list on installation or update, **not** when the app changes the file. `PRSService` has a refresh call, but whether an ordinary app may use it is untested. ❓

**Way B: presets as looks inside the editor.** `looksForEditor:` returns one `PREditingLook` per preset. The user swipes sideways and sees the name. It is read fresh each time the editor opens, so changes made in the app show up immediately. **This is the more reliable way.**

The chosen look is *not* saved automatically. Without the following, the first preset was stored although another was on screen:

```swift
func editor(_ e: PREditor, finalizeWithCompletion done: @escaping () -> Void) {
    // editor.currentLook.identifier          → what the user chose
    // editor.environment.targetConfiguration → PRMutablePosterConfiguration
    //     .setObject(_, forUserInfoKey:)     → store it
    done()
}
```

The renderer reads it back with `environment.contents.loadUserInfoWithError:` (a `PRPosterDescriptor` in the gallery, a `PRPosterConfiguration` once added).

More about looks, from iDynPaper (`iOS/Poster/Choice.swift`): 🖥

- **A running wallpaper is not restarted when the user edits it.** Only new instances (snapshots) saw the new choice; the one on screen went on with the old one. It gets a normal `didUpdateEnvironment` whose `contents` is a *new object*. Otherwise the object stays the same, so `contents !== lastContents` is a free check for every frame, and `loadUserInfo` is only needed when it is true.
- `initialLookIdentifierForEditor:` is honoured. To open the editor with the saved choice, read it from the environment in `editor:didInitializeWithEnvironment:`.
- `populateViews…forLook:` is called for **all** looks at once when the editor opens, not when the user swipes. Four full-screen images took the editor from 23 to 78 MB, so with many looks load smaller images.
- A stored choice can point to something the app has deleted since. Fall back to a default in the renderer.

### Preparing images in the app 🖥

Decoding many HEIC files at once with Swift concurrency can hang forever: each decode blocks its thread until VideoToolbox answers, and a list of thumbnails took every thread of the cooperative pool (visible with `sample`: all threads in `VTTileDecompressionSessionDecodeTile`). A serial `DispatchQueue` for decoding fixes it. The poster itself decodes one image at a time and is not affected.

`BGTaskScheduler` is not available in the simulator (`BGTaskSchedulerErrorDomain` 1), so background refresh of the app's data can only be tested on a phone. ❓

### Is our wallpaper set? 🖥

There is no public query, but the poster itself knows. When the user switches to another wallpaper, the live instance gets `rendererDidInvalidate:` within a second and then nothing more: no `nextWakeDate` wake-up, the process stays suspended. Turning the screen off does not end it. Gallery, editor and switcher only create instances with `isSnapshot` or `isPreview` set. So a small file in the App Group (“instance X is on screen” / “instance X ended”) tells the app. Compare the instance, in case the new one starts before the old one ends, and add a time limit for an end that goes unnoticed. ❓ on the phone.

### Background time for the app, requested by the poster

The header of `BGTaskScheduler` says that some extensions may submit requests and that iOS then launches the *app*. 🔎 Whether a poster may is open. ❓

- **`submitTaskRequest:completionHandler:` (iOS 27) throws an Objective-C exception if this process has not registered a handler** for the identifier (`No launch handler registered for task with identifier …`). Swift cannot catch that. The poster crashed once per second, 23 times in a row. 🖥
- Registering a handler in the `init` of the `@main` type avoids it. In the simulator the answer is then an ordinary error (code 1, not available). 🖥
- Wrap such calls in a small Objective-C `@try`/`@catch` anyway, and save “refused” *before* trying, so that a crash can never repeat. The wrapper was tested with the exception above. 🖥

## 7. Asking iOS for events

`renderer.updatePreferences:` takes a block and passes in a mutable preferences object. Two wishes tested: 🖥

| Preference | Result |
|---|---|
| `nextWakeDate` | The **suspended** process was woken on time (asked for 13:02:03, called at 13:02:03.86). `significantEventsCounter` goes up, and iOS takes fresh snapshots afterwards |
| `userTapEventsRequested` | `renderer:didReceiveTapAtPoint:` with coordinates in points; `userTapEventsCounter` goes up |

More about `nextWakeDate`, from iDynPaper: 🖥

- Four wake-ups in a row came 0.1 to 0.2 s after the requested time: twice on the home screen, once with the **screen off**, once **behind an open app**. All with the process suspended before.
- Ask for the next date in the same callback; the wish is not repeated by itself.
- When the screen went on afterwards, the new image was already in place.
- In `didUpdateEnvironment`, a changed `significantEventsCounter` is the sign that it was a wake-up.
- The object the block gets answers `setNextWakeDate:` (class `PRPosterPreferencesImpl` in the runtime). 🔎

Seen in the runtime, not tested 🔎: `deviceMotionEventsRequested`, `preferredDeviceMotionUpdateInterval`, `motionEffectsEnabled`, `significantEventTime`, `significantEventOptions`, `handlesWakeAnimation`, `hideDimmingLayer`, `unlockSpringConfiguration`, `depthEffectEnabled`, `preferredSalientContentRectangle`, `adaptiveTimeMode`, `timeColor`, `timeFont`, `preferredProminentColor`, `hingeStateEventsRequested`.

**`nextWakeDate` harms the lock screen of a locked phone**, see “Locked iPhone” in §8. iDynPaper no longer uses it. It is fine if only the unlocked phone matters.

A wrong selector on this object crashes the extension, and the editor then stays stuck. Check `responds(to:)` every time.

## 8. API reference (runtime dump, iOS 27.3) 🔎

**`PRRenderer`**: `backgroundView`, `foregroundView` (in front of the clock area), `floatingView`, `environment`, `preferences`, `updatePreferences:`, `noteContentSignificantlyChanged`, `extendRenderingSessionForReason:(timeout:)`.

Also present: `attachments`, `posterRole`, `extendRenderSessionForReason:` and `_childViewControllersForAlwaysOnTimelines`, which suggests that the Always-On display works with timelines as in WidgetKit. ❓

**`PRRenderingDelegate`, optional**: `renderer:didReceiveTapAtPoint:`, `renderer:didReceiveEvent:`, `renderer:didReceiveTransitionState:`, `renderer:completedSnapshotForHandle:`, `renderer:failedToSnapshotWithError:handle:`, `renderer:shouldAttemptSnapshotForHandle:`, `renderer:shouldDropExcessResourcesWithCompletionHandler:`, `rendererDidInvalidate:completion:`.

**Environment**: `unlockProgress`, `backlightProgress`, `linearBacklightProgress`, `isWallpaperObscured`, `isIdle`, `isLowLuminance`, `luminance`, `isPreview`, `isEditorPreview`, `isSnapshot`, `isParallaxEnabled`, `deviceRoll/Pitch/Yaw`, `deviceMotionRotation`, `userInterfaceStyle`, `significantEventsCounter`, `userTapEventsCounter`, `userTapLocation`, `hingeState/Status/Progress`, `caseColor`, `salientContentRectangle`, `contentCutoutBounds`, `canvasSize`, `contents`, `targetConfiguration`, `role`.

**`PREditingDelegate`, optional**: `additionalControlsForEditor:`, `leading/trailingMenuElementsForEditor:`, `initialLookIdentifierForEditor:`, `editor:didTransitionToLook:progress:`, `editor:didUpdateColors:`, `timeColorPickerConfigurationForEditor:`, home screen colour pickers, title style and font configuration.

**Snapshots fail on the phone:** in iDynPaper's first log from a phone, all 43 attempts ended in `failedToSnapshotWithError`: `NSCocoaErrorDomain 3851, Property list invalid for format: 100 (property list strings cannot contain embedded null characters …)`. 📱 In the simulator they all succeed. 🖥

- iOS saves an `Info.plist` with each snapshot (`PUIPosterSnapshotBundleBuilder`, in our process). One entry is the boot session, from `+[NSString pf_bootInstanceIdentifier]`, which reads `kern.bootsessionuuid`. If that fails, the code logs it but still makes a string of 36 null characters. For `nil` it would leave the entry out. 🔎
- Forcing that string in the simulator gives exactly the same error, and iOS starts a new process for another try again and again. Returning `nil` instead makes every snapshot succeed. 🖥
- The phone does deny the extension this value: `kern.bootsessionuuid unreadable, errno 1 (Operation not permitted)`, and the method returns 36 null characters. `iOS/Poster/BootIdentifier.swift` replaces it in its own process, and **that fixes it**: 134 snapshots saved and none failed since. 📱

**Always-On display:** the poster is shown dimmed, but sometimes disappears suddenly. 📱 Cause unknown; maybe the failed snapshots. ❓

**Without an Always-On display** (simulator: iPhone 17e 🖥; phone: switched off in Settings 📱):
- `isLowLuminance` stays 0. Screen off shows up as `luminance` 2 → 0, so check that as well. 🖥 The phone log has no screen on/off events from then on either, as the poster only checked `isLowLuminance`. 📱
- `nextWakeDate` still works with the screen dark, but the snapshot iOS then takes fails with `PosterUIFoundation 11, unexpected black snapshot was encountered`, and the still image for the lock screen is gone. 🖥📱
- On the phone, a log without any screen on/off events also shows two or more new processes each time the screen goes on. The earlier ones say nothing more and leave no crash report. 📱 iOS kills them, see “Locked iPhone” below.

**Two kinds of stored still images**, in PosterBoard's `PRBPosterExtensionDataStore/…/configurations/<id>/versions/0/`: 🖥
- `RuntimeSnapshot-…-lock.atx` and `…-home.atx` come from the live instance after each change. If the wake-up comes while the *home screen* is visible, only `home` is renewed, and the `lock` file **disappears**.
- `scratch/SnapshotCache.cachedb` is what the switcher shows. It dates from when the wallpaper was set up, and stays that old over any number of changes. Opening the switcher on the running wallpaper renews it.
- **`-[PRRenderer noteContentSignificantlyChanged]` renews them, and keeps the old file until the new one is there.** An earlier note here said it does nothing; that check probably looked too soon, see the waiting times below. Changing `preferredProminentColor`, `averageColor`, `timeColor`, `statusBarTintColor` or adding a window does not have this effect. 🖥
- With the poster kept from running, the simulator's lock screen shows a plain colour or black, not one of these images.
- Without `nextWakeDate` or that call, neither file is ever renewed: not by drawing another image, turning the screen off and on, going to the home screen, or a new process. Only choosing the wallpaper again in the switcher did it. 🖥

**When iOS takes them.** SpringBoard logs its reasons (subsystem `com.apple.PaperBoardUI`, messages with `[lock]` or `[home]`): 🖥
- `Variant home is not the active variant (lock)`: only the visible screen gets a new image. The request for the other one is dropped, so ask again when it is visible.
- `Lock variant needs screen to be on`: never in the dark. `hideDimmingLayer` does not change that.
- `is in extended render session`: PosterKit holds such a session itself after the screen goes on (`ScreenWake`) and after unlocking (`FinishUnlock`). A poster that starts with the screen already on is through after 0.9 s, and the image is there 1.3 to 1.4 s after the start. If the process survived the dark, it takes about 4 s.
- Most of that 0.9 s is a pause: after its last session, PosterKit holds on to it for another 0.75 s (`PRRenderingSessionLingerInterval`), in case the next one follows. 🔎 It does so **in our process**, with a block in `PRPosterRuntimeCoordinator._sessionExtensionsLingerBlock`. Running that block early and asking for the image 0.25 s after the start brings it after 0.56 to 0.62 s instead of 1.19 to 1.26 s (12 starts each). 🖥 `iOS/Poster/RenderPause.m` does this. The old file stays until the new one is there, also if the process is killed in between. 🖥 Not before 0.25 s, because iOS has ended the poster of a locked phone by then: the next process follows 0.16 s after the start in the median, 0.2 s at the 95th percentile. 📱
- With `nextWakeDate` (`significant event`) it deletes the old files at once, before any of these checks. That is the whole harm.
- If the user swipes to the home screen too soon, the old `lock` image stays, and the next request gets it. This is common: in three days on a phone, before the pause was cut short, the image was old at 90 unlocks and only 36 of them renewed it. 38 times the user was gone within 0.5 s, 16 times before the image was taken. 📱

**Locked iPhone: a third-party poster is not allowed to draw there.**
- While the phone is locked and the screen is on, iOS kills the live process (SIGKILL, no crash report) about 0.1 s after it started and starts the next one, about every 0.2 s until the phone is unlocked. 138 times within five minutes of testing. With the screen dark it stays alive. 📱
- Likely reason: every poster of Apple's has the private entitlement `com.apple.QuartzCore.secure-mode`, and ours cannot have it. SpringBoard and backboardd contain `Process detected doing insecure drawing while in secure mode` and `reportAndKillInsecureProcesses`. `UIApplicationShowsViewsWhileLocked` and `UIApplicationSystemWindowsSecureKey` in the Info.plist are not enough. 🔎 The connection itself is not proven. ❓
- So the locked phone only ever shows the stored `lock` still image. If it is missing, there is a **plain colour**. 📱
- `nextWakeDate` makes iOS drop the stored images first and then take a new one of what is visible. In the dark that fails, on the home screen only `home` comes back. Either way, the locked phone then shows the plain colour. 🖥📱
- iDynPaper therefore never asks to be woken. It changes the image when the screen goes on, an app closes or the poster starts, and then asks for a new still image. With the poster kept from running, the simulator shows the last still image instead of the plain colour, and 1.4 s after it may run again, that image is up to date. 🖥
- The simulator is never really locked. To imitate it, kill the poster process in a loop while turning the screen on.
- **Confirmed on the phone:** without `nextWakeDate`, the locked phone shows the last `lock` image instead of a plain colour, even after dark image changes. No snapshot failed. 📱
- **But that image does not renew itself**, without `noteContentSignificantlyChanged`. At 16:54 the locked phone still showed image 11, drawn at 16:49:38, although image 12 had been live and unlocked for 13 s from 16:50:05 on. No live instance took a still image in those five minutes. 📱
- While dark and locked, iOS refreshed the images from separate `isSnapshot` instances (24 of them, images 12 and 13). The lock screen did not use those. 📱
- Once, with `nextWakeDate` still in use, the phone took a still image 1.3 s after unlocking. 📱 Unknown for which screen. ❓

**Simulator trouble:** `simctl install` over an installed poster switches back to Apple's wallpaper; pick yours again in the switcher. Opening the wallpaper gallery can freeze the simulator's picture (screenshots too) while taps and the accessibility tree still work. It happens without any third-party poster as well. Opening an app or restarting the simulator helps. 🖥

---

## 9. Prior art

We found **no public project that ships a working third-party poster extension**, and no public repository mentioning `PRRenderer` or `PRRenderingDelegate`. That means "not found", not "does not exist".

| Project | What it is | Relation to this project |
|---|---|---|
| [pookjw/MyPoster][myposter] and [article][myposter-article] | 2023, iOS 17, jailbreak package | Same idea. The extension registered but never appeared in the gallery, and the author suspected private entitlements were needed. On iOS 27.3 they are not |
| [tendies-wallpaper-skill][iceorange] | Guide with CPU measurements on a real device | Source of the comparison figures in section 5 |

## 10. Open questions

- [ ] With an endless animation, the "Set as wallpaper pair" preview on the phone showed an endless spinner. 📱 In the simulator it always resolves in 1 to 2 s. 🖥 Either the animation kept the snapshot from settling, or it was the failing snapshots (“Snapshots fail on the phone” in §8), which had not been worked around at the time. ❓
- [ ] Round gallery button with its picture on the phone (§3). ❓
- [ ] App Group before the first unlock after a restart. On a locked phone, reading and writing work (one event so far). 📱
- [x] Memory limit of the poster process on the phone: use plus rest is about 149 MB in most events and about 229 MB in some, and over 3 GB for the editor. 📱
- [ ] App-in-front hint and suspension timing on the phone. ❓ `nextWakeDate` works there, locked and with the Always-On display dimmed: four wake-ups within 0.1 s, two later ones about 90 s late. 📱
- [x] Which image does the phone show before unlocking, and how do the poster's processes end there? See “Locked iPhone” in §8. 📱
- [x] Does `noteContentSignificantlyChanged` renew the still image for the lock screen on the phone as well, and how long must the unlocked lock screen be visible? Yes, 1.2 to 1.4 s after the start in nearly all cases. 📱
- [ ] Does ending PosterKit's pause early (“When iOS takes them” in §8) halve that on the phone as well? The log then says `pause ended after … ms`. ❓
- [ ] Always-On display: what exactly may be drawn while `isLowLuminance` is set? ❓
- [ ] Battery use on the phone, ideally with Instruments. ❓
- [ ] Can the app trigger a refresh of dynamic descriptors? ❓

[myposter]: https://github.com/pookjw/MyPoster
[myposter-article]: https://pookjw.github.io/Develop/iOS_16_PosterBoard/article.html
[iceorange]: https://github.com/iceorange-dev/tendies-wallpaper-skill
