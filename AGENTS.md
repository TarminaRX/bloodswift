# Working on bloodswift

Mac and iPhone apps in Blood 0.0.30, drawn by SwiftUI. Read `README.md` first, then this.

## What the library is for

An app is four things its author writes, and nothing else: a state, a message type, `view` and `update`.

```blood
pub fn main() {
    provide { swiftui.Live } { swiftui.run("Clock", start(), view, update) }
}
```

Hold every change to these:

- **No plumbing in apps.** No C types, exports, callbacks, handles, selectors or `objc.*` names.
- **Effects are how an app reaches the outside.** Each thing it can use is one Blood `service` with a plain
  name, such as `foundation.Defaults`. A function that uses it says `needs { foundation.Defaults }` and
  names nothing else. A `Live` layer does the real work, and a `Memory` or `Stub` layer stands in for it in
  tests. The Objective-C calls behind it are private to the layer.
- **`Live` bundles combine.** `provide { swiftui.Live, foundation.Live, appkit.Live }` must work, so a
  bundle holds only its own package's services. Blood refuses a service provided twice.
- **Derives write what would repeat.** `@derive(swiftui.Message)` puts a reply into the message that asked.
- **Errors are typed** (`fails`), and absence is `Option`. Nothing traps on bad input from outside.
- **Testable without a window.** Anything an app does can be tested in plain Blood, fast and repeatably.
- **Swift holds no app state.** It draws what Blood describes and reports what the user does.
- The same app source runs on the Mac and the iPhone.

Small and plain beats complete. No option without a use, no speculative layer, no comment that repeats
the code. Doc comments say what a caller can't guess.

## Layout

| Path | What |
|---|---|
| `swiftui/app.blood` | `run`, `App`, and the turns Swift asks for |
| `swiftui/cmds.blood`, `sse.blood`, `derive.blood` | Commands, replies, `@derive(swiftui.Message)` |
| `swiftui/view.blood`, `extra.blood`, `node.blood`, `style.blood` | The view tree, what `.With` adds, its JSON, styles |
| `swiftui/diff.blood` | What to send Swift: the changes since the last tree |
| `swiftui/swift/` | The renderer: `App` (entry points), `Store` (turns, patches), `Wire` (reads Blood's JSON), `NodeView`, `Extras` (what `.With` adds), `Containers` (lists, stacks, tabs), `Table`, `Chart`, `Style`, `Commands`, `Notifications`, `Http`, `Socket` |
| `testing/` | The test kit, `swiftui.testing`. `screen.blood` alone knows node kinds; teach it new controls |
| `foundation/`, `security/`, `appkit/` | Apple's frameworks |
| `examples/` | One app per subject. Each is also a test of how easy the library is |
| `tools/` | The `bloodswift` command for apps outside this repo, and `new`'s template |
| `ios/` | The Xcode project the iPhone build copies, and `build.sh` for the examples |

`to_node` and `message` must walk the tree in the same order; a property test checks it. Swift finds a
control again by its path (`Node.at`), since Blood can change the screen before SwiftUI redraws. Before
sending an event, take the node from `store.now.at(path)`: it draws what is pending, and only `at` gives
a current `id`.

Comparing and patching take a `Node` whole, so a new field needs `Eq` in Blood and a line in `Wire.swift`. Two property
tests in `diff_tests.blood` hold Swift's tree to the view: one in Blood alone, which shrinks, and one
through the real `Store`.

## Commands

```sh
./build.sh                                  # Swift libraries and examples; before any `blood test`
blood test [FOLDER]                         # from the root
blood check swiftui examples/todo           # name folders: bare `check` fails on Blood's own `objc`
ios/build.sh --unsigned todo                # the iPhone build, without a phone
```

## Blood, learned the hard way

- `workspace.blood` pins Blood 0.0.30. Online docs may describe a newer one. Trust `blood guide TOPIC`,
  `blood show --docs NAME`, `blood map --sig 'std.x*'`, and grep
  `~/.blood/toolchains/v0.0.30/share/skill/references/`. Don't change the default toolchain: other projects on this
  Mac need theirs. Most of what follows was learned on 0.0.25.
- Generic functions that call each other and move an `M` out of a view tree can take `blood check`
  minutes, or hang it. `message` reads the tree and clones the one message.
- An iPhone crashes if Blood is told something while SwiftUI is redrawing, as it changes a selection or
  pops a page, and it is a step late with a copy of the tree kept in `@State`. See `choice`.
- Only `main`, tests and exports can `provide` a layer. Anything else says `needs`.
- A closure that captures can't be stored. `fn(T) -> R` values can, and `{ move t => .Draft(t) }` is one.
  `std.hot` boxes refuse even those.
- Services reach a closure from where it is written, so an `update` with services is passed as a closure.
- The `move` block behind `app.run` or `swiftui.bench` can't capture a layer that holds a `str` or a
  `Shared`: the build fails with "invalid BIR", though `check` and `test` pass. A layer holds a number
  instead (`foundation.suite`, the `std.hot` handle in `Defaults.Memory`), and `Stub`s stay out of it.
- A closure can't call a closure parameter from inside a second closure; pass the parameter on whole.
- A generic value returned from a borrow counts as borrowing it. Consume with `move`, or say `from {}`.
- Two test files in one package share a namespace: helper names must differ.
- Nothing fallible (`?`) may run while a forked task is open.
- A struct goes to C and Objective-C by value only with `move` (`move size: objc.CgSize`). Without it C gets
  a pointer, and reads garbage.
- A block can't capture a value whose type has parameters: capture its number.
- zsh doesn't split `$list`; pass folders as an array.
- macOS refuses notifications from an app in the temporary folder, and asking for the notification centre
  without a bundle aborts. `examples/tea` gets a bundle from its `build.sh` for that.
- A Mac app takes a bare argument for a file to open, and then shows no window.
- SwiftUI skips a view that is `Equatable` and unchanged. `.equatable()` on top breaks `Spacer` inside.

## Testing

- Test what a user would notice. A bug found by hand gets a test that fails without the fix.
- Test app logic with `swiftui.testing`. Go through Swift only to test Swift.
- Run anything about timing many times. An early success proves little.
- Never touch the user's own data: no general pasteboard, no real app settings, no other keychain items.
  Test names start with `dev.bloodswift.tests.`. Nothing may open windows or take focus during `blood test`.
- When you drive an app's window, drive only your own, by pid, and quit it afterwards.
- `leaks` reports a few constant blocks: Blood's buffer reuse. Compare 200 and 20,000 rounds.
- iOS has no Blood `main`; `ios/build.sh` generates the entry point. `ios/app/Wait.c` supplies what iOS
  before 17.4 lacks. After changes, `nm -u ios/build/libapp.a | grep os_sync` should list only those two.

Don't copy from rswift, which is GPL. Work from Apple's documentation and headers.
