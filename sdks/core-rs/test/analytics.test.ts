import { readFile } from "node:fs/promises";
import { afterEach, beforeAll, describe, expect, it, vi } from "vitest";

import type { AnalyticsSource } from "../src/analytics/index.js";
import type { ExperienceEvent } from "../src/index.js";

import { createTryOnAnalytics } from "../src/analytics/index.js";
import {
  ExperienceFact,
  JourneyEvent,
  JourneyStep,
  TryOnAnalyticsCore,
  WaitedWork,
  WaitThreshold,
  initializeCore,
} from "../src/index.js";

interface Message {
  id?: string;
  age?: number;
  events: { id: string; name: string; at?: number; data?: Record<string, unknown> }[];
}

function collector() {
  const requests: Request[] = [];
  return {
    requests,
    fetch: async (input: RequestInfo | URL, init?: RequestInit) => {
      requests.push(new Request(input, init));
      return await Promise.resolve(new Response(null, { status: 204 }));
    },
    messages: async () =>
      await Promise.all(requests.map(async (request) => (await request.clone().json()) as Message)),
  };
}

const shirt = "00000000-0000-4000-8000-000000000101";

/** An experience as analytics sees it: its facts, and the core it creates the analytics from. */
function experience() {
  const listeners = new Set<(event: ExperienceEvent) => void>();
  const cores: TryOnAnalyticsCore[] = [];
  const source: AnalyticsSource = {
    subscribeFacts(listener) {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
    createAnalyticsCore(baseUrl, clientApiKey, host) {
      const core = new TryOnAnalyticsCore(baseUrl, clientApiKey, host);
      cores.push(core);
      return core;
    },
  };
  return {
    source,
    cores,
    listeners,
    emit(...facts: ExperienceFact[]) {
      for (const fact of facts) {
        for (const listener of listeners) {
          listener({ productId: shirt, step: JourneyStep.Intro, fact });
        }
      }
    },
  };
}

const opened = new ExperienceFact.Journey({ event: new JourneyEvent.Opened({ entry: {} }) });
const closed = new ExperienceFact.Journey({
  event: new JourneyEvent.Closed({ step: JourneyStep.Intro }),
});
const consent = new ExperienceFact.ConsentGranted();
const uuid = /^[\da-f]{8}-[\da-f]{4}-4[\da-f]{3}-[89ab][\da-f]{3}-[\da-f]{12}$/u;
const anyId: unknown = expect.stringMatching(uuid);

describe("analytics on the web", () => {
  beforeAll(async () => {
    await initializeCore(
      new Uint8Array(await readFile(new URL("../dist/studio_vaai_core.wasm", import.meta.url))),
    );
  });

  afterEach(() => {
    vi.unstubAllGlobals();
    vi.restoreAllMocks();
  });

  it("sends the core's visit as its request: keepalive, no credentials, no referrer", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "public-shop-key",
      baseUrl: "https://collector.example.test/",
      enabled: () => true,
      fetch: sent.fetch,
    });
    const widget = experience();
    analytics.observe(widget.source);
    widget.emit(opened, consent, closed);

    expect(sent.requests).toHaveLength(1);
    const [request] = sent.requests;
    expect(request?.method).toBe("POST");
    expect(request?.url).toBe("https://collector.example.test/events");
    expect(request?.credentials).toBe("omit");
    expect(request?.referrerPolicy).toBe("no-referrer");
    expect(request?.keepalive).toBe(true);
    expect(request?.headers.get("X-Client-Api-Key")).toBe("public-shop-key");
    expect(request?.headers.get("Content-Type")).toBe("application/json");
    const [message] = await sent.messages();
    expect(message?.id).toMatch(uuid);
    expect(message?.age).toBe(0);
    expect(message?.events.map(({ name, at }) => [name, at])).toEqual([
      ["view-opened", 0],
      ["consent-granted", 0],
      ["view-closed", 0],
    ]);
    analytics.dispose();
  });

  it("holds one core from the first experience it observes until dispose, which frees it", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    const first = experience();
    const second = experience();
    const stop = analytics.observe(first.source);
    first.emit(opened);
    stop();
    expect(first.listeners.size).toBe(0);
    // A new experience on the same page: the visit goes on in the same core.
    analytics.observe(second.source);
    second.emit(consent);
    expect([first.cores.length, second.cores.length]).toEqual([1, 0]);
    const [core] = first.cores;
    const destroyed = vi.spyOn(core, "uniffiDestroy");
    // The page goes away: the visit goes out, and the core is freed.
    analytics.dispose();
    expect(destroyed).toHaveBeenCalledOnce();
    second.emit(closed);
    analytics.cartItemAdded({ productId: shirt, foreignIds: { size: "M" } });
    const messages = await sent.messages();
    expect(messages.map(({ events }) => events.map(({ name }) => name))).toEqual([
      ["view-opened", "consent-granted"],
    ]);
  });

  it("sends the visit when the page is hidden, if it grew", () => {
    const page = Object.assign(new EventTarget(), { visibilityState: "visible" });
    vi.stubGlobal("document", page);
    const hide = () => {
      page.visibilityState = "hidden";
      page.dispatchEvent(new Event("visibilitychange"));
      page.visibilityState = "visible";
    };
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    const widget = experience();
    const stop = analytics.observe(widget.source);
    widget.emit(opened);
    hide();
    // Nothing new: nothing sent.
    hide();
    stop();
    hide();
    expect(sent.requests).toHaveLength(1);
    analytics.dispose();
  });

  it("sends a job's long wait alone, outside the visit, from the fact", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    const widget = experience();
    const stop = analytics.observe(widget.source);
    widget.emit(
      opened,
      new ExperienceFact.OperationWaited({
        work: WaitedWork.TryOn,
        threshold: WaitThreshold.Deadline,
      }),
    );
    stop();
    await expect(sent.messages()).resolves.toEqual([
      {
        events: [
          { id: anyId, name: "operation-timing", data: { work: "try-on", threshold: "deadline" } },
        ],
      },
    ]);
    analytics.dispose();
  });

  it("joins a cart item to the visit of its product while the core holds it", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    const widget = experience();
    analytics.observe(widget.source);
    widget.emit(opened, closed);
    analytics.cartItemAdded({ productId: shirt, foreignIds: { size: "M", colorway: "blue" } });
    analytics.orderPlaced({ productId: "trousers-1", foreignIds: { size: "32", style: "L34" } });
    const messages = await sent.messages();
    expect(
      messages.map(({ id, events }) => [id !== undefined, events.map(({ name }) => name)]),
    ).toEqual([
      [true, ["view-opened", "view-closed"]],
      [true, ["view-opened", "view-closed", "cart-item-added"]],
      [false, ["order-placed"]],
    ]);
    expect(messages[1]?.events[2]?.data).toEqual({ "product-id": shirt, size: "M" });
    expect(messages[2]?.events[0]?.data).toEqual({
      "product-id": "trousers-1",
      size: "32",
      length: "L34",
    });
    analytics.dispose();
  });

  it("sends events alone without an experience, but no cart item or order without a size", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    analytics.entrypointImpression("shirt-1", "product-page");
    analytics.experimentAssigned(false);
    analytics.cartItemAdded({ productId: "shirt-1", foreignIds: { size: "M", length: "L32" } });
    analytics.orderPlaced({ productId: "shirt-1", foreignIds: { colorway: "blue" } });
    analytics.orderPlaced({ productId: "shirt-1", foreignIds: { size: "" } });
    const messages = await sent.messages();
    expect(messages).toEqual([
      {
        events: [
          {
            id: anyId,
            name: "entrypoint-shown",
            data: { "product-id": "shirt-1", entry: "product-page" },
          },
        ],
      },
      {
        events: [
          {
            id: anyId,
            name: "experiment-assigned",
            data: { experiment: "try-on-enabled", variant: "disabled" },
          },
        ],
      },
      {
        events: [
          {
            id: anyId,
            name: "cart-item-added",
            data: { "product-id": "shirt-1", size: "M", length: "L32" },
          },
        ],
      },
    ]);
    expect(sent.requests.map((request) => request.keepalive)).toEqual([true, true, true]);
  });

  it("sends nothing while the shop has analytics off, and nothing after dispose", async () => {
    let enabled = false;
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => enabled,
      fetch: sent.fetch,
    });
    const widget = experience();
    analytics.observe(widget.source);
    widget.emit(opened, consent);
    analytics.experimentAssigned(true);
    analytics.cartItemAdded({ productId: shirt, foreignIds: { size: "M" } });
    enabled = true;
    widget.emit(closed);
    widget.emit(opened);
    analytics.dispose();
    widget.emit(closed);
    analytics.experimentAssigned(true);
    analytics.entrypointImpression("shirt-1", "product-page");
    const messages = await sent.messages();
    expect(messages.map(({ events }) => events.map(({ name }) => name))).toEqual([["view-opened"]]);
  });

  it("sends the client API version of the contract", async () => {
    const sent = collector();
    const analytics = createTryOnAnalytics({
      clientApiKey: "key",
      enabled: () => true,
      fetch: sent.fetch,
    });
    analytics.experimentAssigned(true);
    const widget = experience();
    analytics.observe(widget.source);
    widget.emit(opened, closed);
    const contract = await readFile(
      new URL("../../api/generated/client.yaml", import.meta.url),
      "utf8",
    );
    const version = /^ {2}version: '([\d-]+)'$/mu.exec(contract)?.[1];
    expect(version).toMatch(/^\d{4}-\d{2}-\d{2}$/u);
    expect(sent.requests.map((request) => request.headers.get("X-Api-Version"))).toEqual([
      version,
      version,
    ]);
    analytics.dispose();
  });
});
