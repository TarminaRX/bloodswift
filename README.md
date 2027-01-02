<div align="center">

<img src="assets/icon.svg" width="96" height="96" alt="bloodswift icon">

<h1>bloodswift</h1>

<p><strong>Native Mac and iPhone apps in Blood — SwiftUI draws the screen, Blood owns the rest.</strong></p>

<p>
  <a href="https://blood-lang.org/"><img src="https://img.shields.io/badge/Blood-0.0.30-C91232?style=flat-square&labelColor=18181B" alt="Blood 0.0.30"></a>
  <img src="https://img.shields.io/badge/Platforms-macOS%2015%2B%20%C2%B7%20iOS%2017%2B-27272A?style=flat-square&logo=apple&logoColor=FFFFFF&labelColor=18181B" alt="macOS 15+ and iOS 17+">
  <img src="https://img.shields.io/badge/Renderer-SwiftUI-27272A?style=flat-square&logo=swift&logoColor=FFFFFF&labelColor=18181B" alt="SwiftUI">
  <img src="https://img.shields.io/badge/Status-Pre--Alpha-82051F?style=flat-square&labelColor=18181B" alt="Pre-Alpha">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-27272A?style=flat-square&labelColor=18181B" alt="MIT License"></a>
</p>

<p>
  <a href="#quickstart">Quickstart</a> ·
  <a href="#packages">Packages</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#effects-and-testing">Effects &amp; testing</a> ·
  <a href="#examples">Examples</a> ·
  <a href="#running-on-iphone">iPhone</a> ·
  <a href="#known-limits">Known limits</a>
</p>

<br>

<img src="assets/gallery.png" alt="The charts page of the gallery example, running on macOS">

</div>

