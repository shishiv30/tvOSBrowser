# tvOS Browser Feature Implementation Notes

Describes the behavior in the current code, where the core changes live, and which parts have not yet been confirmed on a real device.

Installation: in Xcode, press Run with **Living Room** (the Apple TV) selected. `xcodebuild` only compiles; it does not install onto the TV.

## Key Mapping

The remote and gamepads share the same logical keys. The gamepad D-pad, A, B and X are converted by tvOS into direction, Select, Menu and Play/Pause, so they enter through the same entry point as the remote. The code no longer attaches separate A / B callbacks (previously both A and B were bound to Confirm, so B triggered Cancel and Confirm at the same time).

| Logical key | Remote | Gamepad |
| --- | --- | --- |
| Direction (move pointer) | Arrow keys / touch surface | D-pad, left stick; hold a trigger (LT / RT) to speed up |
| History back / forward | Quick Menu | L1 / L / LB goes back, R1 / R / RB goes forward |
| Scroll page | Quickly press Up / Down twice | Right stick, or quickly press D-pad Up / Down twice |
| Confirm | Select | A |
| Cancel | Menu | B (**+** is also the system Menu) |
| Menu | Play/Pause | X, Y, **−** (short press) |
| Game Mode toggle | — | Hold **−** for 0.7 seconds |

- Entry points: `handlePressesBegan` / `handlePressesEnded` in `BrowserRemoteInputController.m`
- Y and **−** are not converted into key presses by the system; they are routed to `handleFunctionKey` in `attachGamepadHandlers`
- **The gamepad D-pad, left stick and triggers read the controller state directly (GameController) instead of the arrow-key events that tvOS synthesizes.** Reason: tvOS converts the left stick into arrow-key presses, and if the stick does not return to center (drift) that press never ends, so the pointer keeps running in one direction. Now, when an arrow press arrives while the gamepad D-pad is held or the left stick is off-center, the press is treated as coming from the gamepad and discarded (`arrowPressIsFromGamepad`). Remote arrow keys are unaffected.
  - D-pad: `dpad.valueChangedHandler` → `beginDirection:` / `endDirection:`, using the same logic as the remote arrow keys (double-press scroll, fullscreen seek and entering the top bar all work).
  - Left stick: dead zone 0.25, with no movement at all inside the dead zone to absorb drift; outside the dead zone speed scales linearly with deflection (`handleScrollStickDisplayLink`). Pushing past 0.7 also counts as one "press": in fullscreen it seeks forward / backward, and with the pointer at the top edge, pushing up enters the top bar.
  - Speed: the D-pad and left stick default to about 320 pt/s (slow). Holding LT or RT multiplies this up to 4.5x (about 1440 pt/s), proportional to how far the trigger is pressed. The remote arrow keys still accelerate automatically while held.

| State | Direction | Confirm | Cancel | Menu |
| --- | --- | --- | --- | --- |
| Browsing a page | Move pointer; pushing into a screen edge scrolls the page | Click; hold to play the video under the pointer fullscreen | Open search (voice search of the default site, or the URL / search box) | Open Quick Menu |
| Video fullscreen | Left / right seeks back / forward 10 seconds; hold to keep seeking | Pause / play; hold to exit fullscreen | Exit fullscreen; the video keeps playing in the page | Open Quick Menu |
| Quick Menu | Select | Run | Close menu | Close menu |

On a gamepad the left face button (Switch Y, PS5 square, Xbox X) plays the video under the pointer full screen (`gamepadFullscreenButtonDidChange:`); the Play/Pause press tvOS derives from it is ignored for 0.4 seconds.

Play/Pause opens the Quick Menu on release and has no hold action (`handleInterceptedPlayPausePhase:` in `BrowserRemoteInputController.m`). A cancelled press also opens it, so a press whose release never arrives is not lost. Going back in history is Quick Menu > Go Back (or gamepad L1); leaving the app is the TV button.

Confirm now takes effect on press. It used to wait 0.3 seconds to detect a double click; that wait has been removed, and the Play/Pause double-press gesture has been removed too. The Advanced Menu is now reached from **More Options** in the Quick Menu.

## Game Mode (gamepad input handed to the web page)

Hold the gamepad's "select" button for 0.7 seconds to toggle; hold again to switch back. A hint at the bottom of the screen shows the current state. It can also be entered from **Game Mode** in the Quick Menu (only shown when a gamepad is connected, because only a gamepad can exit it).

