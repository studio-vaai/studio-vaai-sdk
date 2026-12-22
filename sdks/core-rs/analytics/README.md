# analytics

The try-on's analytics: the experience's facts as the visits and events the collector takes (`POST /events` of the client API). Both SDKs use it through `studio-vaai-core`'s `TryOnAnalyticsCore`, which asks the host's `AnalyticsHost` for the time, random identifiers and the shop's switch, and hands it each message as its request to send.

```text
ExperienceEvent (state machine)    cart, order, entry point, experiment (the shop)
            |                                  |
            +----------------+-----------------+
                             |
          TryOnAnalyticsCore (studio-vaai-core)  <-- AnalyticsHost: now_ms,
                             |                     random_uuid, enabled
                    Analytics (this crate)
                             |
                       VisitMessage
                             |
          TryOnAnalyticsCore: the request
                             |
         AnalyticsHost::send: POST /events, at once
```

- **This crate** owns the visit: which facts are events, their order and timing, the limits, and when the visit goes out again.
- **The host** owns the monotonic clock, the random identifiers, the page's hidden or the app's background signal, whether the shop has analytics on, and the request itself.

`Analytics` is a reducer: it performs no I/O, reads no clock and draws no randomness. Each `Input` brings the time, whether analytics is on, and fresh identifiers; `Analytics::handle` returns the messages to send, in order.

## Privacy

A visit holds what one opening of the try-on did, and nothing that names the shopper or the device:

- Visit and event identifiers are random UUIDs version 4 that the host draws for that visit or event alone, kept in memory only. The crate refuses any other version, so none derives from the session's identifiers, which are version 8.
- No session, user or visitor identifier, no device context, no SDK version and no time of day: an event's time is whole seconds since the try-on opened.
- With analytics off, any input drops the visit and nothing is sent.
- Disposed, nothing more is recorded or sent.

## Values

- **`RandomId`**: a UUID version 4.
- **`FreshIds`**: the identifiers the host draws for one input: one for a visit it may open, one for an event it may record. Without one, what needs it is dropped.
- **`CommerceItem`**: a cart item or an order: its product ID, the product's ID as the APIs name it (the same as `view-opened`'s), and the variant's item on each axis.
- **Shop values**: text an event holds: product IDs, and what the shop writes itself, as it writes it: entry points' labels, sizes and lengths ("product page", "36/38", "Größe 36"). 1 to 64 characters, no control character; `shop_value` checks it, as the collector does.
- **Sizes and lengths**: a variant's size is its item on the `size` axis; its length is its item on `length`, or else on `style`, where our catalog sells lengths (W27 L30).

## Protocol

`Input { now, enabled, ids, kind }`: the time on the host's monotonic clock (`MonotonicMillis`, the state machine's time value), whether the shop has analytics on, fresh identifiers, and `InputKind`:

- `Experience(ExperienceEvent)`: a fact of the experience.
- `CartItemAdded(CommerceItem)` and `OrderPlaced(CommerceItem)`: the shop's cart or checkout confirmed them.
- `EntrypointShown { product_id, entry }` and `ExperimentAssigned { enabled }`: the shop showed the entry point, or put the shopper in an arm of the try-on experiment.
- `Hidden`: the page was hidden or the app went to the background.
- `Dispose`: the analytics goes away.

The output is `VisitMessage`s, the contract's type: a visit's (with `id` and `age`), or one event alone (without either, and the event without `at`).

## State

One visit at a time: none, open (the try-on shows), or closed (the try-on closed, and late events still join it). Disposed takes nothing more. A visit keeps its identifier, its product, when it opened, its events as they are sent, their bytes, how many the last message held, whether it is full, and the variants named so far.

## What each input does

- **The try-on opens**: the previous visit goes out if it grew since its last message, and a new visit starts with `view-opened`.
- **A fact**: becomes the event the table below names, if any, at whole seconds since the opening. A fact about a variant needs the variant's size: the crate learns it from the facts that carry the variant's foreign IDs (a try-on request, a variant change, an add to cart, a presented result), and records nothing for a variant it cannot name.
- **The try-on closes**: `view-closed`, with the step it closed on, and the visit goes out.
- **Closed**: each later event joins the visit, which goes out again at once.
- **A cart item or order**: joins the visit of its product while the visit can take it, and goes alone otherwise. Without a size, it is not sent.
- **The entry point and the experiment**: always alone.
- **A wait**: an `OperationWaited` fact (the host's timer for a photo or a try-on passed `slow` or `deadline`, and the host told the core) becomes `operation-timing`, always alone and once, never in the visit. A visit repeats its events in every message, so the collector could not count it at intake; sent alone, it arrives once and feeds the client timing alerts.
- **Hidden**: the visit goes out if it grew.
- **Dispose**: the visit goes out if it grew; then nothing more.
- **Off**: one rule, before all of the above: any input while analytics is off drops the visit and sends nothing; `Dispose` still ends in disposed.

A visit takes at most 256 events and is sent for at most four hours; past that it is dropped. Its message stays within 60 KiB: an event that would pass it makes the visit full, and a full visit takes no more events but its closing, which has the last of the 256 places and the room above 60 KiB to the collector's 64 KiB. The bytes are counted exactly as sent, one event at a time: each event's JSON with its comma, and the envelope at the largest age.

| Fact                                                                    | Event                                                         |
| ----------------------------------------------------------------------- | ------------------------------------------------------------- |
| `Journey::Opened`                                                       | `view-opened` (starts the visit)                              |
| `Journey::Closed`                                                       | `view-closed`                                                 |
| `Journey::StepChanged` to the introduction, height or variant selection | `intro-shown`, `height-step-shown`, `variant-selection-shown` |
| `Journey::PhotoSourceStarted`, `PhotoSourceCancelled`                   | `photo-source-opened`, `photo-source-cancelled`               |
| `Journey::PhotoProcessing` (the photo goes to our check, each attempt)  | `photo-submitted`                                             |
| `Journey::VariantChanged`                                               | `variant-changed`                                             |
| `Journey::ImagePresented`                                               | `try-on-result-shown`                                         |
| `ConsentGranted`                                                        | `consent-granted`                                             |
| `SessionFailed`                                                         | `session-failed`                                              |
| `Photo::Committed`, `Rejected`, `Failed`                                | `photo-accepted`, `photo-rejected`, `photo-failed`            |
| `Height::HeightSet`, `SetHeightFailed`                                  | `height-set`, `height-failed`                                 |
| `OperationUncertain` of a photo or height                               | `photo-failed` or `height-failed`, `unknown-outcome`          |
| `DeviceRecovery`, except a cancelled picker                             | `photo-source-failed`                                         |
| `TryOnStarted`, `TryOnRefused`, `TryOnFailed`                           | `try-on-started`, `try-on-refused`, `try-on-failed`           |
| `TryOnUncertain`                                                        | `try-on-failed`, `unknown-outcome`                            |
| `OperationWaited`                                                       | `operation-timing`, alone                                     |
| `AddToCartRequested`                                                    | `cart-item-add-requested`                                     |
| `SizesEvaluated`                                                        | `sizes-evaluated`                                             |

A failure or unknown outcome of work whose deadline the host reported (the fact's `timed_out`) has the reason `timeout` instead.

An unknown outcome can still settle later in the same opening: the visit then holds both, such as `try-on-failed` with `unknown-outcome` and then `try-on-result-shown`, as `height-failed` with `unknown-outcome` and then `height-set`.

Every other fact records nothing. The mapping is one exhaustive `match`, so a new fact has to be decided here.
