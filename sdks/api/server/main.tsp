// The server API: called by a shop's own servers with a secret key. It shares
// no models with the client API (`../client`): each contract is a promise to a
// different consumer and changes at its own pace. The one exception is the
// analytics event list (`../analytics/events.tsp`): an event means the same
// whichever API reports it, so both take it from there.
import "./core.tsp";
import "./meta.tsp";
import "./catalog.tsp";
import "./sessions.tsp";
import "./bodies.tsp";
import "./size-evaluation.tsp";
import "./try-ons.tsp";
import "./events.tsp";