| | Switch Pro | PS5 DualSense | Xbox |
| --- | --- | --- | --- |
| Toggle button (hold) | **−** | **Create** (left of the touchpad) | **View** (⧉) |
| Same button, short press | Menu while browsing; passed to the page as Select in Game Mode | Same | Same |

While Game Mode is on:

- The gamepad no longer controls the browser: no pointer movement, no clicks, no back, no menu, no scrolling. The pointer and top bar are hidden.
- tvOS still converts A / B / X / D-pad into remote key events; these events are dropped entirely at the entry of `UIApplication+BrowserSelectPressForwarding.m` (otherwise pressing B would quit the app). A side effect is that **the remote does not work in Game Mode either**; the only way out is to hold the toggle button on the gamepad. Game Mode exits automatically when the gamepad disconnects.
- Any button change (GameController `valueChangedHandler`) is pushed to the page script immediately, and analog stick and trigger values are pushed once per frame (`gamepadScriptForController:` → `__tvb.pad`). The page reads them through the standard Gamepad API: `navigator.getGamepads()` and the `gamepadconnected` / `gamepaddisconnected` events. Pages inside cross-origin iframes receive them too.
- While Game Mode is off the page sees no gamepad at all, so using a gamepad to browse never triggers actions in the page by accident.

**Preventing dropped presses.** Two things in the browser can swallow a very short press, and both are handled:

1. If native code only polled the gamepad once per frame, a tap pressed and released between two frames would be invisible. Button changes are now sent straight from the GameController callback instead of relying on polling.
2. The "pressed" and "released" messages can arrive in the same frame of the page, and the page reads only once per frame, so it would see "not pressed". The page script has a latch (`padHeld`): if a press is released before the page has read it, it stays pressed until the page has read it once.

**Gamepad test page.** **Gamepad Test** in the bookmarks (address `tvbrowser://gamepad-test`, backed by the bundled `GamepadTest.html`). It shows the live state of every button, trigger and stick, plus three D-pad counters: ① presses reported by GameController, ② presses delivered to the page, ③ presses the page read when polling each frame. Press each direction a fixed number of times and compare: if ① is already lower than the number of presses, the signal was lost in the controller / Bluetooth / system stage and the browser can do nothing about it; only ② lower than ①, or ③ lower than ②, is a browser problem. Press L3 + R3 together to reset.

Why WebKit's built-in Gamepad support is not used: we do not control it (it cannot be switched on and off, and there is no guarantee that the WebKit on tvOS has the feature enabled), so the page script takes over `navigator.getGamepads` and native code feeds it the data.

Button indices follow the W3C "standard" layout and are by **position**, not by letter:

| Index | Position | Switch Pro | PS5 | Xbox |
| --- | --- | --- | --- | --- |
| 0 | Bottom | B | ✕ | A |
| 1 | Right | A | ○ | B |
| 2 | Left | Y | □ | X |
| 3 | Top | X | △ | Y |
| 4 / 5 | Shoulder | L / R | L1 / R1 | LB / RB |
| 6 / 7 | Trigger (analog) | ZL / ZR | L2 / R2 | LT / RT |
| 8 | Select | − | Create | View |
| 9 | Start | + | Options | Menu |
| 10 / 11 | Stick press | L3 / R3 | L3 / R3 | L3 / R3 |
| 12–15 | D-pad up / down / left / right | | | |
| 16 | Home | Home | PS | Xbox |
| 17 | Touchpad press | — | Yes | — |

Axes: 0 / 1 are the left stick X / Y, 2 / 3 are the right stick X / Y; right and down are positive.

On Switch controllers the A/B and X/Y letter positions are the opposite of Xbox. GameController reports buttons by letter, so when a Nintendo controller is detected the code swaps them (`nintendoLayout`), which guarantees that the bottom button is always index 0. The controller type is determined from keywords in `productCategory` / `vendorName` and the controller class name (`kindOfController:`).

## Page Scrolling

Three ways, all in `BrowserRemoteInputController.m`:

- **Double-press Up / Down scrolling was removed** (see "Touch scrolls, arrow keys move the pointer" below): the page now scrolls by swiping on the touch surface.
- **Gamepad right stick**: scrolls the page in all four directions, dead zone 0.3 (deliberately large to prevent drift), about 2600 pt/s at full deflection (`handleScrollStickDisplayLink`).
- **Pointer pushed against a screen edge**: see the "Pointer" section below.

