import type { HttpRequest } from "../../build/wasm2/api.js";
import type { ExperienceEvent } from "../../build/wasm2/state_machine.js";
import type { AnalyticsHost, TryOnAnalyticsCore } from "../../build/wasm2/studio_vaai_core.js";

export interface AnalyticsOptions {
  clientApiKey: string;
  baseUrl?: string;
  /** The storefront can turn collection on or off over the lifetime of the widget. */
  enabled: () => boolean;
  fetch?: typeof fetch;
}

/** A product added to the cart or ordered. */
export interface CommerceAnalyticsEvent {
  /** The product's `productId`, as the client API names it; not the storefront's product ID. */
  productId: string;
  /** The variant's item on each axis, such as `{ size: "M", colorway: "blue" }`. */
  foreignIds: Readonly<Record<string, string>>;
}

/**
 * What analytics observes: a try-on experience, which `TryOnExperience` is. The visits are kept
 * by the SDK core, which the experience has loaded; this module loads none of it.
 */
export interface AnalyticsSource {
  /** Observe the experience's facts, as the core reports them. Returns the unsubscribe. */
  subscribeFacts: (listener: (event: ExperienceEvent) => void) => () => void;
  /** Creates the core's analytics object, which keeps the visits and asks `host` for the rest. */
  createAnalyticsCore: (
    baseUrl: string,
    clientApiKey: string,
    host: AnalyticsHost,
  ) => TryOnAnalyticsCore;
}

/** The client API version this SDK speaks, sent as `X-Api-Version`. A test checks it against the contract. */
const clientApiVersion = "2026-11-05";

/**
 * Sends the try-on's analytics as visits. The SDK core keeps the events of one opening of the
 * widget in memory and sends them all, with the visit's random ID, when the widget closes and
 * whenever the page is hidden; this object holds it from the first experience it observes until
 * `dispose()`. Events outside a visit are sent alone. No shopper identity, cookie or browser
 * context is read or sent.
 */
export function createTryOnAnalytics(options: AnalyticsOptions): TryOnAnalytics {
  const baseUrl = options.baseUrl ?? "https://a.studio-vaai.com";
  const endpoint = `${baseUrl.replace(/\/$/u, "")}/events`;
  let core: TryOnAnalyticsCore | undefined;
  let disposed = false;

  function randomId(): string | undefined {
    try {
      return crypto.randomUUID();
    } catch {
      // Analytics is best effort, also without Web Crypto.
      return undefined;
    }
  }

  async function post(url: string, init: { headers: [string, string][]; body?: BodyInit }) {
    try {
      const fetchImpl = options.fetch ?? globalThis.fetch.bind(globalThis);
      await fetchImpl(url, {
        method: "POST",
        ...init,
        credentials: "omit",
        referrerPolicy: "no-referrer",
        keepalive: true,
      });
    } catch {
      // Analytics is best effort and is not retried.
    }
  }

  /**
   * What the core asks the page for. It holds nothing of this object, so freeing the core frees
   * it. `send` starts the request at once: it still leaves while the page is hidden or closing.
   */
  const host: AnalyticsHost = {
    nowMs: () => performance.now(),
    randomUuid: randomId,
    enabled: () => options.enabled(),
    send({ url, headers, body }: HttpRequest) {
      void post(url, {
        headers: headers.map(({ name, value }) => [name, value]),
        ...(body && { body }),
      });
    },
  };

  /**
   * Sends an event alone, without the core: the page then shows no widget. The collector checks
   * the event.
   */
  function sendAlone(name: string, data: Readonly<Record<string, string>>): void {
    const id = !disposed && options.enabled() ? randomId() : undefined;
    if (id !== undefined) {
      void post(endpoint, {
        headers: [
          ["Content-Type", "application/json"],
          ["X-Client-Api-Key", options.clientApiKey],
          ["X-Api-Version", clientApiVersion],
        ],
        body: JSON.stringify({ events: [{ id, name, data }] }),
      });
    }
  }

  /** A cart addition or an order: it joins the visit of its product while the core holds it. */
  function commerce(name: "cart-item-added" | "order-placed", event: CommerceAnalyticsEvent) {
    if (disposed) {
      return;
    }
    const { productId, foreignIds } = event;
    if (core !== undefined) {
      const items = new Map(Object.entries(foreignIds));
      if (name === "cart-item-added") {
        core.cartItemAdded(productId, items);
      } else {
        core.orderPlaced(productId, items);
      }
      return;
    }
    // A variant's size is its item on the `size` axis; our catalog sells lengths along `style`.
    const { size } = foreignIds;
    const length = foreignIds["length"] ?? foreignIds["style"];
    if (size !== undefined && size !== "") {
      sendAlone(name, { "product-id": productId, size, ...(length !== undefined && { length }) });
    }
  }

  function observe(source: AnalyticsSource): () => void {
    if (!disposed) {
      core ??= source.createAnalyticsCore(baseUrl, options.clientApiKey, host);
    }
    const unsubscribe = source.subscribeFacts((event) => {
      core?.experience(event);
    });
    const document = globalThis.document as Document | undefined;
    const hidden = () => {
      if (document?.visibilityState === "hidden") {
        core?.hidden();
      }
    };
    document?.addEventListener("visibilitychange", hidden);
    return () => {
      unsubscribe();
      document?.removeEventListener("visibilitychange", hidden);
    };
  }

  return {
    observe,
    entrypointImpression(productId, entry) {
      sendAlone("entrypoint-shown", { "product-id": productId, entry });
    },
    cartItemAdded(event) {
      commerce("cart-item-added", event);
    },
    orderPlaced(event) {
      commerce("order-placed", event);
    },
    experimentAssigned(enabled) {
      sendAlone("experiment-assigned", {
        experiment: "try-on-enabled",
        variant: enabled ? "enabled" : "disabled",
      });
    },
    dispose() {
      if (disposed) {
        return;
      }
      // The page or the widget goes away: the last chance to send the visit.
      disposed = true;
      if (core !== undefined) {
        core.end();
        core.uniffiDestroy();
        core = undefined;
      }
    },
  };
}

export interface TryOnAnalytics {
  /**
   * Records the visits of a try-on experience, such as the one `<sv-try-on-experience>` shows.
   * Returns the unsubscribe.
   */
  observe: (source: AnalyticsSource) => () => void;
  entrypointImpression: (productId: string, entry: string) => void;
  /**
   * The shop's cart confirmed the item. It joins the visit of its product while the page holds
   * it, and is sent alone otherwise.
   */
  cartItemAdded: (event: CommerceAnalyticsEvent) => void;
  /**
   * The shop confirmed the order, one call per ordered variant. It joins a visit as a cart
   * addition does.
   */
  orderPlaced: (event: CommerceAnalyticsEvent) => void;
  experimentAssigned: (enabled: boolean) => void;
  dispose: () => void;
}
