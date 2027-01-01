# Composing Multiple Machines

Carry one machine inside another, and react to what happens to it.

## Declare it

```text
machine Scale
@import Radio

@states
  init Off
  state Pairing
  state Weighing
  final PoweredOff

@transitions
  Off -> wake -> Pairing => Radio.init
  @on Radio::Connected, Pairing -> Weighing
  @on Radio::Lost -*> / showWarning
  * -> powerOff -> PoweredOff
```

- `@import Radio` names a machine generated in the same module. Any other import is a Swift module.
- `=> Radio.init` starts a `Radio` when the transition succeeds. The `Scale` carries it from then on.
- `@on Radio::Connected` is what `Scale` does when you tell it that its radio connected. `, Pairing` limits it to one
  state; without it, every state reacts.

## Start it

`start` asks for a closure that makes the sub-machine. Pass it there whatever the sub-machine needs: arguments in
`=> Radio.init(…)` are not supported.

```swift
let scale = ScaleClient().start(makeRadio: {
    RadioState(RadioClient(effects: radioEffects).start(id: radioID))
})
```

## React to it

The combined state has one method per `@on`. A phase without that reaction ignores it, since nothing was asked of it:

```swift
var scale = ScaleState(scale)
try await scale.wake()
await scale.onRadioConnected()   // Pairing → Weighing
```

## What it doesn't do

Urkel doesn't forward events from the parent to its sub-machine or watch it: your code drives both. `@parallel` regions
and references to a nested state of a sub-machine are not supported.