The scrollable area under the pointer is scrolled first; if it cannot scroll, the whole page scrolls (`scrollBy` / `page` in the page script). No scrolling happens while a video is fullscreen.

## New Tabs

No new tab is opened. Links with `target="_blank"` and `window.open` navigate directly in the current tab (`createNewTabWithRequest:` in `BrowserTabCoordinator` actually loads in the current web view).

## Video Fullscreen (in-page fullscreen)

Video URLs are no longer handed to AVPlayer. On sites such as Bilibili, YouTube and Douyin the URL is a `blob:`, which AVPlayer cannot open; this was the cause of the earlier "empty player". Now the injected page script stretches the `<video>` to fill the whole web view, and the native side only hides the top bar and pointer and takes over the keys.

- Page script: `_Project/Browser/BrowserPageAgent.js`, injected at document start into every frame (including iframes)
- Injection and message bridge: the "Page agent, script bridge and ad blocking" section of `BrowserWebView.m`
- Native state: the "Page video full screen" section of `ViewController.m`; the top bar and pointer are hidden while `pageVideoActive` is true

A short click (`activate`) only clicks; it never starts fullscreen, and nothing goes fullscreen on its own. Guessing from a click whether the user meant "play this fullscreen" misfired on inputs and links, differently on every site.

Fullscreen is an explicit command: hold Select (hold it again to leave), or the first Quick Menu item, **Full Screen Video** (`fullscreenAt`). Target order:

1. An iframe is under the pointer: only that frame is asked.
2. A video whose box contains the pointer (a playing one first, then the largest).
3. The main video of the document (playing, unmuted, largest).
4. No video in the document: every iframe is asked, and the first one that has a video wins.

If nothing is found a toast says so.

While fullscreen, a time progress hint is shown at the bottom for 3 seconds after any action, and stays visible while paused.

When the video is inside an iframe, the iframe itself is stretched to fill the view, the video inside fills the iframe, and notification propagates up level by level.

Besides setting the video to `position: fixed`, the stretch also sets `overflow` to `visible` on all of its ancestors (except `<html>` / `<body>`). WebKit clips a fixed video using a positioned ancestor that has `overflow: hidden`; Bilibili's `.bpx-player-video-area` is exactly that case. Previously the video was already full-screen size but got clipped back into the original player box, which looked like "fullscreen not working". These styles are restored when exiting fullscreen.

## Quick Menu

Opened with the Menu key; closed with Cancel or by pressing Menu again. Contents: Full Screen Video (Exit Full Screen Video while one is fullscreen), Back, Forward, Enter Address, Refresh, Hide Top Bar, Ad Block toggle, Game Mode (only when a gamepad is connected), More Options (Advanced Menu), Bookmarks.

The system also sends Play/Pause to the page as a media key, which paused the video when the menu opened. The page script does two things: it replaces the page's `mediaSession` play/pause handlers with no-ops, and it undoes any pause/play that appears within 1 second before or after the Menu press and was not initiated by us (`guard`).

## Ad Blocking

- Network layer: `WKContentRuleList` blocks third-party requests to about 55 common ad domains and hides common ad containers. The rules are `BrowserAdBlockDomains` / `BrowserAdBlockEncodedRules` in `BrowserWebView.m`.
- YouTube: when the page script detects an ad, it mutes the audio, seeks to the end of the ad and clicks "Skip"; the sound is restored after the ad ends.
- **Ad Block: On / Off** in the Quick Menu can turn it off (use it when a site will not load); the page refreshes automatically after toggling.

This is not a complete filter list; pre-roll ads served from a video site's own domain cannot be blocked.

## Pointer

- Speed: a single press moves about 6 pt; when held, it accelerates logarithmically from about 40 pt/s to about 960 pt/s, reaching the top in 1.4 seconds.
- The hotspot is the top-left corner of the cursor image, and it can reach the bottom-right corner of the screen.
- Edge scrolling: the part of the movement blocked by the screen edge becomes page scrolling, for both the arrow keys and the touch surface (`queueEdgeScrollByDelta`). The scrollable area under the pointer is scrolled first; if it cannot scroll, the whole page scrolls.
- Pressing Up with the pointer at the top edge: if the page has been scrolled down, it scrolls up; the pointer only enters the top bar when the page is at the very top.
- Hovering only checks whether the element is clickable; no `mouseover` is injected into the page.

