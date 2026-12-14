// The server API: called by a shop's own servers with a secret key. It shares
// no models with the client API (`../public`): each contract is a promise to a
// different consumer and changes at its own pace.
import "./core.tsp";
import "./meta.tsp";
import "./catalog.tsp";
import "./sessions.tsp";
import "./bodies.tsp";
import "./size-evaluation.tsp";
import "./try-ons.tsp";
