# How Barback works

Barback is a fork of [Chest](https://github.com/boringbar/chest) by BORINGBAR. The approach, the measurements and nearly all of what follows are Chest's; Barback adds a choice of icon, a shortcut and closing on its own ([Barback's additions](#barbacks-additions)).

"The dot" below is Barback's menu bar icon, whatever symbol or image it is set to. The code uses the same word.

Notes on the approach, the alternatives that were ruled out, and what was measured, all on macOS 27.0.1. The code: `MenuBarSwitches` (hiding), `MenuBarPositions` (placing), `MenuBarItems` (reading and pressing items), `MenuBarLayoutObserver` (watching the menu bar), `FileAccess` (the protected files), `BarbackController` (the dot, drag and drop, the drawer), `BarbackCore` (pure logic with tests).

## Why the old approach broke

Ice hid items with a divider status item about 10,000 points wide that pushed everything left of it off screen. macOS 27 moved menu bar layout into a system process, `MenuBarAgent`, which draws every item into one window per menu bar. It places a wide item only while it fits, draws items that do not fit on top of it, and never pushes anything off screen.

## Approaches considered

### Assessment-mode restriction (Ellipsis, Thaw, holzBar)

`MenuBarAgent` serves the menu bar half of exam mode over XPC; the private framework `MenuBarClientCore` wraps it as `MBAssessmentModeConfiguration` and `MBAssessmentModeAssertion`. While an assertion is live, only allow-listed apps show items. No permission is needed, but:

- Focus and Control Center's camera, microphone and screen recording indicator disappear while anything is hidden. Only the small dot beside the clock stays.
- Every app that does not run from `/Applications` disappears too, whatever the allow list says (`~/Applications` does not count).
- The clock does not open Notification Center.
- The allow list is a snapshot of running apps, so new apps are hidden until it is renewed.

Ways around the indicator were looked for and not found. The XPC message carries an `origin`; 1 is assessment, 0 is accepted but hides nothing, 2 and up are rejected. System items go by name (`battery`, `bluetooth`, `clock`, `displays`, `keyboard`, `volume`, `wifi`, `screenMirroring`, `primaryBentoBox`) and none names the indicator. The services that deal with it (`HideAttachedAVModule`, `AVModuleProvider`) need Apple-only entitlements.

### A panel over the items

Leaves the system alone, but the items keep their space, the panel has to match a translucent, wallpaper-tinted menu bar, and clicks have to be blocked. Not pursued.

### System Settings' own switches (chosen)

System Settings › Menu Bar › Allow in the Menu Bar has a switch per app. Switching an app off removes its items and nothing else. Measured: with Do Not Disturb on, an app hidden this way left Focus in place (exam mode removed it); apps outside `/Applications` stayed; the clock still opened Notification Center.

## Hiding app items

The list lives in Control Center's group container:

```
~/Library/Group Containers/group.com.apple.controlcenter/Library/Preferences/group.com.apple.controlcenter.plist
key: trackedApplications (data: a binary property list)
```

The data is an array alternating keys and entries:

```
[ {bundle: {_0: "com.example.app"}},
  {isAllowed: true,
   location: {bundle: {_0: "com.example.app"}},
   menuItemLocations: [ {bundle: {_0: "com.example.app"}} ]},
  ... ]
```

An ad-hoc signed app outside `/Applications` has `{adhocBinary: {_0: {relative: "file:///…/MacOS/App"}}}` as its location instead.

- The container is protected. Barback gets at this one file once the user picks it in an Open panel (see [Permissions](#permissions)); Full Disk Access opens it too.
- Writing through CFPreferences with the file's absolute path (what `defaults write <path>` does) goes through cfprefsd, and `MenuBarAgent` applies it within a second. `UserDefaults(suiteName: "group.com.apple.controlcenter")` does not work without Apple's app group entitlement: it reads and writes a different file.
- `MenuBarAgent` creates every entry and matches items by `menuItemLocations`. An entry written from scratch is ignored and replaced, so Barback only flips `isAllowed` on existing entries and writes every other field back untouched (`AllowList`, tested).
- An app has an entry once `MenuBarAgent` lists it, usually as soon as its item appears. An app it has seen before, or one whose entry was removed, is listed again when `MenuBarAgent` starts. So for an unlisted app Barback offers **Refresh Menu Bar**, which terminates `MenuBarAgent`; launchd starts it again at once and the menu bar blinks once.

- CFPreferences keeps what it read, and `MenuBarAgent` adds entries while Barback runs. A list written back from a stale copy drops them, and `MenuBarAgent` takes those apps for new ones. So Barback synchronizes before every read.

Entries also go away behind Barback's back. System Settings' Menu Bar pane removes, as it opens, the entries of apps it can't find in a permanent place (a temporary folder), and `MenuBarAgent` then draws their items. When Barback finds an item it hides drawn with no entry, it restarts `MenuBarAgent` (at most every 30 seconds) to list it again, then switches the new entry off: an entry `MenuBarAgent` makes is allowed by default. An item Barback hides that is drawn with its switch on was switched back on by the user in System Settings, where Barback's hiding shows as the switch being off; Barback lets it go.

Once, with about 70 apps in the list, `MenuBarAgent` stopped applying changes until it was restarted: the file had the new value and every item stayed where it was, for every app. The trigger was not found (a burst of 15 new apps, System Settings' Menu Bar page and repeated switching did not bring it back). So after switching items off, Barback checks a second and a half later that they left the menu bar, and if not restarts `MenuBarAgent` once (at most every 30 seconds), as Refresh Menu Bar does.

## Hiding system items

System items are not in the list. Each checkbox under Menu Bar Controls is backed by its own preference. To find one: toggle the checkbox in System Settings, compare the preferences before and after, then write each changed key alone to see which one takes. These need no file access.

Most are items `MenuBarAgent` draws itself (`SystemItems`, tested). Over Accessibility their slot holds a hosting view instead of an app element, and the menu extra under it carries an identifier, `com.apple.menuextra.<name>`, which Barback uses as their bundle ID. Each checkbox is a key in `com.apple.controlcenter`, current host: 8 hides the item, 2 shows it (or shows it when active, for items with that choice), 18 always shows it, and a missing key is the item's default. `MenuBarAgent` applies a change at once. Hiding keeps the value it replaced, in Barback's own preferences so it outlasts a crash, and showing puts that back rather than a value of Barback's. Their positions are kept as `module:<key>`.

| Item | Identifier | Key |
|---|---|---|
| Wi-Fi | `com.apple.menuextra.wifi` | `WiFi` |
| Bluetooth | `com.apple.menuextra.bluetooth` | `Bluetooth` |
| AirDrop | `com.apple.menuextra.airdrop` | `AirDrop` |
| Focus | `com.apple.menuextra.focusmode` | `FocusModes` |
| Screen Mirroring | `com.apple.menuextra.screen-mirroring` | `ScreenMirroring` |
| Display | `com.apple.menuextra.display` | `Display` |
| Sound | `com.apple.menuextra.sound` | `Sound` |
| Now Playing | `com.apple.menuextra.now-playing` | `NowPlaying` |
| Fast User Switching | `com.apple.menuextra.user` | `UserSwitcher` |
| Timer | `com.apple.menuextra.timer` | `Timer` |

The clock and Control Center have no checkbox and stay. Time Machine and VPN have one but showed no item on the machine this was measured on, so their identifiers are not known; Battery and the others of a portable Mac were not there either. Controls added from the Control Gallery are `MenuBarAgent`'s too (`:com.apple.clock:…:<UUID>`), with no switch: Barback can't take them, but they count when it keeps the dot at the left end.

The rest belong to processes of their own:

| Item | Owner in the menu bar | Switch |
|---|---|---|
| Spotlight | `com.apple.campo` | `MenuItemHidden` (bool, `true` hides) in `com.apple.Spotlight`, current host |
| Text Input | `com.apple.TextInputMenuAgent` | `visible` (bool, `false` hides) in `com.apple.TextInputMenu`, any host |
| Weather | `com.apple.weather.menu` | `Weather` in `com.apple.controlcenter`, plus its login item |

Weather's item belongs to a login item of the Weather app (`WeatherMenu.app`), run by launchd. Its key alone does nothing: System Settings writes it and also unregisters or registers the login item. Barback writes the key, so System Settings shows the choice, then stops the job with `launchctl bootout gui/<uid>/com.apple.weather.menu` (killing the process alone gets it restarted) or launches the app. Login starts the job again, and Barback switches it off again when the item shows up.

## Placing items

`MenuBarAgent` keeps a position for every item in the `com.apple.MenuBar` group container:

```
~/Library/Group Containers/com.apple.MenuBar/Library/Preferences/com.apple.MenuBar.plist
key: TrailingItemPreferredPositions (dictionary)
  "status:<bundle ID>::<autosave name>" => 213     an app's status item
  "module:Clock" => 0                              MenuBarAgent's own items
```

A position is a distance from the right end of the menu bar, so a larger one sits further left. A program run outside a bundle (`swift run`) is named by its process name instead of a bundle ID. The values are only rewritten when an item moves, so they can be stale, but their order matches the menu bar.

An item that is switched back on goes to its position. So Barback places an item dragged out of the drawer by writing a position halfway between its new neighbours' (`PreferredPositions`, tested) while the item is still switched off, then switching it on. Measured: written through CFPreferences with the file's absolute path, as with the allow list, it took effect the next time the item was switched on, between two items or at either end. Nothing is dragged on the user's behalf. CFPreferences caches this file too, and `MenuBarAgent` writes it while Barback runs, so Barback synchronizes before reading it.

An item that comes back from the drawer, or is removed from Barback, gets a position just right of the dot first, so the dot stays the leftmost of what is shown and what the item opens hangs near the drawer.

## Keeping the dot at the left end

A new app's item shows up at the left end of the menu bar, left of the dot, where only hidden items belong. `MenuBarAgent` posts `AXLayoutChanged` on its application element once per menu bar window whenever it lays out the menu bar again (an item appeared, went or changed size); subscribing on the windows delivers nothing, and what happens inside an item (a clock ticking) posts value and title changes instead. Barback waits for a burst to end, reads the menu bar, and if a shown item is left of the dot, moves the dot past it:

- It writes the dot a position one point past every position but the hidden items' (`PreferredPositions.dotPlacement`, tested), moving hidden items further left where the dot would pass them. A new item often has no position saved, even once the dot has gone; `MenuBarAgent` places it as if its position were where it is drawn, which Barback estimates from its frame.
- After 0.5 s (or `MenuBarAgent` writes the old position back as the dot goes), it switches itself off for 1.5 s and on again, so `MenuBarAgent` places the dot at its new position. The dot blinks once. If the dot never went, `MenuBarAgent` had stopped noticing changes (see above) and is restarted.
- Two tries per set of items left of the dot. An app whose item keeps going and coming back gets no position saved, so it comes back at the left end each time; a budget of three moves per app per 10 minutes (`MoveBudget`, tested) stops the dot blinking each time.
- Nothing is done while Barback is open, an item is dragged, settling or opened, or the menu bar can't be read: with the screens asleep or locked nothing is listed (Barback checks again on wake and unlock), and when items don't fit, macOS collapses the leftmost behind `«` and their frames overlap.

`MenuBarAgent` is started again by launchd when it quits, but NSWorkspace posts neither its exit nor its launch, so Barback watches the process with a dispatch source and attaches to the new one.

## Reading and opening items

`MenuBarAgent` exposes its menu bar windows over Accessibility, one per menu bar and Space. Each child of a window is a slot carrying the item's frame. An app item's slot holds an `AXApplication` element owned by the app; under it, the app's extras menu bar holds the item, an `AXMenuBarItem` with subrole `AXMenuExtra`. Neither the slot nor the application element takes `AXPress`; the menu extra does.

The app's own `AXExtrasMenuBar` (asked of the app, not `MenuBarAgent`) still holds the item while it is switched off, with its menu under it. Measured with menu, rebuilt-on-open, submenu and popover fixtures:

- Reading the menu's children makes the app update it, as it would before opening it (`menuNeedsUpdate` runs), so it is current.
- `AXPress` on an entry of the closed menu runs that entry, submenus included.
- `AXPress` on the item opens its real menu or popover where the item was last drawn, without the item coming back. Neither the item nor the opened menu can be moved (their position is not settable), and popovers are not Accessibility windows.

So a drawer item opens without coming back to the menu bar: Barback reads its menu and shows a copy under the drawer icon, and pressing an entry there presses the real one. An item without a menu (a popover) is pressed where it last was; an item dropped on the box was last next to the dot, so that is near the drawer. Spotlight's item belongs to `com.apple.campo` and has no extras menu bar while switched off, so Barback sends Spotlight's keyboard shortcut (`com.apple.symbolichotkeys`, entry 64, ⌘-Space by default). An app that exposes no item while switched off falls back to the old way: switch it back on, `AXPress` it (or click it with a real HID-sourced click if it ignores the press), and switch it off once its menu or window closes. Menus are found in the window list as other apps' pop-up-menu-level windows whose top edge touches a menu bar (no permission needed).

## Drag and drop

A global mouse monitor watches for a ⌘-mouse-down in a menu bar, reads which item is under it, and tracks the drag. The dot cannot be the drop target: `MenuBarAgent` slides items aside to make room for the dragged one, so the dot moves out from under the pointer, and dropping on it or just left of it end the same way. So once the item is known, a drop panel hangs under the dot and the dot turns into a box while the pointer is over it.

- Released on the panel, the item goes into the drawer. Released below the menu bar, `MenuBarAgent` puts the item back in the bar at the pointer's x, and Barback switches it off about 0.05 s later.
- Released anywhere else, Barback reads where the item settled. Left of the dot it is hidden there; a hidden item moved right of the dot stays shown.

Right after an item is switched off, `MenuBarAgent` can still list it where the next item slides in, so a ⌘-drag started within about a second can be read as the item that just went. When the item read is one that should be away, Barback reads the drag's own window instead: while a ⌘-drag lasts, `MenuBarAgent` draws the item in a small window that rises above the top of the screen.

Items are dragged out of the drawer with Barback's own tracking, not a dragging session: a dragging session held over the top of the screen opens Mission Control.

## Permissions

- **Accessibility**: `AXIsProcessTrustedWithOptions` with the prompt adds Barback to the list.
- **The two protected files**: the allow list and `MenuBarAgent`'s positions. A file the user picks in an Open panel is enough: macOS then lets Barback read and write that one file, through CFPreferences as well, and nothing else in its container. Barback opens the panel on the file's folder, with only that file enabled, and it takes effect at once, without the relaunch Full Disk Access needs. The grant outlived a relaunch, but Barback also keeps a security-scoped bookmark of each file and renews access from it at launch in case macOS forgets. Full Disk Access opens both files too, so a Barback it was granted to before keeps working.
- Grants follow the code signature's designated requirement. An ad-hoc signature's requirement is the binary's hash, which every build changes, so `scripts/release.sh --adhoc` gives an ad-hoc build `designated => identifier "com.rhymeswithjazz.barback"`. Measured: grants survived a rebuild with a different hash. A Developer ID signature's default requirement (identifier and team) survives rebuilds as it is.

## Barback's additions

- **The icon** (`IconChoice`, `IconCatalog`, tested; `StatusIcon`). Barback's cocktail shaker (the default: an SVG embedded in `StatusIcon`, drawn 18 points square, dimmed when open), an SF Symbol, or an image the user picks, kept in user defaults as `shaker`, `symbol:<name>` or `image`. Someone who picked the dot keeps it. `MenuBarAgent` ignores the button's highlight, so the open state needs its own image: a symbol's counterpart if it has one (the dot becomes a ring, a left chevron turns right, `eye.slash` loses its slash, a filled symbol loses its fill), otherwise the same image at 45% opacity. An image is copied to `~/Library/Application Support/Barback/icon.<ext>`, drawn 16 points tall (at most 44 wide) into a bitmap three pixels to the point and made a template, so only its shape is drawn. An image with no transparency takes its shape from its brightness against its corners. The status item is square unless the icon is wider than 22 points.
- **The drawer's background** (`DrawerBackground`, tested; `DrawerPanel.setBackground`). The menu material (`NSVisualEffectView`, as before), Liquid Glass in its regular or clear style (`NSGlassEffectView`, which draws its own edge, so no border), or the window background color (an `NSBox`, so it follows light and dark). Switching rebuilds the content view and moves the rows of icons into it, so an open drawer changes at once.
- **Single-color drawer icons** (`DrawerIconStyle` and `GlyphCrop`, tested; `MenuBarGlyphs`). Accessibility gives a menu extra's frame but no image (no `AXImage` or similar attribute on either MenuBarAgent's slot or the app's menu extra), and a switched-off app's `NSStatusItem` is in another process. So the glyph is captured: ScreenCaptureKit (`SCScreenshotManager`, with `SCContentFilter(desktopIndependentWindow:)` on MenuBarAgent’s menu bar window, so the wallpaper is not in it; that window is listed as off screen, since a Window Server window shows it, so `SCShareableContent` must be asked for off-screen windows too) takes the whole window once, each item's slot is cropped from it (slot frames from `MenuBarItems.shownItems()`), made a black template (alpha, or brightness against the corners for an opaque capture, as for a chosen icon image), trimmed and saved as a PNG under Application Support. That takes Screen Recording, so it is opt-in and the app icon stays the fallback. Captures happen only while the style is chosen: at launch, after the menu bar's layout changes (debounced, not during a ⌘-drag), and as Barback opens with hidden items. An item in the drawer is switched off and can't be seen, so it keeps the glyph from before it went in. Items Barback switches off are never captured except hidden ones while Barback is open: while an item is being switched on or off MenuBarAgent can draw a «« placeholder in its slot, which a capture at relaunch (when every item is switched back off) took for the glyph. Items that were already in the drawer when the style was chosen keep their app icon until they are seen again (dragged out to the menu bar and back).
- **The shortcut** (`Hotkey`, tested; `HotkeyCenter`). A Carbon hot key (`RegisterEventHotKey`): it needs no permission, and the key press reaches no other app. It does what a click on the dot does. It is unregistered while Settings records a new one, and Settings says so when macOS refuses a combination.
- **Closing on its own** (`IdleClock`, tested). While Barback is open a timer asks twice a second whether it is in use: an item is being dragged or opened, the pointer is in a menu bar or over the drawer, or a hidden item shows a menu or popover. Any use starts the wait again. The timer does not fire while one of Barback's own menus tracks the mouse, so a check that comes late counts as use too.
- **Updates** (`Updater`). Sparkle, reading the feed named in `Info.plist`. `scripts/release.sh` puts the feed address and the public key there; a build without them (`swift run`, `--adhoc`) has no updater and makes no network connections.

## The app access panel

macOS 27.3 shows a panel listing the apps that use Accessibility ("Accessing keyboard and mouse"). `AccessPanel` hides it when the user turns that on in Settings. The method comes from [Disbar](https://github.com/stuible/disbar).

- `com.apple.universalaccess` holds both lists: `DisplayInUseState` (a property list of the apps in the panel, read by `AccessClients`, tested) and `APIUsageLiveActivityHiddenClients` (the apps it is hidden for). `_AXAPIUsageSetLiveActivityHiddenForClient` in `/usr/lib/libAccessibility.dylib` changes the second. It is private; without it the setting is not shown.
- Any app can read the file, but writing takes a grant, so Barback asks for it in an Open panel as for the other two, when the setting is turned on. Without the grant the setter still returns true and the calling process reads the new value back, while cfprefsd drops the write. Opening the file for writing tells the two apart. Measured on 27.3: with the file picked, the setter's writes were saved, and setting them back removed the key.
- macOS puts an app in `DisplayInUseState` late: measured, a new app's panel was up for 12.5 seconds before it was listed. So Barback hides every third-party app as it launches, before it can use Accessibility (`NSWorkspace.runningApplications`, observed; the launch notifications leave out menu bar apps). In three launches of an app unknown to Barback, the write landed 90 to 125 ms before the app's first use, and the panel never appeared. Barback also remembers the apps it ever hid and hides those from the start. It still reads the list every 5 seconds for what is not an app, such as a command-line tool with a grant of its own, whose panel can show once.
- It keeps the ones it hid in user defaults and shows those again when the setting is turned off or Barback quits; apps hidden before stay hidden.
- When the panel is hidden, macOS adds a menu bar item instead, owned by `com.apple.accessibility.AXVisualSupportAgent`. That process takes the item away when no app uses Accessibility and makes a new one when one does, so this happens many times a day. Barback switches it off in the allow list. `MenuBarAgent` never lists it, not even after a restart, so Barback adds the entry. `AXVisualSupportAgent`'s own `NSStatusItem VisibleCC Item-0` preference, which Disbar also sets, did nothing to an item already drawn.
- `MenuBarAgent` does not ask the allow list when it makes this item, because its owner holds the `com.apple.private.menubar.allow` entitlement (it logs `isAllowed: true` with the switch off, where an app's item gets `false`). It does obey the switch going off after that. So, as Disbar does, the switch waits *on* while there is no item, and goes off the moment there is one (`AccessIconCatcher`, tested). System Settings can therefore show it as allowed.
- Accessibility lists the item only once it is drawn, so the moment comes from the system log: `AccessIconWatcher` runs `log stream` with a narrow predicate while the setting is on, and `AccessIconLog` (tested) reads it. "Creating status item" does not name the owner; it is this item's right after its first scene is registered. Measured on 27.3: over eight items, the switch was off within 6 ms of the item being made, and `MenuBarAgent` registered no snapshot scenes, which it does for an item it draws.
- An item made with the switch already off, as when `MenuBarAgent` restarts, needs it switched on, seen (the log says so) and switched off: 59 ms. After such a restart the item is drawn with the rest of the menu bar, so it can show for an instant.
- Reading the log takes an administrator account. Without it, or if a macOS update changes the wording, the layout check finds the item once it is drawn and removes it, which takes seconds: three tries at most until it has been seen gone.

## UI notes

- The drawer and notices are non-activating panels at the pop-up menu level: the frontmost app keeps focus, as with a menu. Their buttons accept the first click.
- `MenuBarAgent` ignores a status item button's highlight, so the dot shows its open state with its own image (an empty ring for the dot itself; see [Barback's additions](#barbacks-additions)).
- Ctrl-C and `kill` quit Barback normally (signal handlers call `NSApp.terminate`), so items come back. A force quit or crash cannot be caught.

## Testing notes

- Synthetic clicks on menu bar items need a HID-sourced event with a click state, or `MenuBarAgent` ignores them.
- A synthetic ⌘-drag that sets the Command flag without a key-up leaves Command held; post a key-up afterwards.
- Never send Escape while a terminal is frontmost if an agent is running in it. Bring another app forward and check it is frontmost first.
- For scale, run 50 or more fixtures: the menu bar collapses what does not fit behind `«`, and the drawer wraps.
- A status-item fixture app (one copy in `/Applications`, one elsewhere) covers both kinds of `menuItemLocations`. Give fixtures a static menu, a menu rebuilt in `menuNeedsUpdate` (with a submenu, a check mark and a key equivalent), and a popover, to cover the ways a drawer item opens.
- A synthetic drag that starts where nothing takes it can grab a window's title bar instead; dragged to the top of the screen, it opens Mission Control. Check the drawer is open first.