## Other

- tvOS 27 launches via SceneDelegate.
- `WKWebView` is configured to play media without requiring a user gesture, because pointer clicks are synthesized DOM events.
- The old in-house player `BrowserNativeVideoPlayerViewController` is still in the project; only "Play Active Video" in the Advanced Menu still uses it.
- YouTube extraction is disabled: `kBrowserYouTubeNativeExtractionEnabled = NO` in `BrowserVideoPlaybackCoordinator.m`.

## Verification Status

Tested on Bilibili (desktop site) in the tvOS 27.2 simulator (Apple TV 4K, 1080p):

- Click a video card on the home page → the video page opens in the current tab and plays inline; Quick Menu → Full Screen Video fills 1920×1080. (Not re-tested after fullscreen became a menu command.)
- Cancel exits fullscreen, the page layout is restored, and the video keeps playing.
- The page script's `page` / `scrollBy` can scroll the page.

The web-page side of Game Mode was tested with simulated gamepad state (calling `__tvb.pad` directly): hardwaretester.com/gamepad recognizes the Pro Controller and DualSense, and buttons, analog trigger values, stick axes and the touchpad button are all shown correctly; it is recognized the same way inside a cross-origin iframe; after turning Game Mode off the page receives the disconnect event. The built-in test page opens normally; 5 simulated taps where "press and release arrive in the same frame" were all read by the page (all recovered by the latch), and the three counters agree.

The simulator cannot connect a gamepad or remote, so the following were only compiled, never actually pressed:

0. **The native side of Game Mode.** Holding the toggle button, reading each button of a real gamepad, the Nintendo A/B swap, and recognition of the three controller types have not been tried with a real gamepad. The Home button (index 16) will most likely be taken by tvOS itself.

1. **Gamepad D-pad, left stick, trigger acceleration, right-stick scrolling.** The logic is described above but has not been tried on a real device. If the left stick drift exceeds the 0.25 dead zone, the pointer will still creep slowly; raise `kBrowserCursorStickDeadZone`.
2. **Fullscreen on YouTube, Douyin and kubb.** Only Bilibili was regression-tested this time.
3. **Gamepad A / B positions.** This depends on which physical key tvOS reports as A. If Confirm and Cancel turn out to be reversed, another swap needs to be added; none is written yet.
4. **Gamepad +.** The system treats it as Menu, so it is currently Cancel, not Menu.
5. **The video not pausing when the Quick Menu opens.** Both safeguards are written, but it is not yet known which one takes effect.
6. **Whether the ad rules compile successfully.** On failure the log contains `[AdBlock] rule compilation failed`.
7. Free Personal Team signing expires after about 7 days and requires running again.

## Site search (Quick Menu > Search)

- **Learning**: when the user confirms an Input Text prompt (Done or Submit) on a field that looks like a search box, the page script (`describeSearchBox` in `BrowserPageAgent.js`) describes it (id, name, type, placeholder, aria-label, CSS path) and `BrowserPreferencesStore` keeps it per host (`www.` removed). A field counts as a search box when it has `type=search` or `role=searchbox`, a search-like id/name/placeholder/aria-label/class, or sits in a search form. Password, email, number and similar fields never count.
- **Using it**: a site with a remembered box gets `Search <host>` in the Quick Menu, right after Full Screen Video. It opens a focused text field; hold the Siri button on the remote and speak. tvOS has no API to call Siri directly, so this is the keyboard's dictation. When the text jumps by several characters at once and then stays unchanged for 0.8 seconds, the search starts by itself; Return or the Search button starts it too (`presentSiteSearchPrompt` in `ViewController.m`).
- **Searching** (`searchFill`): finds the box (id, then name, then CSS path, then the best visible match), writes the text through the native value setter so frameworks notice it, then submits the form, or presses Enter and clicks a nearby search button.
- If the box can no longer be found, the memory for that site is cleared and a toast asks the user to click the box once. `Forget Search Box` in the prompt clears it by hand.
- Only the top frame is searched; boxes inside iframes are not supported.
- Whether the automatic start after dictation fires on the device depends on tvOS reporting the dictation; the trace log lines `site search text changed ... mode=...` show what it reports.