`bloodswift` lets you write native macOS and iOS apps in [Blood](https://blood-lang.org/) on top of SwiftUI and Apple's system frameworks. An app is four things: a state type, a message enum, `view`, and `update`. No C structs, no Objective-C selectors, no delegate callbacks in app code — and the same source builds for Mac and iPhone.

| Concern | You write | bloodswift handles |
| :--- | :--- | :--- |
| **UI & state** | `State`, `Msg`, `view(s)`, `update(s, msg, cmds)` in plain Blood | JSON view encoding, tree diffing, and incremental patches to Swift |
| **Rendering** | Declarative `.Column`, `.List`, `.Table`, `.Chart`, `.With` view trees | Native SwiftUI views, lazy list cells, and event routing back to Blood |
| **System APIs** | Typed effect requirements (`needs { foundation.Defaults }`) | Private Objective-C / Swift bridges and composable `Live` layers |
| **Verification** | Plain Blood tests with `.Memory`, `.Stub`, and `.Fixed` layers | Headless testing via `swiftui.testing` — no window, no real user data |

> **Pre-alpha software:** Blood `0.0.30` is pre-alpha, and so is `bloodswift`. Inspired by [rswift](https://github.com/eugenehp/rswift), with no shared code.

## Quickstart

Requires an **Apple silicon Mac** running **macOS 15+**, **Xcode**, and **Blood 0.0.30** (`blood toolchain install 0.0.30`).

From a clone of this repository:

```sh
tools/install.sh                 # links `bloodswift` into ~/.local/bin
bloodswift new hello && cd hello
bloodswift run                   # builds and launches the Mac app
```

### CLI commands

| Command | What it does |
| :--- | :--- |
| `bloodswift new NAME` | Scaffolds a new app in its own directory (`"My Notes"` works too) |
| `bloodswift run` | Builds and opens the Mac app; stdout/stderr stays attached to your terminal |
| `bloodswift test` | Runs your test suite headlessly, without opening a window |
| `bloodswift build` | Produces `build/Hello.app` with name and icon, ad-hoc signed for this Mac |
| `bloodswift iphone` | Builds, signs, installs, and launches on a connected iPhone ([details](#running-on-iphone)) |

### Project layout

| Path | Role |
| :--- | :--- |
| `main.blood`, `main_tests.blood` | Application code and unit/UI tests |
| `app.toml` | App name, bundle ID, version, icon path, and minimum macOS / iOS targets |
| `icon.svg` | Square artwork (SVG or PNG); each platform applies its own masking |
| `package.blood`, `workspace.blood`, `package.lock` | Blood package manifest, dependencies, and pinned toolchain version |

Each CLI command syncs the library from your local clone into the project's git-ignored `.bloodswift/` directory. Running `git pull` in your `bloodswift` clone updates every project on the next build, and standard `blood test` / `blood check hello` commands continue to work inside projects. Blood only resolves packages local to the project, and a remote fetch wouldn't include the compiled Swift static library, hence the local copy. Keep your clone in place — or rerun `tools/install.sh` if you move it.

To add Apple framework services (such as persistent settings or system info), declare them in `package.blood`:

```blood
deps: [
    Dep { name: "swiftui", allow_ffi: true }
    Dep { name: "foundation", allow_ffi: true }
    Dep { name: "objc", source: .Blood, allow_ffi: true }
]
```

## Packages

| Package | Capabilities | iPhone |
| :--- | :--- | :---: |
| [`swiftui/`](swiftui) | Windows, controls, tables, charts, styling, menu bar icon, notifications, timers, background tasks, HTTP, streaming, SSE, WebSockets | Yes |
| [`testing/`](testing) | `swiftui.testing`: headless screen driver, randomized user fuzzing, model checking | Tests only |
| [`foundation/`](foundation) | Saved settings (`Defaults`), system info, bundle metadata, locale, dates, standard folders | Yes |
| [`security/`](security) | Keychain storage for passwords and tokens | Yes |
| [`appkit/`](appkit) | Clipboard, native alerts, file panels, screens, Finder / Workspace, Dock badge, opening at login | Mac only |

## How it works

State lives exclusively in Blood. On launch, Blood serializes the view tree to Swift as JSON; on subsequent updates, it diffs the tree and sends only what changed. Swift renders real SwiftUI views — constructing only visible rows in lists — and sends user interactions back to Blood, which resolves the message and runs `update`. **Swift holds no application state.**

Here is a minimal timer. For a complete ~90-line persisted app, see [`examples/todo/main.blood`](examples/todo/main.blood) and [`examples/todo/store.blood`](examples/todo/store.blood).

```blood
pub fn update(mut s: State, move msg: Msg, mut cmds: swiftui.Cmds<Msg>) {
    match move msg {
        .Start => {
            cmds.latest(mut s.timer, cmds.after(1000, .Tick)) // replaces the one still running
        }
        .Tick => {
            s.seconds += 1
            s.timer = cmds.after(1000, .Tick)
        }
        .Stop => cmds.cancel(s.timer)
    }
}

pub fn view(s: State) -> swiftui.View<Msg> {
    .Row([
        .Styled(.Text("${s.seconds} seconds"), [.Font(.Title)]),
        .Button("Start", .Start),
        .Button("Stop", .Stop),
    ])
}
```

### Networking, streams, and WebSockets

`cmds.fetch` supports arbitrary HTTP methods, custom headers, raw byte bodies, and direct file downloads:

```blood
let _ = cmds.fetch(swiftui.HttpRequest { url, method: "POST", body: std.bytes.of_str(json) }, .Sent)
let _ = cmds.fetch(swiftui.HttpRequest { url, save_to: path }, .Downloaded)
```

Long-lived transfers emit incremental messages as data arrives, and any command can be cancelled with `cmds.cancel(id)`:

```blood
let _ = cmds.fetch(swiftui.HttpRequest { url, save_to: path, progress: true }, .Downloading) // .Progress, then .Reply
let _ = cmds.fetch(swiftui.HttpRequest { url, stream: true }, .Listening)                    // .Part, then .Reply
s.socket = cmds.connect(swiftui.SocketRequest { url, reconnect: true }, .Talking)            // .Opened, .Text, .Lost
let _ = cmds.send(s.socket, "hello")
```

`cmds.latest` keeps only the newest: it cancels what the slot held, so a slow old reply never lands on top of a new one.

```blood
cmds.latest(mut s.search, cmds.get(url, .Found)) // s.search: u64 in the state, 0 to start with
```

`swiftui.Sse` parses streamed chunks into Server-Sent Events. All networking runs through Apple's `URLSession` rather than Blood's built-in `http` package (whose TLS implementation is unaudited).

### Notifications

```blood
s.bell = cmds.notify(swiftui.Notification { title: "Your tea is ready", after_ms: 240_000 }, .Bell(.Pending)) // .Clicked or .Failed
```

The system does the waiting, so a notification for later comes even if the app has quit, and `cmds.cancel` takes it back. The first one makes the system ask the user for permission.

### Charts and tables

```blood
.Chart(.Line, .Labels(["Mon", "Tue", "Wed"]), [
    .{ name: "Tea", values: [3.0, 2.0, 4.0] },
    .{ name: "Coffee", values: [2.0, 3.0, 1.0] },
])

.With(.Table([.{ title: "Planet" }, .{ title: "Moons", align: .Trailing }], rows), [ // each row: .Row([cell, cell])
    .SortedBy(s.sort, { move sort => .Sort(sort) }), // clicks on a title; the app sorts
    .Selection(s.chosen, { move key => .Choose(key) }),
])
```

Charts draw `.Bar`, `.Line`, `.Area` or `.Dot`, over labels, numbers or times.

### Presentation, navigation, menus, and gestures

`.With(view, [...])` attaches overlays, chrome, menus, and interactions to any view. Because Blood owns presentation state, every dismissible surface carries the message to fire when the user closes it:

```blood
.With(page, [
    .Title("Notes"),
    .Toolbar([.IconButton("plus", "Add", .Add)]),
    .Sheet(swiftui.when(s.editing, editor(s)), .Cancel),
    .Confirm(swiftui.when(s.deleting, .{
        title: "Delete this note?",
        buttons: [.Styled(.Button("Delete", .Delete), [.Destructive])],
        closed: .Keep,
    })),
])
```

| Surface | Primitives |
| :--- | :--- |
| **Sheets & dialogs** | `.Sheet`, `.Popover`, `.Alert`, `.Confirm` |
| **Navigation** | `.Stack(home, pages, { depth => .Back(depth) })`, `.Title`, `.Toolbar` |
| **Layout containers** | `.Tabs`, `.Split` |
| **Menus** | `.Menu`, `.IconMenu`, `.ContextMenu`, `.Commands` (macOS menu bar on the root view), `.MenuBar` (an icon at its right, likewise) |
| **Tables** | `.SortedBy`, `.Selection`, `.WhenEmpty`, and `.ContextMenu` on a row |
| **Lists** | `.OnDelete`, `.OnMove`, `.Swipe`, `.Selection`, `.OnRefresh`, `.Search`, `.WhenEmpty` |
| **Gestures** | `.OnTap`, `.OnDoubleTap`, `.OnLongPress`, `.OnDrag`, `.OnHover` |
| **Text input** | `.OnSubmit`, `.Focused`, plus styles `.Keyboard`, `.Capitalize` |
| **Files** | `.OnOpen` (macOS: files opened with the app, by path) |
| **Appearance & shortcuts** | `.OnDarkMode`, plus styles `.Animated`, `.Offset`, `.Shortcut`, `.Destructive`, `.Cancel` |

Keep modifiers present across renders — pass `.None`, `false`, or `[]` when inactive — so SwiftUI preserves view identity, focus, and scroll position. [`examples/gallery`](examples/gallery) exercises every row above, and [`examples/dialog/main.blood`](examples/dialog/main.blood) shows calling AppKit or Foundation directly from `update`.

## Effects and testing

Every external capability is modeled as a Blood `service`. Functions declare what they depend on via `needs`, and `provide` supplies either the real Apple framework layer or an in-memory test double:

```blood
fn remember(s: State) needs { foundation.Defaults } {
    foundation.Defaults.save<State>("state", s)
}

test "the list survives a restart" {
    provide { foundation.Defaults.Memory } { .. } // touches no real system defaults
}
```

| Service | Test stand-in |
| :--- | :--- |
| `foundation.Defaults` — typed `save` / `load` for whole values | `.Memory` |
| `foundation.System`, `.Bundle`, `.Locale`, `.Dates`, `.Folders` | `.Stub` |
| `security.Keychain` — passwords and tokens | `.Memory` |
| `appkit.Dialogs` — alerts, prompts, open/save panels | `.Stub([.Click("Yes")])` (scripted responses) |
| `appkit.Clipboard`, `.Workspace`, `.Dock` | `.Memory` |
| `appkit.Screens`, `.Appearance` | `.Fixed` |
| `appkit.LoginItem` — opening at login | `.Memory(.Off)`, or `.Memory(.Blocked)` by the user |

`Live` bundles are scoped per package and compose cleanly:

```blood
provide { swiftui.Live, foundation.Live, security.Live, appkit.Live } { .. }
```

Random bytes and hostnames come from Blood's own `std.sys.Random` and `std.sys.Env`.

## Examples

Build the Swift libraries and every example from the repository root first (also required before running `blood test`):

```sh
./build.sh
```

Then run any example directly:

```sh
examples/gallery/gallery       # every view, modifier, and style
ROWS=10000 examples/rows/rows  # 10,000-row virtualized list (add TICK=1 for live updates)
examples/clock/clock           # timers, background work, and an HTTP request
examples/web/web               # arbitrary HTTP requests and remote images
examples/live/live             # download progress, SSE event stream, and WebSocket
examples/todo/todo             # persisted to-do list (~90 lines of Blood)
open examples/tea/Tea.app      # menu bar icon, notification, and opening at login
examples/dialog/dialog         # AppKit alerts and file panels from a SwiftUI app
examples/desktop/desktop       # AppKit utilities from the command line
examples/sysinfo/demo          # Foundation services and Keychain access
examples/frameworks/demo       # calling Metal, Accelerate, and CryptoKit directly
```

## Running on iPhone

Connect an unlocked iPhone running **iOS 17 or later**, then run from your app directory:

```sh
bloodswift iphone              # builds, signs, installs, and launches
```

You'll need an Apple ID configured in **Xcode → Settings → Accounts** with an **Apple Development** certificate. On first install, trust your developer profile on the device under **Settings → General → VPN & Device Management**.

- **Free Apple IDs work** within Apple's normal limits: apps expire after 7 days (re-run `bloodswift iphone` to re-sign), at most 3 apps can be installed at once, and bundle ID creation is weekly rate-limited.
- Pass `BUNDLE_ID=<id> bloodswift iphone` to reuse an existing bundle ID and replace that app.
- Pass `DEVICE=<udid>` or `TEAM_ID=<id>` when targeting a specific device or signing team.
- Use `ios/build.sh` to run the repo's examples on device (defaults to `todo`; e.g. `ios/build.sh live`).

### Platform differences on iOS

- `std.sys.Env.hostname` returns `localhost`.
- `foundation.Folders` resolves to the app's sandbox container, whose path changes across installs.
- Keychain items are scoped to the app, unreadable while the device is locked, and persist across app deletion.
- `foundation.Defaults.Suite` with your own bundle ID maps to the app's standard defaults; sharing a suite across apps requires an App Group.
- Blood's runtime uses two symbols introduced in iOS 17.4 (`os_sync_*`); [`ios/app/Wait.c`](ios/app/Wait.c) shims them for iOS 17.0–17.3. If a future Blood toolchain adds newer symbols, the binary may link and fail at launch on older iOS versions.

## Known limits

### Performance & layout

- **The whole view is rebuilt on each turn.** Blood calls `view` and holds the result against what Swift has. At 10,000 rows, that takes ~2 ms on an M5, with SwiftUI taking ~1.2 ms more.
- **Interactive lists use SwiftUI's `List`.** Plain lists are lightweight, but lists with `.OnDelete`, `.OnMove`, `.Selection`, `.OnRefresh`, or `.Swipe` delegate to SwiftUI's native `List` — at 10,000 rows, expect ~80 ms CPU per change and ~500 ms longer open time. Interactive lists ignore `.Spacing` and require an explicit `.Height` inside `.Scroll` or `.Form`.
- **Lists take full available width.** Rows align to the leading edge unless directed otherwise with `.Align`.
- **Use `.List` for anything long.** It builds only the rows in sight. `.Column` and `.Form` build all their children, which is what lets a column size itself to its content.
- **60 Hz ceiling on busy streams.** High-frequency streams redraw at most 60 times per second; Wikipedia's live edit firehose still uses ~13–18% of one M5 core.

### Menu bar, notifications & login

- **A menu bar icon keeps the app running** when its window closes; `cmds.show_window()` brings it back. The app still has a Dock icon, and opens its window at login.
- **Only a real app can notify or open at login.** Use `bloodswift build` or `run`; a bare binary gets `.Failed`. macOS also refuses notifications from an app in the temporary folder.
- **A notification belongs to the run that made it.** Once the app has quit, a click opens it again but sends no message, and `cmds.cancel` can't take it back.
- **A long table costs about what an interactive list does**: at 10,000 rows, ~60 ms CPU per change.
- **Tables on iPhone** show each row as its first cell with the others under it, and no titles to sort by.

### Networking & runtime

- **In-memory responses.** Any HTTP reply without `save_to` is buffered wholly in memory, regardless of size.
- **ASCII request headers.** Custom HTTP header values must be plain ASCII.
- **WebSocket reconnects start fresh.** Automatic reconnection requires `reconnect: true`, drops any in-flight messages, and requires re-authenticating on `.Opened`. Silent server disconnects are detected within ~40 seconds.
- **Background task cancellation is cooperative.** Cancelling background work discards its reply when it finishes rather than preempting execution.
- **Keychain & unsigned rebuilds.** macOS binds Keychain entries to the saving binary's code signature; rebuilding an unsigned Mac executable can re-trigger an access prompt.
- **`leaks` baseline.** Running `leaks` reports a few constant small blocks — these are Blood's reusable internal buffers and do not grow over time.

### Tooling & platform

- **macOS alert/sheet quirks.** A Mac alert with only an OK button ignores Escape (use Return), and macOS sheets/dialogs do not dismiss on an outside click — both are system behavior.
- **Pass folder names to `blood check` / `blood lint`.** Running bare `blood check` fails on Blood's own `objc` package; target packages explicitly instead (e.g. `blood check swiftui examples/todo`).
- **Untested by hand on iOS:** swipe actions, long press, pull-to-refresh, drag gestures, charts, tables, notifications, and VoiceOver on physical iPhone hardware.

## License

[MIT](LICENSE). Blood and its standard packages are MIT-licensed as well.
