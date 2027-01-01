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
| [`foundation/`](foundation) | Saved settings, system info, bundle, locale, dates, standard folders | yes |
| [`security/`](security) | Keychain passwords and tokens | yes |
| [`appkit/`](appkit) | Clipboard, alerts, file panels, screens, Finder, Dock badge | Mac only |

## Try it

Needs an Apple silicon Mac on macOS 15 or later, Xcode, and Blood 0.0.25.

```sh
./build.sh                  # builds everything; run it before `blood test`
examples/gallery/gallery    # every view and style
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

Blood sends the view to Swift as JSON, and Swift draws it with real SwiftUI views. A click goes back to
Blood, which finds its message and runs `update`. Swift keeps no app state.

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

`provide { swiftui.Live, foundation.Live, security.Live }` gives the real ones. Random bytes and the host
name come from Blood's own `std.sys.Random` and `std.sys.Env`.

## On an iPhone

`ios/build.sh` builds the to-do app, then signs, installs and opens it; `ios/build.sh live` does the same
for the live example. It needs iOS 17 or later, and an
Apple ID with an "Apple Development" certificate in Xcode > Settings > Accounts. With a free account the
app stops opening after 7 days; run the script again to renew it.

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

- **Every change sends the whole view.** That takes about 0.02 ms for a small screen and 2.2 ms for 500
  rows on an M5, before SwiftUI draws.
- **Request headers** are plain ASCII.
- **A WebSocket reconnects only with `reconnect: true`**, and starts afresh: sign in again on `.Opened`.
  Messages on their way when it drops can be lost. A server that stops answering is noticed within 40
  seconds.
- **A busy stream redraws the screen for every part.** Wikipedia's live edits take about 15% of one M5
  core.
- **A reply not saved to a file is held in memory**, whatever its size.
- **Cancelling background work** hides its result but doesn't stop it.
- **Each app exports one callback**, because Blood can't export generic functions.
- **The keychain ties an item to the program that saved it.** Rebuilding an unsigned program can make
  macOS ask before it reads the item again.
- **A bare `blood check` or `blood lint` fails** on Blood's own `objc` package. Name the folders instead:
  `blood check swiftui examples/todo`.
- **`leaks` reports a few small blocks.** They are buffers Blood keeps for reuse, and don't grow.
- **Not tested:** light mode, VoiceOver, and the sidebar on an iPhone.