## Voice search by URL template (Quick Menu > Voice Search <site>)

`BrowserPreferencesStore.searchTemplates` holds sites that can be searched from any page: `name` plus a `template` URL where `{query}` is replaced with the percent-encoded keyword. The default list has `kubb.tv` -> `https://www.kubb.tv/search/{query}`. Each entry adds `Voice Search <name>` to the Quick Menu; it opens the same focused text prompt as the site search (hold the Siri button and speak, it starts when the text settles), then loads the filled-in URL in the current tab (`searchWithTemplate:keyword:` in `ViewController.m`). There is no in-app editor for the list yet.

Starting it by voice from the Apple TV home screen is not supported: the app has no URL scheme or Siri intent, and a Siri Remote is the only input device in use here.

### Siri search experiment (App Intents)

`BrowserSearchIntent.swift` declares an App Shortcut (`SearchSiteIntent`) that Siri can start with "<app name> search" (zh-Hans phrases in `zh-Hans.lproj/AppShortcuts.strings`). Siri then asks for the keyword; the intent stores it in `UserDefaults` (`PendingVoiceSearch`) and brings the app to the foreground, and `openPendingVoiceSearchIfAny` in `ViewController.m` opens the first template of `searchTemplates`. A free-form keyword cannot be part of the phrase itself, so this is two spoken steps. Whether Siri on Apple TV runs third-party App Shortcuts is unverified: check with the Siri phrase on the device, then the trace log line `siri search keyword`.

## Spoken filters for kubb.tv and iyf.tv (`BrowserSiteSearch`)

Voice Search on these two sites understands a sentence, not only a title. `BrowserSiteSearch.m` turns it into the site's own filters: category (movie, TV series, variety, anime, short drama, sports), region, year bucket (this year, last year, earlier, the 90s, the 80s, nostalgic) and sorting (1 newest update, 2 popularity, 3 rating). Dictation in Traditional characters is converted to Simplified first. Examples (as URLs):

- "this year's most popular domestic movie" -> `/list/movie?region=<mainland>&year=<this year>&orderBy=2`
- a title only -> `/search/<title>`
- a title plus a category -> `/search/<title>?cid=<category id>&tag=&label=<category>`

Facts checked against the live sites: the search page ignores `label` alone and selects the category through `cid` (movie 0,1,3, TV 0,1,4, variety 0,1,5, anime 0,1,6, short 0,1,8, sports 0,1,95), and a search page with no title returns nothing. When no title was spoken the browse page `/list/<slug>` is used instead; it takes `region`, `year` and `orderBy` the same way. A sentence without a category defaults to movies. Region words (for example a country name) only count as a filter when the sentence also names a category, a year or a sorting, so that a title that starts with a country name stays a title.

Leading command words ("open", "search", "I want to watch") are dropped. Dictation sometimes repeats itself (the whole sentence twice, or a phrase twice). Before anything is extracted, a stretch of 3 or more characters that is immediately repeated is reduced to one copy (`BrowserSiteSearchCollapseRepeats`, a regular expression with a back-reference, applied up to 4 times for triple repeats). Shorter repeats stay, since they can be a real title. After that every occurrence of a recognised filter word is removed, so a half-repeated tail such as a second "this year" cannot become the keyword. The rules are word lists at the top of the file, not per-site code.

## Viewing record and continue watching (`BrowserWatchHistoryStore`)

On kubb.tv and iyf.tv play pages (`/play/<title id>`, episode in `?id=`), the page script reports every 5 seconds while a video plays, and on pause, end and when the page is hidden: URL, title (from the page title), episode (the active `a.media-button`), poster (`og:image`), next episode link, position and duration. The native side keeps one entry per title, newest first, at most 200, in UserDefaults (`WatchHistory`). Titles are recorded only once the position passes 1 minute (`kWatchMinimumSeconds`); past 95% of the duration an episode counts as watched.

The Quick Menu shows the 4 most recent entries as `Continue: <title> <episode> <m:ss>`. Choosing one opens that episode and `resumeAt` in the page script seeks to the saved position as soon as the player reports a duration (it gives up after 40 seconds). A watched episode shows `-> next` and opens the next episode from the start.

## Fix: search prompt left on screen

