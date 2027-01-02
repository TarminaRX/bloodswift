# Testing apps

An app is a state, `view` and `update`, so it can be tested with no window, no Swift and no waiting.

```blood
impl swiftui.testing.App<Msg> for State { fn draw(s: State) -> swiftui.View<Msg> { view(s) } }

test "adding a task clears the field" {
    let ui = swiftui.testing.open(start(), update)
    ui.type("New task", "Buy milk")
    ui.click("Add")
    ui.expect("1 left of 1")
    assert ui.field("New task") == ""
}
```

The `impl` line is needed once per app, because Blood can't keep a generic `view` function in a struct.

Add the package to the app's `package.blood`. As a test dependency, it never ships:

```blood
test_deps: [Dep { name: "swiftui.testing", allow_ffi: true }]
```

## Acting and looking

Controls go by what a user sees or hears: a button's title, a field's prompt, a `.Label` style. When two
share a name, say where: `ui.click("Download > Stop")` is the Stop in the section, row or list item that
says Download. If that doesn't tell them apart, `"Delete #2"` is the second.

| Act | Look |
|---|---|
| `click` `toggle` `type` `pick` | `expect` (fails with the screen unless a whole text is there), `sees` (the same, as a yes or no), `mentions` (part of one) |
| `drag` (slider), `increase` `decrease` (stepper) | `field` `checked` `number` `selected` |
| `back` (a stack's page, then a sidebar's), `dismiss` (a sheet or dialog) | `has` `enabled`, `screen` (all of it, as text) |
| `submit` (Return), `focus_on` | |
| `delete` `select` `move_row` `refresh` (lists; `select` in tables too) | `notifications`, `window_shown` |
| `click_notification` `refuse_notification` | |
| `double_click` `hold` `drag_by` `hover`, `dark` (Dark Mode) | |

A tap on a view, a menu's item, a swipe action, a table's column title and a menu bar command are all a
`click`. An item in the menu bar, or behind the app's icon there, goes by a bare name only if nothing on
screen has it; otherwise say `"Demo > Lists"`. While a sheet or dialog is up, what is behind it is disabled,
but not the icon's menu.

`type` replaces what the field holds, one keystroke at a time. A control that is missing or disabled fails
the test and shows the screen:

```
there is no thing to click called "Nope". The things to click on screen: "Main", "Other", "Sound", "Start", ...
On screen:
  sidebar: *Main* | Other
  -- Text
    Name: []
    Notes: [[]] (disabled)
  -- Timer
    0 seconds  (Start)  (Stop)
  ...
Waiting for: POST https://a.test/one; a timer, 1000 ms from now
```

Two rows of one list with the same key also fail the test, after any action, at launch and in `expect`.
SwiftUI can't tell such rows apart, so deleting one could tell the app about a key it never used. `fuzz` and
`prove` check it as a rule of their own, even when given none.

## Commands

Nothing real happens. The test holds the clock and plays the servers.

| | |
|---|---|
| Launch | `ui.launch(.Launch)`, like `run`'s `first` |
| Timers | `ui.advance(ms)`, `ui.timers()` |
| Requests | `ui.requests()` (all asked), `ui.waiting()` (URLs in flight) |
| Answers | `ui.reply(url, body, 404)`, `fail`, `progress`, `part` |
| Sockets | `opened`, `text`, `lost`, `closed`, `ui.sent(url)` |
| `cmds.run` | Done at once. `hold_jobs` + `finish_job` to step, `fake_jobs` for slow ones |

Answers can come in any order. One that no server could send, such as a part for a request that didn't
ask to stream, fails the test. A cancelled command is gone, so nothing can answer it.

## Services

When `update` needs services, no struct can keep it, so hand it over with each action, inside your
stand-ins:

```blood
provide { foundation.Defaults.Memory } {
    let ui = swiftui.testing.hosted<State, Msg>(load())
    ui.act(.Type("New task", "Buy milk"), saving) // `saving` updates, then saves
}
```

`launch_with` and `fuzz_with` take it the same way. A rule can't use a service; check what a stand-in
holds with an ordinary `assert`.

## Random users

```blood
test "random users never leave two of anything in flight" {
    app().fuzz([
        swiftui.testing.rule("at most a send and a download in flight", { ui => ui.waiting().len() <= 2 }),
    ])
}
```

200 users each do 50 things: click, type, drag, wait, and answer as the server. Rules are checked after
every step. A failure is cut down until no step can go:

```
rule broken: "at most a send and a download in flight"
after 3 steps (a random user took 22; seed 1):
  1. click "Send"
  2. click "Send"
  3. click "Send"
On screen:
  ...
To see it again: ui.replay([.Click("Send"), .Click("Send"), .Click("Send")])
```

A rule reads `ui.state`, `ui.before` (the state one step ago), the screen and what is waiting. The same
seed gives the same run. Tune it with `.{ runs: 1000, words: ["x"], bodies: ["{}"] }`.

A trap in `update` or `view` stops the test at its line, with no list of steps. Run again with
`.{ trace: true }` and `--show-output` to see them.

## Proof

`prove` tries every order of clicks, timers and replies, breadth first, with `verify`'s model checker, so
what it finds is the shortest way:

```blood
app().prove(rules, { s, ids => "${ids.place(s.timer)} ${ids.place(s.fetch)} ${s.address} ${s.page}" })
```

The second argument says what matters about a state. Two states with the same text count as one. Waiting
commands and their messages are added for you, so the message type needs `@derive(Show)`.

Know the limits:

- **A failure is always real. A pass is only as good as the key.** Leave out only what `update` never
  reads, such as a running count. Never write a command id; ids grow forever, so write `ids.place(id)`.
- **Apps with endless states need a bound.** A growing list never finishes: give `.{ depth: .Some(6) }`,
  which proves nothing about longer runs. Without it, the checker gives up past 20,000 states.
- **Time isn't modelled.** Any waiting timer may go off next, so a rule that holds only because a 100 ms
  timer beats a 5 s one is reported broken.
- **Typing and replies are samples.** It types `""` and `"a"` and answers with an empty body, unless
  `words` and `bodies` say otherwise.
- **Rules can't read old history,** only what the last step asked for or sent.
- **It needs `open`.** An `update` with services can be fuzzed, not proved.

## What it doesn't cover

It runs natively, which is what `blood test` does by default; the VM refuses it.

The kit tests what Blood describes. It doesn't run SwiftUI, so it says nothing about layout, whether
SwiftUI really moves the focus,
whether a control is scrolled out of sight, or how URLSession behaves. Keep a few tests that go through
Swift for that, as the examples do.
