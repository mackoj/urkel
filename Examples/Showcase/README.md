# Urkel DSL Showcase

A collection of `.urkel` state machine definitions covering every construct
in the Urkel DSL v2. Each example is self-contained and demonstrates specific
language features. What the language doesn't do yet is in the
[main README](../../README.md#what-works-and-what-is-planned).

> **Note:** `swift test --package-path Examples/Showcase` generates the machines in `Sources/Showcase`, compiles them
> and runs some of them. The machines in `Planned/` wait for constructs that don't
> work yet, so nothing builds them.

---

## Examples

| File | Machine | Key Features Demonstrated |
|------|---------|--------------------------|
| `toggle.urkel` | Toggle | Core structure, `*` wildcard, `final` |
| `traffic-light.urkel` | TrafficLight | `after()` timer, cyclic FSM |
| `door-lock.urkel` | DoorLock | Guards, event params, `after()`, `@entry`/`@exit` |
| `counter.urkel` | Counter | `-*>` handler, `-*>` output event, `@entry`, self-transition |
| `data-fetch.urkel` | DataFetch | Async loading pattern, timeout, `final` with output |
| `auth.urkel` | Auth | `after()` refresh timer, output event, guard on network |
| `folder-watch.urkel` | FolderWatch | `init` params, output events, producer lifecycle |
| `price-ticker.urkel` | PriceTicker | Multiple output events, reconnect loop |
| `player.urkel` | Player | Compound state, guard, state data, `after()`, `-*>` handler, `@snapshot`, `@observable` |
| `media-player.urkel` | MediaPlayer | Compound states, `@history`, history target |
| `ble-peripheral.urkel` | BLEPeripheral | `init` params, reconnect with `after()`, output event |
| `ble-scale.urkel` | Scale | `@import`, `=>` fork, `@on` reactive, `@on X, OwnState` |
| `Planned/ble-heart-rate.urkel` | HeartRate | Composition + output events, compound `@on` condition |
| `elevator.urkel` | Elevator | Compound state, `@history`, `after()` auto-close |
| `checkout.urkel` | Checkout | The README's example: context threading, `@snapshot`, `@observable` |
| `subscription.urkel` | Subscription | `@pure`, state data, `*` |
| `session.urkel` | Session | Data and timers in nested states, guards on a timer, `@history`, `@snapshot`, `@observable` |
| `network-request.urkel` | NetworkRequest | `@history`, guards on a timer, state data, four final states |
| `reader.urkel` | Reader | Transitions to and from nested states, hooks on them, `@history`, `@snapshot` |
| `call.urkel` | Call | `@pure` with a compound state, `@snapshot` |
| `checkout-wizard.urkel` | CheckoutWizard | Sequential wizard, guards, `final` with output, an output event from `*` |
| `vending-machine.urkel` | VendingMachine | Complementary guards on same event, coin accumulation |
| `Planned/login-session.urkel` | LoginSession | Sub-machine with reactions, nested session states. Waits for a `TokenRefresher` machine |
| `Planned/image-pipeline.urkel` | ImagePipeline | `@parallel` |
| `Planned/print-job.urkel` | PrintJob | `@parallel`, `region`, `@on P::done`, `@on P.Region::State` |
| `ble-blender.urkel` | BLEBlender | Large flat FSM, `@import`, speed changes via `-*>` |
| `runner.urkel` | Runner | `@entry`/`@exit`, `always` + guard, `-*> always` per-frame |
| `enemy-ai.urkel` | EnemyAI | `after()` timers, `-*> always` per-frame, `always` guard |
| `game-session.urkel` | GameSession | Full UI flow, `@entry`/`@exit` for effects, output events |

---

## DSL Features Coverage

| Feature | Example(s) |
|---------|-----------|
| `machine X @pure` | `subscription`, `call` |
| `machine X @snapshot` | `checkout`, `player`, `reader`, `call` |
| `machine X @snapshot @observable` | `checkout`, `player` |
| `init(params) State` | `folder-watch`, `price-ticker`, `ble-peripheral` |
| `state(params) Name` (state-carried data) | `data-fetch`, `wizard`, `subscription` |
| `final Name(params)` | `data-fetch`, `checkout`, `vending-machine` |
| `state Name @history` | `reader`, `session`, `network-request` |
| `state(params) Name { }`, data and timers inside | `session` |
| `after(…) [guard]` | `session`, `network-request` |
| `@entry` / `@exit` | `door-lock`, `counter`, `folder-watch`, `runner`, `enemy-ai`, ... |
| `[guard]` | `door-lock`, `auth`, `checkout`, `ble-scale` |
| `-*>` in-place handler | `counter`, `folder-watch`, `media-player`, `runner`, `enemy-ai` |
| `-*>` output event | `counter`, `folder-watch`, `price-ticker`, `ble-peripheral`, ... |
| `always` (eventless) | `runner`, `enemy-ai` |
| `-*> always / action` | `runner`, `enemy-ai` |
| `after(duration)` | `traffic-light`, `door-lock`, `auth`, `elevator`, `enemy-ai`, ... |
| `*` wildcard source | `toggle`, `traffic-light`, `checkout`, `game-session` |
| Compound state `{ }` | `player`, `call`, `reader` |
| `Parent.Child` in transitions and hooks | `reader` |
| `@parallel` / `region` | `print-job` |
| `@import` + `=>` fork | `ble-scale`, `ble-heart-rate`, `ble-blender` |
| `@on Mach::State` | `ble-scale`, `ble-heart-rate` |
| `@on X, OwnState` | `ble-scale`, `ble-heart-rate` |
| `@on P::done` | `print-job` |
| `@on P.Region::State` | `print-job` |
| Doc comments (`##`) | `folder-watch`, `ble-scale`, `ble-heart-rate`, `media-player` |