The keyboard can be a presented screen on top of the search prompt, and dismissing the prompt itself then removed only the keyboard. The prompt is now dismissed from the presenting controller, with a second dismissal and a trace line if something is still presented afterwards.

## Direct entry to voice search

The Siri button is not delivered to apps (UIKit has no press type for it), so holding the microphone can only dictate into a text field that is already on screen. The shortest path is therefore to put that field on screen with one input the app does receive:

- **Hold Play/Pause for 0.6 seconds** (remote, or X on a gamepad): opens the voice prompt of the first entry in `searchTemplates`. A short press opens the Quick Menu. The decision is made when the button is released or the hold time is up: opening the menu on the way down makes the system cancel the press, so a hold could never be seen (`handleInterceptedPlayPausePhase:` in `BrowserRemoteInputController.m`). If a menu is already showing, the press closes it as before.
- **Hold B / circle for 0.6 seconds** on a gamepad: the same voice prompt (`noteCancelPressBegan`), only on a plain page; with a menu, the tab overview, the top bar or a full screen video open, Back keeps its job and acts on release, and a short press goes back. This replaced the old hold that quit the app to the Home screen. **The Siri Remote's Menu button cannot be used for this**: holding it is a system gesture that sends the Apple TV to the Home screen. The app only receives a Began and an Ended press in the same millisecond, the button does not show up as a game controller input, and `preferredSystemGestureState = Disabled` on it changed nothing (checked in the trace log).
- **R3 (press the right stick)** on a gamepad: the same voice prompt.
- **Quick Menu**: `Voice Search <site>` is now the first item, so Play/Pause then Select also works.

Then hold the microphone and speak; the search starts when the dictated text settles.

## Top Shelf: recent titles above the app icon

When the app is focused on the Apple TV home screen, the Top Shelf shows a `Continue Watching` row with up to 8 recorded titles (poster, title and episode, a progress bar). It is a second target, `TopShelf` (`_Project/TopShelf/`), embedded in the app as an app extension (`com.conjeezou.tvbrowser.topshelf`, `com.apple.tv-top-shelf`).

- **Data**: the app and the extension share the app group `group.com.conjeezou.tvbrowser` (entitlement files `Browser/Browser.entitlements` and `TopShelf/TopShelf.entitlements`). After every history change `BrowserWatchHistoryStore` writes `TopShelfEntries` into the group defaults and calls `+[TVTopShelfContentProvider topShelfContentDidChange]`. The extension (`ContentProvider.m`) only reads that key; it never touches the network except for the poster images, which the system downloads.
- **Selecting an item** opens `tvbrowser://continue?url=<play page>&position=<seconds>` (URL scheme registered in the app `Info.plist`, handled in `SceneDelegate.m`, stored as `PendingContinueURL`, picked up by `openPendingContinueIfAny` in `ViewController.m`). The app then loads that episode and seeks to the position. A watched episode points at the next one, at 0.
- Only titles past 1 minute (or watched to the end) are listed, in the Top Shelf and in the Quick Menu.
- The static Top Shelf image in the asset catalog stays as the fallback when there is nothing to show.
- Signing note: the app group and the extension need their own provisioning profiles; with a free developer team these expire after 7 days like the app does.

## Hold Select for full screen

