<img src="assets/icon.svg" width="64" height="64" alt="">

# bloodswift

Apple frameworks from [Blood](https://blood-lang.org/). Early experiments, inspired by
[rswift](https://github.com/eugenehp/rswift) but sharing no code with it.

| Folder | What it shows |
|---|---|
| [`frameworks/`](frameworks) | Foundation and Metal through Objective-C, Accelerate through C, CryptoKit through a Swift shim |
| [`swiftui/`](swiftui) | A SwiftUI to-do app whose state, logic and view are written in Blood |

![The to-do app](assets/todo.png)

## Run

Needs an Apple silicon Mac on macOS 15 or later, Xcode, and Blood 0.0.25.

```sh
frameworks/build.sh && frameworks/demo
swiftui/build.sh && swiftui/todo
```

Run `blood test` inside either folder, after its `build.sh`.

## How the SwiftUI app works

1. `view(state)` in `main.blood` describes the screen as a tree of `View<Msg>`.
2. Blood sends that tree to Swift as JSON. `swift/Renderer.swift` draws it with real SwiftUI views.
3. A click or keystroke goes back to Blood with the node's id. Blood finds that node's message,
   runs `update`, and Swift redraws.

Swift keeps no app state.

## Known limits

- **Every event redraws the whole tree.** A round trip, before SwiftUI draws, takes about 0.04 ms
  with no tasks and 2.3 ms with 500 (M5, release build).
- **Each app needs its own two exported functions.** Blood can't export generic ones.
- **No way yet for Blood to start an update itself**, such as from a timer or a network reply.
- **Only eight view types**, with no styling.
- **iOS compiles and links but has never been run.** Blood builds a static library there and a
  Swift `@main` starts the app. That variant isn't in this repo yet.
- In `frameworks/`, run `blood check main.blood`. A bare `blood check` also checks Blood's `objc`
  package, which fails when used from outside Blood's own repo.
- `leaks` reports a few small blocks in a running app. They are buffers Blood keeps for reuse: the
  count is the same after 200 and 20,000 updates.
