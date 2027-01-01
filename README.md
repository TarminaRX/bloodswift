<img src="assets/icon.svg" width="64" height="64" alt="">

# bloodswift

Build Mac and iPhone apps in [Blood](https://blood-lang.org/), with SwiftUI and Apple's frameworks.
Inspired by [rswift](https://github.com/eugenehp/rswift), but sharing no code with it.

![The gallery app](assets/gallery.png)

Blood is pre-alpha, and so is this.

## Packages

| Package | What it does | iPhone |
|---|---|---|
| [`swiftui/`](swiftui) | Windows, controls, styling, timers, background work, web requests, live streams, WebSockets | yes |
| [`testing/`](testing) | `swiftui.testing`: tests with no window, random users, model checking | tests only |
| [`foundation/`](foundation) | Saved settings, system info, bundle, locale, dates, standard folders | yes |
| [`security/`](security) | Keychain passwords and tokens | yes |
| [`appkit/`](appkit) | Clipboard, alerts, file panels, screens, Finder, Dock badge | Mac only |

## Try it

Needs an Apple silicon Mac on macOS 15 or later, Xcode, and Blood 0.0.30 (`blood toolchain install 0.0.30`). From a clone of this repo:

```sh
tools/install.sh               # links `bloodswift` into ~/.local/bin
bloodswift new hello && cd hello
bloodswift run                 # builds and opens the Mac app
```

| Command | What you get |
|---|---|
| `bloodswift new NAME` | A new app in its own folder. `"My Notes"` works too |
| `bloodswift run` | The app, open on your Mac. What it prints stays in the terminal |
| `bloodswift test` | Your tests, without a window |
| `bloodswift build` | `build/Hello.app`, with its name and icon, signed for this Mac only |
| `bloodswift iphone` | The app on your iPhone ([more](#on-an-iphone)) |

A project holds your files and a few Blood needs:

| File | What it is |
|---|---|
| `main.blood`, `main_tests.blood` | The app and its tests |
| `app.toml` | Name, id, version, icon, and the oldest macOS and iOS it runs on |
| `icon.svg` | Square art, SVG or PNG. Each platform rounds it its own way |
| `package.blood`, `workspace.blood`, `package.lock` | Blood's own: packages used, and the Blood version |

Each command copies the library from your clone into the project's `.bloodswift/` folder, which git
ignores. So `git pull` in the clone updates every project, and `blood test` and `blood check hello` work
in a project as usual. Blood only accepts packages inside the project, and a fetched one would arrive
without its compiled Swift half, hence the copy. Keep the clone where it is, or run `tools/install.sh`
again after moving it.

To save settings or read the system, add the `foundation` package in `package.blood`:

```blood
deps: [
    Dep { name: "swiftui", allow_ffi: true }
    Dep { name: "foundation", allow_ffi: true }
    Dep { name: "objc", source: .Blood, allow_ffi: true }
]
```

### The examples

```sh
./build.sh                  # builds everything; run it before `blood test`
examples/gallery/gallery    # every view and style
ROWS=10000 examples/rows/rows  # a long list (TICK=1 changes it by itself)
examples/clock/clock        # a timer, background work and a web request
examples/web/web            # any web request, and pictures
examples/live/live          # download progress, a live event stream, a WebSocket
examples/todo/todo          # a to-do list that remembers its tasks
examples/dialog/dialog      # alerts and file panels from a SwiftUI app
examples/desktop/desktop    # AppKit from the command line
examples/sysinfo/demo       # Foundation and the keychain
examples/frameworks/demo    # Metal, Accelerate and CryptoKit, called directly
```

## Writing an app

An app is a state, a message type, and two functions: `update` changes the state, `view` describes the
screen. [`examples/todo/main.blood`](examples/todo/main.blood) is a whole app in about 90
lines, and [`store.blood`](examples/todo/store.blood) beside it saves the list.

```blood
pub fn update(mut s: State, move msg: Msg, mut cmds: swiftui.Cmds<Msg>) {
    match move msg {
        .Start => {
            cmds.cancel(s.timer) // in case it is already running
            s.timer = cmds.after(1000, .Tick)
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

Blood sends the view to Swift as JSON, and after that only what changed. Swift draws it with real
SwiftUI views and builds only the rows of a list that are in sight. A click goes back to Blood, which
finds its message and runs `update`. Swift keeps no app state.

Web requests can use any method, headers and raw bytes, or save straight to a file:

```blood
let _ = cmds.fetch(swiftui.HttpRequest { url, method: "POST", body: std.bytes.of_str(json) }, .Sent)
let _ = cmds.fetch(swiftui.HttpRequest { url, save_to: path }, .Downloaded)
```

Replies can also arrive bit by bit. Each step is a message, and `cmds.cancel(id)` ends any of them:

```blood
let _ = cmds.fetch(swiftui.HttpRequest { url, save_to: path, progress: true }, .Downloading) // .Progress, then .Reply
let _ = cmds.fetch(swiftui.HttpRequest { url, stream: true }, .Listening)                    // .Part, then .Reply
s.socket = cmds.connect(swiftui.SocketRequest { url, reconnect: true }, .Talking)            // .Opened, .Text, .Lost
let _ = cmds.send(s.socket, "hello")
```

`swiftui.Sse` turns the parts of an event stream into events. All of this goes through Apple's URLSession rather than Blood's own `http` package, whose TLS is unaudited.

## Sheets, navigation, menus and the rest

`.With(view, [..])` gives a view things to do: what it shows on top of itself, its title and toolbar, its
menus, swipe actions and gestures. Blood decides what is shown, as with everything else, so each comes with
the message that says the user closed it:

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

| For | Write |
|---|---|
| Sheets, popovers, alerts, confirmations | `.Sheet` `.Popover` `.Alert` `.Confirm` |
| Pages with the system's back | `.Stack(home, pages, { depth => .Back(depth) })`, `.Title` `.Toolbar` |
| A tab bar, a sidebar | `.Tabs`, `.Split` |
| Menus | `.Menu` `.IconMenu` views, `.ContextMenu`, `.Commands` (the Mac's menu bar, on the root view) |
| Lists | `.OnDelete` `.OnMove` `.Swipe` `.Selection` `.OnRefresh` `.Search` `.WhenEmpty` |
| Gestures | `.OnTap` `.OnDoubleTap` `.OnLongPress` `.OnDrag` `.OnHover` |
| Text | `.OnSubmit` `.Focused`, and the styles `.Keyboard` `.Capitalize` |
| Looks | the styles `.Animated` `.Offset` `.Shortcut` `.Destructive` `.Cancel`, and `.OnDarkMode` |

Write each one every time and pass `.None`, `false` or an empty list for "not now", so a view keeps its
focus and scroll position. [`examples/gallery`](examples/gallery) has one page for each row.

To use AppKit or Foundation inside `update`, see [`examples/dialog/main.blood`](examples/dialog/main.blood).

## Reaching the outside

Each thing an app can use is one service. A function names what it uses, and `provide` chooses the real
thing or a stand-in:

```blood
fn remember(s: State) needs { foundation.Defaults } {
    foundation.Defaults.save<State>("state", s)
}

test "the list survives a restart" {
    provide { foundation.Defaults.Memory } { .. } // no settings are touched
}
```

| Service | Stand-in for tests |
|---|---|
| `foundation.Defaults`: saved settings, with `save` and `load` for whole values | `.Memory` |
| `foundation.System`, `.Bundle`, `.Locale`, `.Dates`, `.Folders` | `.Stub` |
| `security.Keychain`: passwords and tokens | `.Memory` |
| `appkit.Dialogs`: alerts, questions, file panels | `.Stub([.Click("Yes")])`, answers in advance |
| `appkit.Clipboard`, `.Workspace`, `.Dock` | `.Memory` |
| `appkit.Screens`, `.Appearance` | `.Fixed` |

`provide { swiftui.Live, foundation.Live, security.Live, appkit.Live }` gives the real ones, or any of them. Random bytes and the host
name come from Blood's own `std.sys.Random` and `std.sys.Env`.

## On an iPhone

Plug in an unlocked iPhone with iOS 17 or later, and in your app's folder:

```sh
bloodswift iphone              # builds, signs, installs and opens it
```

You need an Apple ID in Xcode > Settings > Accounts, with an "Apple Development" certificate. The first
time, also trust yourself on the phone: Settings > General > VPN & Device Management.

A free account works, within Apple's limits: an app stops opening after 7 days (run the command again),
only three can be on the phone, and you can make only a few new ids a week. `BUNDLE_ID=<id> bloodswift
iphone` reuses one, replacing that app. `DEVICE=<udid>` and `TEAM_ID=<id>` pick a phone and a team.

`ios/build.sh` does the same for an example: the to-do app, or `ios/build.sh live`.

Some things differ there:

- `std.sys.Env.hostname` says `localhost`.
- `foundation.Folders` are the app's own, and their paths change with each install.
- A keychain item belongs to the app alone, can't be read while the phone is locked, and stays when the
  app is deleted.
- `foundation.Defaults.Suite` with the app's own bundle id means the app's own settings, and sharing a
  suite between apps needs an app group.

Blood's runtime uses two functions that arrived in iOS 17.4. `ios/app/Wait.c` supplies them for older
phones. If a new Blood version needs more, the app will link and then fail to open.

## Known limits

- **Blood still builds and compares the whole view** on every change. With 10,000 rows that is about
  5 ms on an M5, and SwiftUI takes about as long again.
- **A list takes all the width on offer**, and its rows sit at its leading edge, or where `.Align` says.
- **A list that can delete, reorder, select, refresh or swipe is SwiftUI's own**, which at 10,000 rows
  takes about 80 ms of CPU per change and half a second longer to open. Plain lists don't. It takes no
  `.Spacing`, and inside a `.Scroll` or `.Form` it needs a `.Height`.
- **A Mac alert with only OK ignores Escape** (Return presses it), and Mac sheets and dialogs don't close
  on a click outside. Both are the system's doing.
- **Only lists are lazy.** 10,000 children in a `.Column` or `.Form` are all built.
- **Request headers** are plain ASCII.
- **A WebSocket reconnects only with `reconnect: true`**, and starts afresh: sign in again on `.Opened`.
  Messages on their way when it drops can be lost. A server that stops answering is noticed within 40
  seconds.
- **A busy stream redraws at most 60 times a second.** Wikipedia's live edits still take 13 to 18% of
  one M5 core.
- **A reply not saved to a file is held in memory**, whatever its size.
- **Cancelling background work** hides its result but doesn't stop it.
- **The keychain ties an item to the program that saved it.** Rebuilding an unsigned program can make
  macOS ask before it reads the item again.
- **A bare `blood check` or `blood lint` fails** on Blood's own `objc` package. Name the folders instead:
  `blood check swiftui examples/todo`.
- **`leaks` reports a few small blocks.** They are buffers Blood keeps for reuse, and don't grow.
- **Not tried by hand:** swiping, long press, pull to refresh and drag on an iPhone, and VoiceOver there.

## License

[MIT](LICENSE). Blood itself and its packages are MIT too.