Holding Select (the remote's click, or A / cross on a gamepad) for 0.6 seconds puts the video under the pointer, or the page's main video, full screen, without opening any menu (`armSelectHold` in `BrowserRemoteInputController.m`, same target as the Quick Menu item and the gamepad square/Y/X button). A normal click still clicks, on release as before. The hold only starts on a plain page: not with a menu, the tab overview or the top bar open, not in game mode, and not while a video is already full screen (there Select still pauses). When the hold fires, the release is swallowed, and the fallback paths (global select, gamepad confirm) are told it was handled so that it does not also click.

## Touch scrolls, arrow keys move the pointer

A vertical swipe on the remote's touch surface scrolls the page and never moves the pointer (`handleTouchesMoved:` in `BrowserRemoteInputController.m`): the content moves the same way as the finger (swipe up scrolls up), `kBrowserTouchScrollMultiplier` (2.6) points of scroll per point of movement, through `queuePageScrollByDelta:` (the scroll container under the pointer, like the gamepad right stick).

- **Dead zone**: nothing happens until the finger has travelled `kBrowserTouchDeadZone` (12 points) from where it came down, so the shake of a resting finger does nothing.
- **45 degree rule**: the direction is decided once, where the finger leaves the dead zone. A swipe whose elevation above the horizontal is not steeper than 45 degrees is an accidental touch: it is ignored for the rest of that touch (logged as `touch ignored`). Only vertical movement is ever used, so there is no sideways scrolling by touch.
- **Smoothing**: movements under `kBrowserTouchNoiseFloor` (1 point) are dropped and the rest is smoothed (`kBrowserTouchSmoothing`). The scroll is not applied when each touch event arrives (they come at uneven times, which made the page shake): `addTouchScroll:` collects it and a display link lets 40% of what is left out on every frame (`kBrowserTouchScrollFrameShare`, `handleTouchScrollDisplayLink:`), so the page also runs out for a moment after the finger stops. The total distance is unchanged.
- **Coordinates**: the finger position is read in the root view. In the page's scroll view it shifts with the scroll offset itself and the page jumped by thousands of points.
- A movement of more than `kBrowserTouchJump` (240 points) in one event is dropped as a jump of the pad coordinate.

The pointer moves only with the arrow keys, and at once: a press moves it a step and holding it keeps moving it, accelerating (there is no activation delay; an earlier 0.2 second delay was removed). Touch and arrow keys cannot clash: a swipe is a touch event, an arrow is a click of the pad edge, and they are handled by separate code paths.

The double press on up/down (a second quick press scrolled by a screen, holding it kept scrolling) was removed for the remote and the controller D-pad alike.

Two earlier ideas were dropped. Scrolling by rotating around the outer ring cannot be done: UIKit gives no position of the touch on the pad, and the remote as a game controller does not either. Scrolling by circling (summing the turning of the finger's movement) worked in principle, since the traced coordinates of a circling finger form a circle, but it was never steady enough, so only the plain vertical swipe is kept.

Pushing the pointer against a screen edge still scrolls the page, for the remote's arrow keys as well as a controller. Turning it off for the remote was tried and taken back: it made things worse.

While the voice search prompt is on screen, Play/Pause (short or held), R3 and the gamepad B hold are ignored: they neither start another search nor close the prompt (`isSearchPromptShowing` in `ViewController.m`). The prompt is closed by Back (Menu), by choosing Search or Cancel, or by the search itself.

In full screen video, Play/Pause does nothing, short or held: no Quick Menu, no voice search (`handleInterceptedPlayPausePhase:` and `handleFunctionKey` return at once when a page video is full screen; R3 is ignored there too). The page still undoes the media toggle the system sends with the button, so the video is not paused by it either; Select pauses.

### Touch scrolling versus the arrow keys

Clicking an edge of the pad (an arrow key) is done with a finger resting on the touch surface, and that finger drifts. The trace showed touch scroll samples within a few hundred milliseconds of arrow presses, so the page moved while the pointer was being moved. Three rules keep them apart (`handleTouchesMoved:`, `beginDirection:` and `endDirection:` in `BrowserRemoteInputController.m`):

- An arrow key press or release from the remote switches touch scrolling off for the rest of the current touch and drops any scroll still being let out (`touchIgnored`, `touchPendingScroll`).
- A touch that starts while an arrow key is held, or within `kBrowserTouchArrowLockout` (0.45 s) after one, is ignored: it is the same finger settling after the click.
- A swipe must leave the dead zone within `kBrowserTouchSwipeWindow` (0.6 s) of touching down. A finger that creeps out slowly is resting or aiming at the pad edge, not swiping.

A controller D-pad is not affected. The trace lines `touch ignored: ...` show which rule fired.

The recording writes trace lines (`watch recorded`, `watch report ignored`, `top shelf: N entries published`), so the log shows whether a play was kept and what was handed to the Top Shelf.

Where the hand-offs and shared lists live: `BrowserHandoff.h` holds the keys and notification names for the Siri keyword and the Top Shelf link (the Swift intent writes the same voice search strings by hand); `+[BrowserSiteSearch supportsHost:]` is the one native list of sites with filters and a known player page (the page script keeps its own regular expression, marked in a comment); `+[BrowserSiteSearch encodedQueryValue:]` is the one percent-encoder for query values. The Top Shelf payload is only rewritten and the system only asked to reload it when what is shown changes (position rounded to 15 seconds, progress bar to 5 percent).

