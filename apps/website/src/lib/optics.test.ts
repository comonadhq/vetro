import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import React, { act } from "react";
import { createRoot } from "react-dom/client";
import { renderToStaticMarkup } from "react-dom/server";

import { ApprovalSeamStrip } from "@/components/home/approval-seam-strip";
import { DownloadGlassMark } from "@/components/home/download-glass-mark";
import { HeroDuoStage } from "@/components/home/hero-duo-stage";
import { HeroOpticalSlabs } from "@/components/home/hero-optical-slabs";
import {
  HERO_MOTION_PAUSED_STORAGE_KEY,
  HeroSceneProvider,
  useHeroSceneController,
  type HeroSceneController,
} from "@/components/home/hero-scene-provider";
import { canvasCoordinator } from "@/lib/canvas-coordinator";
import { clampedBackingSize, resolveOpticalTier, VETRO_MARK_PATHS, VETRO_OPTICS } from "@/lib/optics/constants";

// Minimal in-memory DOM harness for mounted React 19 interaction & lifecycle regression tests
type Listener = (event: unknown) => void;

class FakeNode {
  readonly nodeType: number;
  parentNode: FakeElement | null = null;
  readonly childNodes: FakeNode[] = [];
  ownerDocument: FakeDocument;
  private _nodeValue = "";

  constructor(nodeType: number, ownerDocument: FakeDocument) {
    this.nodeType = nodeType;
    this.ownerDocument = ownerDocument;
  }

  get nodeValue(): string {
    return this._nodeValue;
  }
  set nodeValue(v: string) {
    this._nodeValue = String(v);
  }
  get firstChild(): FakeNode | null {
    return this.childNodes[0] ?? null;
  }
  get lastChild(): FakeNode | null {
    return this.childNodes[this.childNodes.length - 1] ?? null;
  }
  get nextSibling(): FakeNode | null {
    if (!this.parentNode) return null;
    const idx = this.parentNode.childNodes.indexOf(this);
    return idx >= 0 ? (this.parentNode.childNodes[idx + 1] ?? null) : null;
  }
  get previousSibling(): FakeNode | null {
    if (!this.parentNode) return null;
    const idx = this.parentNode.childNodes.indexOf(this);
    return idx > 0 ? (this.parentNode.childNodes[idx - 1] ?? null) : null;
  }
  get textContent(): string {
    if (this.nodeType === 3) return this._nodeValue;
    return this.childNodes.map((c) => c.textContent).join("");
  }
  set textContent(v: string) {
    if (this.nodeType === 3) {
      this._nodeValue = String(v);
      return;
    }
    this.childNodes.length = 0;
    if (v) {
      const txt = new FakeNode(3, this.ownerDocument);
      txt.nodeValue = String(v);
      txt.parentNode = this as unknown as FakeElement;
      this.childNodes.push(txt);
    }
  }
}

class FakeElement extends FakeNode {
  readonly tagName: string;
  readonly nodeName: string;
  readonly namespaceURI: string;
  readonly attributes = new Map<string, string>();
  readonly style: Record<string, string> = {
    setProperty: ((k: string, v: string) => {
      this.style[k] = v;
    }) as unknown as string,
    removeProperty: ((k: string) => {
      delete this.style[k];
    }) as unknown as string,
  };
  readonly listeners = new Map<string, Set<Listener>>();
  readonly classList = {
    contains: () => false,
    add: () => undefined,
    remove: () => undefined,
  };
  width = 300;
  height = 150;
  setPosture?: (name: string, options?: { duration?: number }) => Promise<boolean>;
  setPose?: (values: { fold?: number; yaw?: number; pitch?: number; roll?: number }) => void;
  state?: { fold: number; yaw: number; pitch: number; roll: number; posture: string };

  constructor(tag: string, ownerDocument: FakeDocument, ns = "http://www.w3.org/1999/xhtml") {
    super(1, ownerDocument);
    this.tagName = ns === "http://www.w3.org/1999/xhtml" ? tag.toUpperCase() : tag;
    this.nodeName = this.tagName;
    this.namespaceURI = ns;
  }

  get className(): string {
    return this.attributes.get("class") ?? "";
  }
  set className(v: string) {
    this.attributes.set("class", String(v));
  }
  get id(): string {
    return this.attributes.get("id") ?? "";
  }
  set id(v: string) {
    this.attributes.set("id", String(v));
  }

  appendChild<T extends FakeNode>(child: T): T {
    if (child.parentNode) child.parentNode.removeChild(child);
    child.parentNode = this;
    this.childNodes.push(child);
    return child;
  }
  insertBefore<T extends FakeNode>(child: T, ref: FakeNode | null): T {
    if (child.parentNode) child.parentNode.removeChild(child);
    child.parentNode = this;
    if (!ref) {
      this.childNodes.push(child);
      return child;
    }
    const idx = this.childNodes.indexOf(ref);
    if (idx < 0) this.childNodes.push(child);
    else this.childNodes.splice(idx, 0, child);
    return child;
  }
  removeChild<T extends FakeNode>(child: T): T {
    const idx = this.childNodes.indexOf(child);
    if (idx >= 0) this.childNodes.splice(idx, 1);
    child.parentNode = null;
    return child;
  }
  setAttribute(name: string, value: string): void {
    this.attributes.set(name, String(value));
  }
  setAttributeNS(_ns: string | null, name: string, value: string): void {
    this.attributes.set(name, String(value));
  }
  getAttribute(name: string): string | null {
    return this.attributes.get(name) ?? null;
  }
  hasAttribute(name: string): boolean {
    return this.attributes.has(name);
  }
  removeAttribute(name: string): void {
    this.attributes.delete(name);
  }
  addEventListener(type: string, fn: Listener): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(fn);
  }
  removeEventListener(type: string, fn: Listener): void {
    this.listeners.get(type)?.delete(fn);
  }
  dispatchEvent(event: {
    type: string;
    bubbles?: boolean;
    target?: unknown;
    currentTarget?: unknown;
    defaultPrevented?: boolean;
    preventDefault?: () => void;
    stopPropagation?: () => void;
  }): boolean {
    let stopped = false;
    const ev = {
      ...event,
      target: event.target ?? this,
      defaultPrevented: false,
      preventDefault() {
        ev.defaultPrevented = true;
      },
      stopPropagation() {
        stopped = true;
      },
    };
    let cur: FakeElement | null = this;
    while (cur) {
      ev.currentTarget = cur;
      const set = cur.listeners.get(event.type);
      if (set) {
        for (const fn of [...set]) fn(ev);
      }
      if (!event.bubbles || stopped) break;
      cur = cur.parentNode;
    }
    return !ev.defaultPrevented;
  }
  click(): void {
    this.dispatchEvent({ type: "click", bubbles: true });
  }
  getBoundingClientRect() {
    return { top: 0, left: 0, width: 1440, height: 960, bottom: 960, right: 1440 };
  }
  getContext(kind: string) {
    if (kind !== "2d") return null;
    return this.ownerDocument.create2DContext();
  }
  findAll(predicate: (el: FakeElement) => boolean, acc: FakeElement[] = []): FakeElement[] {
    if (predicate(this)) acc.push(this);
    for (const child of this.childNodes) {
      if (child instanceof FakeElement) child.findAll(predicate, acc);
    }
    return acc;
  }
}

class FakeDocument {
  readonly nodeType = 9;
  readonly defaultView: Record<string, unknown>;
  readonly documentElement: FakeElement;
  readonly head: FakeElement;
  readonly body: FakeElement;
  hidden = false;
  paintCalls = 0;
  readonly listeners = new Map<string, Set<Listener>>();

  constructor(win: Record<string, unknown>) {
    this.defaultView = win;
    this.documentElement = new FakeElement("html", this);
    this.head = new FakeElement("head", this);
    this.body = new FakeElement("body", this);
    this.documentElement.appendChild(this.head);
    this.documentElement.appendChild(this.body);
  }
  createElement(tag: string): FakeElement {
    return new FakeElement(tag, this);
  }
  createElementNS(ns: string, tag: string): FakeElement {
    return new FakeElement(tag, this, ns);
  }
  createTextNode(text: string): FakeNode {
    const node = new FakeNode(3, this);
    node.nodeValue = text;
    return node;
  }
  createComment(text: string): FakeNode {
    const node = new FakeNode(8, this);
    node.nodeValue = text;
    return node;
  }
  addEventListener(type: string, fn: Listener): void {
    let set = this.listeners.get(type);
    if (!set) {
      set = new Set();
      this.listeners.set(type, set);
    }
    set.add(fn);
  }
  removeEventListener(type: string, fn: Listener): void {
    this.listeners.get(type)?.delete(fn);
  }
  create2DContext() {
    const grad = { addColorStop: () => undefined };
    const doc = this;
    return {
      globalAlpha: 1,
      fillStyle: "",
      strokeStyle: "",
      lineWidth: 1,
      lineCap: "butt",
      shadowColor: "",
      shadowBlur: 0,
      shadowOffsetX: 0,
      shadowOffsetY: 0,
      setTransform: () => undefined,
      clearRect: () => {
        doc.paintCalls += 1;
      },
      save: () => undefined,
      restore: () => undefined,
      scale: () => undefined,
      translate: () => undefined,
      rotate: () => undefined,
      beginPath: () => undefined,
      closePath: () => undefined,
      moveTo: () => undefined,
      lineTo: () => undefined,
      quadraticCurveTo: () => undefined,
      arc: () => undefined,
      ellipse: () => undefined,
      roundRect: () => undefined,
      rect: () => undefined,
      fill: () => undefined,
      stroke: () => undefined,
      clip: () => undefined,
      fillRect: () => undefined,
      createPattern: () => ({}),
      createImageData: (w: number, h: number) => ({ width: w, height: h, data: new Uint8ClampedArray(w * h * 4) }),
      putImageData: () => undefined,
      createLinearGradient: () => grad,
      createRadialGradient: () => grad,
    };
  }
}

let sharedReducedMotionMatches = false;
const sharedRmListeners = new Set<(event: { matches: boolean }) => void>();
const sharedReducedMotionMql = {
  get matches() {
    return sharedReducedMotionMatches;
  },
  addEventListener(_t: string, cb: (event: { matches: boolean }) => void) {
    sharedRmListeners.add(cb);
  },
  removeEventListener(_t: string, cb: (event: { matches: boolean }) => void) {
    sharedRmListeners.delete(cb);
  },
};

function notifyReducedMotion(matches: boolean) {
  sharedReducedMotionMatches = matches;
  for (const cb of [...sharedRmListeners]) cb({ matches });
}

async function withMountedDom(
  fn: (env: {
    doc: FakeDocument;
    rootEl: FakeElement;
    pendingRafs: Map<number, FrameRequestCallback>;
    storage: Map<string, string>;
    setNow: (ms: number) => void;
    flushRaf: (stepMs: number) => void;
    triggerIntersection: (share: number) => void;
    triggerResize: () => void;
    triggerThemeChange: () => void;
    setReducedMotion: (matches: boolean) => void;
    setScrollY: (y: number) => void;
    winListeners: Map<string, Set<Listener>>;
  }) => Promise<void>,
) {
  const g = globalThis as Record<string, unknown>;
  const savedKeys = [
    "window",
    "document",
    "HTMLElement",
    "HTMLIFrameElement",
    "Element",
    "Node",
    "Path2D",
    "CustomEvent",
    "customElements",
    "IntersectionObserver",
    "MutationObserver",
    "ResizeObserver",
    "requestAnimationFrame",
    "cancelAnimationFrame",
    "IS_REACT_ACT_ENVIRONMENT",
  ] as const;
  const saved = new Map<string, unknown>();
  for (const key of savedKeys) saved.set(key, g[key]);
  const savedPerfNow = performance.now.bind(performance);

  let nowMs = 1000;
  notifyReducedMotion(false);
  const winListeners = new Map<string, Set<Listener>>();
  const pendingRafs = new Map<number, FrameRequestCallback>();
  let nextRafId = 1;
  const ioCallbacks: Array<(entries: Array<Partial<IntersectionObserverEntry>>) => void> = [];
  const roCallbacks: Array<() => void> = [];
  const moCallbacks: Array<() => void> = [];
  const storage = new Map<string, string>();
  const fakeLocalStorage = {
    getItem: (k: string) => storage.get(k) ?? null,
    setItem: (k: string, v: string) => {
      storage.set(k, String(v));
    },
    removeItem: (k: string) => {
      storage.delete(k);
    },
  };

  const win: Record<string, unknown> = {
    innerWidth: 1440,
    innerHeight: 960,
    devicePixelRatio: 1,
    scrollY: 0,
    localStorage: fakeLocalStorage,
    location: { href: "https://vetro.comonad.co.uk/" },
    setTimeout: globalThis.setTimeout.bind(globalThis),
    clearTimeout: globalThis.clearTimeout.bind(globalThis),
    addEventListener(type: string, listener: Listener) {
      let set = winListeners.get(type);
      if (!set) {
        set = new Set();
        winListeners.set(type, set);
      }
      set.add(listener);
    },
    removeEventListener(type: string, listener: Listener) {
      winListeners.get(type)?.delete(listener);
    },
    matchMedia(query: string) {
      if (query.includes("prefers-reduced-motion")) {
        return sharedReducedMotionMql;
      }
      return {
        matches: true,
        addEventListener: () => undefined,
        removeEventListener: () => undefined,
      };
    },
  };

  const doc = new FakeDocument(win);
  win.document = doc;
  const rootEl = doc.createElement("div");
  doc.body.appendChild(rootEl);

  const raf = (cb: FrameRequestCallback) => {
    const id = nextRafId++;
    pendingRafs.set(id, cb);
    return id;
  };
  const caf = (id: number) => {
    pendingRafs.delete(id);
  };
  class FakeIFrame extends FakeElement {}
  const fakeCustomElements = {
    get: () => undefined,
    define: () => undefined,
  };
  class FakeCustomEvent {
    constructor(
      public readonly type: string,
      public readonly init?: { detail?: unknown },
    ) {}
  }

  win.HTMLElement = FakeElement;
  win.HTMLIFrameElement = FakeIFrame;
  win.Element = FakeElement;
  win.Node = FakeNode;
  win.CustomEvent = FakeCustomEvent;
  win.customElements = fakeCustomElements;
  win.requestAnimationFrame = raf;
  win.cancelAnimationFrame = caf;

  g.window = win;
  g.document = doc;
  g.HTMLElement = FakeElement;
  g.HTMLIFrameElement = FakeIFrame;
  g.Element = FakeElement;
  g.Node = FakeNode;
  g.Path2D = class FakePath2D {
    constructor(public readonly d?: string) {}
  };
  g.CustomEvent = FakeCustomEvent;
  g.customElements = fakeCustomElements;
  g.IntersectionObserver = class FakeIO {
    constructor(cb: (entries: Array<Partial<IntersectionObserverEntry>>) => void) {
      ioCallbacks.push(cb);
    }
    observe() {}
    disconnect() {}
  };
  g.MutationObserver = class FakeMO {
    constructor(cb: () => void) {
      moCallbacks.push(cb);
    }
    observe() {}
    disconnect() {}
  };
  g.ResizeObserver = class FakeRO {
    constructor(cb: () => void) {
      roCallbacks.push(cb);
    }
    observe() {}
    disconnect() {}
  };
  g.requestAnimationFrame = raf;
  g.cancelAnimationFrame = caf;
  g.IS_REACT_ACT_ENVIRONMENT = true;
  performance.now = () => nowMs;

  try {
    await fn({
      doc,
      rootEl,
      pendingRafs,
      storage,
      setNow(ms) {
        nowMs = ms;
      },
      flushRaf(stepMs) {
        nowMs += stepMs;
        const batch = [...pendingRafs.entries()];
        pendingRafs.clear();
        for (const [, cb] of batch) cb(nowMs);
      },
      triggerIntersection(share) {
        const h = Math.round(960 * share);
        const entry: Partial<IntersectionObserverEntry> = {
          isIntersecting: share > 0,
          intersectionRatio: share,
          intersectionRect: { width: 1440, height: h } as DOMRectReadOnly,
        };
        for (const cb of ioCallbacks) cb([entry]);
      },
      triggerResize() {
        for (const cb of [...roCallbacks]) cb();
      },
      triggerThemeChange() {
        for (const cb of [...moCallbacks]) cb();
      },
      setReducedMotion(matches) {
        notifyReducedMotion(matches);
      },
      setScrollY(y) {
        win.scrollY = y;
        const set = winListeners.get("scroll");
        if (set) {
          for (const cb of [...set]) cb({});
        }
      },
      winListeners,
    });
  } finally {
    notifyReducedMotion(false);
    performance.now = savedPerfNow;
    for (const key of savedKeys) {
      const prev = saved.get(key);
      if (prev === undefined) delete g[key];
      else g[key] = prev;
    }
  }
}

test("Vetro optical geometry stays pinned to master SVG and Snell's law constants", () => {
  const svg = readFileSync(join("..", "..", "docs", "assets", "vetro-mark.svg"), "utf8");
  const pathMatch = /d="([^"]+)"/.exec(svg);
  assert.ok(pathMatch?.[1], "docs/assets/vetro-mark.svg must contain a path");
  assert.equal(`${VETRO_MARK_PATHS.macPane}${VETRO_MARK_PATHS.clientPane}`, pathMatch[1]);

  // Verify Snell's law lateral displacement at 25.9 deg for n = 1.47
  const theta = VETRO_OPTICS.leanRad;
  const rGreen = Math.asin(Math.sin(theta) / VETRO_OPTICS.ior.green);
  const shiftGreen = Math.sin(theta - rGreen) / Math.cos(rGreen);
  assert.ok(Math.abs(shiftGreen - VETRO_OPTICS.refractionShift.green) < 1e-4);

  // Verify Fresnel F0 at n = 1.47
  const f0 = ((VETRO_OPTICS.ior.green - 1) / (VETRO_OPTICS.ior.green + 1)) ** 2;
  assert.ok(Math.abs(f0 - VETRO_OPTICS.fresnelF0) < 5e-4);

  // Verify ADR 0020 32-byte approval grain count
  assert.equal(VETRO_OPTICS.approvalGrainCount, 32);

  // O6: GLASS_MARK_WGSL delegates silhouette masking solely to the pinned master SVG <clipPath>
  const vgpuSource = readFileSync("src/lib/optics/vgpu-engine.ts", "utf8");
  assert.doesNotMatch(vgpuSource, /sdConvexQuad|sdLeftMarkPane|sdRightMarkPane/);
  assert.match(vgpuSource, /seamCenterX/);
  // Settled point (334, 368) inside clientPane lies strictly on the right-pane side of the seam split
  const seamAt368 = 204.5 + 0.48526 * (368 - 143.6);
  assert.ok(334 >= seamAt368, `Expected x=334 >= seamCenterX(368)=${seamAt368}`);

  // Verify strict low < high on every literal WGSL smoothstep(a, b, ...) call
  for (const match of vgpuSource.matchAll(/smoothstep\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,/g)) {
    const lo = Number(match[1]);
    const hi = Number(match[2]);
    assert.ok(lo < hi, `WGSL smoothstep requires low < high, got smoothstep(${lo}, ${hi}, ...)`);
  }
});

test("clampedBackingSize enforces DPR <= 2 and decorative pixel budget <= 1.5M", () => {
  const normal = clampedBackingSize(400, 200, 3);
  assert.equal(normal.scale, 2);
  assert.equal(normal.width, 800);
  assert.equal(normal.height, 400);

  const huge = clampedBackingSize(2560, 1440, 2);
  assert.ok(huge.width * huge.height <= VETRO_OPTICS.maxDecorativePixels + 5000);
  assert.ok(huge.scale < 2);
});

test("optical components server-render permanent static stills with zero eager video", () => {
  const heroSlabs = renderToStaticMarkup(React.createElement(HeroOpticalSlabs));
  assert.match(heroSlabs, /<svg/);
  assert.match(heroSlabs, /rotate\(-25\.9\)/);
  assert.match(heroSlabs, /rotate\(25\.9\)/);
  assert.doesNotMatch(heroSlabs, /<video/);

  const downloadMark = renderToStaticMarkup(React.createElement(DownloadGlassMark));
  assert.match(downloadMark, /<svg/);
  assert.ok(downloadMark.includes(VETRO_MARK_PATHS.macPane));
  assert.ok(downloadMark.includes(VETRO_MARK_PATHS.clientPane));

  const seamPending = renderToStaticMarkup(
    React.createElement(ApprovalSeamStrip, { state: "pending", readEnd: false, scrollPct: 0 }),
  );
  assert.match(seamPending, /32 random bytes/);
  assert.match(seamPending, /32-byte nonce · waiting/);

  const seamApproved = renderToStaticMarkup(
    React.createElement(ApprovalSeamStrip, { state: "approved", readEnd: true, scrollPct: 100 }),
  );
  assert.match(seamApproved, /32 bytes returned/);

  const seamDenied = renderToStaticMarkup(
    React.createElement(ApprovalSeamStrip, { state: "denied", readEnd: false, scrollPct: 0 }),
  );
  assert.match(seamDenied, /32 bytes returned · denied/);

  const seamLapsed = renderToStaticMarkup(
    React.createElement(ApprovalSeamStrip, { state: "lapsed", readEnd: false, scrollPct: 0 }),
  );
  assert.match(seamLapsed, /0 bytes returned · expired/);

  // Live reduced-motion preference transition forces static SVG fallback immediately (O3)
  assert.equal(resolveOpticalTier(false, "webgpu"), "webgpu");
  assert.equal(resolveOpticalTier(false, "canvas2d"), "canvas2d");
  assert.equal(resolveOpticalTier(true, "webgpu"), "static");
  assert.equal(resolveOpticalTier(true, "canvas2d"), "static");
});

test("HeroOpticalSlabs and DownloadGlassMark gate painting on coordinator ownership and stop scheduling frames after settle [control:optics-o2]", async () => {
  await withMountedDom(async ({ doc, rootEl, pendingRafs, flushRaf, triggerIntersection }) => {
    // Another interactive canvas holds priority ownership first
    canvasCoordinator.reportVisibility("other-interactive", 0.9, { interactive: true, viewportShare: 0.9 });

    const root = createRoot(rootEl as unknown as Element);
    try {
      await act(async () => {
        root.render(
          React.createElement(
            React.Fragment,
            null,
            React.createElement(HeroOpticalSlabs),
            React.createElement(DownloadGlassMark),
          ),
        );
      });
      await act(async () => {
        await new Promise((r) => setTimeout(r, 170));
      });

      await act(async () => {
        triggerIntersection(0.6);
      });

      // Neither surface may paint or schedule frames while another canvas owns playback
      assert.equal(doc.paintCalls, 0, "Surfaces must not paint without coordinator ownership");
      assert.equal(pendingRafs.size, 0, "Surfaces must not schedule RAF without coordinator ownership");

      // Release other-interactive; optical surfaces take turns and settle cleanly to 0 pending frames
      await act(async () => {
        canvasCoordinator.remove("other-interactive");
      });
      assert.ok(pendingRafs.size > 0, "Owner surface should schedule settle frames once it acquires ownership");

      await act(async () => {
        for (let i = 0; i < 60 && pendingRafs.size > 0; i += 1) {
          flushRaf(120);
        }
      });

      const settledPaints = doc.paintCalls;
      assert.ok(settledPaints > 0, "Surfaces must paint while settling");
      assert.equal(pendingRafs.size, 0, "Settled surfaces must stop scheduling requestAnimationFrame");
      assert.equal(canvasCoordinator.activeId(), null, "Settled surfaces must release coordinator ownership");

      // Verify staying idle triggers zero additional frames
      await act(async () => {
        await new Promise((r) => setTimeout(r, 50));
      });
      assert.equal(doc.paintCalls, settledPaints, "Idle settled surfaces must not restart or paint again");
      assert.equal(pendingRafs.size, 0);
    } finally {
      canvasCoordinator.remove("other-interactive");
      await act(async () => {
        root.unmount();
      });
    }
  });
});

test("HeroDuoStage synchronizes tour-to-preset transitions, tap-action, fallback a11y, and reduced motion [control:duo-d1-d4]", async () => {
  await withMountedDom(async ({ rootEl, flushRaf, setReducedMotion, setScrollY }) => {
    const root = createRoot(rootEl as unknown as Element);
    const postureCalls: Array<{ name: string; duration?: number }> = [];
    const poseCalls: Array<{ fold?: number }> = [];

    const attachSpies = () => {
      const duo = rootEl.findAll((el) => el.tagName === "UNFOLD-DEVICE")[0];
      if (!duo) return null;
      duo.setPosture = async (name, options) => {
        postureCalls.push({ name, duration: options?.duration });
        return true;
      };
      duo.setPose = (values) => {
        poseCalls.push(values);
      };
      return duo;
    };

    try {
      await act(async () => {
        root.render(React.createElement(HeroDuoStage));
      });
      await act(async () => {
        await new Promise((r) => setTimeout(r, 60));
      });

      const initialDuo = attachSpies();
      assert.ok(initialDuo, "<unfold-device> must mount once ready");
      // D3: uses tap-action="none" rather than click="none" (React 19 HTMLElement.click collision)
      assert.equal(initialDuo.getAttribute("tap-action"), "none");
      assert.equal(initialDuo.getAttribute("click"), null);

      // D4: SSR fallback becomes aria-hidden once 3D Duo mounts and carries approval alt copy
      const fallbackImg = rootEl.findAll((el) => el.tagName === "IMG")[0];
      assert.ok(fallbackImg);
      assert.match(fallbackImg.getAttribute("alt") ?? "", /approval request from Mac mini/i);
      assert.doesNotMatch(fallbackImg.getAttribute("alt") ?? "", /19-second|clips/i);
      const hiddenFallback = rootEl.findAll(
        (el) => el.getAttribute("aria-hidden") === "true" && el.findAll((c) => c.tagName === "IMG").length > 0,
      );
      assert.ok(hiddenFallback.length > 0, "SSR fallback must be hidden from assistive tech once duoReady");

      // D1: pointerdown without rotate-start must NOT disable scroll unfolding
      await act(async () => {
        initialDuo.dispatchEvent({ type: "pointerdown", bubbles: true });
        setScrollY(210);
        flushRaf(16);
      });
      const statusEl = () => rootEl.findAll((el) => el.getAttribute("role") === "status")[0];
      assert.match(statusEl()?.textContent ?? "", /Half-open/);

      // D2: toggling reduced motion resets both device pose and visible status text
      await act(async () => {
        setReducedMotion(true);
      });
      assert.match(statusEl()?.textContent ?? "", /Closed cover/);
      assert.equal(poseCalls[poseCalls.length - 1]?.fold, 0);

      // D2: dragging after scroll + reduced motion keeps the closed status and does not invoke setPosture
      postureCalls.length = 0;
      await act(async () => {
        initialDuo.dispatchEvent({ type: "rotate-start", bubbles: true });
      });
      assert.match(statusEl()?.textContent ?? "", /Closed cover/);
      assert.equal(initialDuo.getAttribute("posture"), "closed");
      assert.equal(postureCalls.length, 0, "Confirmed rotation drag must not override live drag via setPosture");

      await act(async () => {
        setReducedMotion(false);
      });

      // D2: Watch 19s tour -> select Laptop pose while in tour -> remounts Duo and syncs "laptop"
      const findButton = (label: string) =>
        rootEl.findAll((el) => el.tagName === "BUTTON" && el.textContent.includes(label))[0];

      await act(async () => {
        findButton("Watch 19s tour")?.click();
      });
      assert.equal(rootEl.findAll((el) => el.tagName === "UNFOLD-DEVICE").length, 0);

      await act(async () => {
        findButton("Laptop pose")?.click();
      });
      const remountedLaptop = attachSpies();
      assert.ok(remountedLaptop, "Selecting a preset during tour must remount <unfold-device>");
      assert.equal(remountedLaptop.getAttribute("posture"), "laptop");

      // Switch to Open screen -> Watch 19s tour -> Back to 3D Duo keeps Open screen posture synchronized
      postureCalls.length = 0;
      await act(async () => {
        findButton("Open screen")?.click();
      });
      assert.equal(postureCalls[postureCalls.length - 1]?.name, "landscape");

      await act(async () => {
        findButton("Watch 19s tour")?.click();
      });
      await act(async () => {
        findButton("Back to 3D Duo")?.click();
      });
      const returnedDuo = rootEl.findAll((el) => el.tagName === "UNFOLD-DEVICE")[0];
      assert.ok(returnedDuo);
      assert.equal(returnedDuo.getAttribute("posture"), "landscape");
      assert.match(statusEl()?.textContent ?? "", /Unfolded/);
    } finally {
      await act(async () => {
        root.unmount();
      });
    }
  });
});

test("HeroSceneProvider preserves scroll velocity and posture on drag handoff, repaints frozen frame on pause+resize/theme, and persists pause across remount [control:hero-s2-s3-s5]", async () => {
  await withMountedDom(async ({ doc, rootEl, pendingRafs, storage, flushRaf, triggerIntersection, triggerResize, triggerThemeChange, setReducedMotion, setScrollY }) => {
    let capturedController: HeroSceneController | null = null;
    function Harness() {
      capturedController = useHeroSceneController();
      return React.createElement(
        React.Fragment,
        null,
        React.createElement(HeroOpticalSlabs),
        React.createElement(HeroDuoStage),
      );
    }

    const root = createRoot(rootEl as unknown as Element);
    try {
      await act(async () => {
        root.render(React.createElement(HeroSceneProvider, null, React.createElement(Harness)));
      });
      await act(async () => {
        await new Promise((r) => setTimeout(r, 85));
      });

      assert.ok(capturedController, "HeroSceneController must be mounted");
      const ctrl = capturedController as HeroSceneController;

      // S2: mock setPose synchronously emitting `change` while leaving el.state.posture at stale "closed"
      const duo = rootEl.findAll((el) => el.tagName === "UNFOLD-DEVICE")[0];
      assert.ok(duo);
      let wakePoseCount = 0;
      const unsubWake = ctrl.subscribeWake((reason) => {
        if (reason === "pose") wakePoseCount += 1;
      });

      duo.state = { fold: 0, yaw: -18, pitch: 7, roll: 0, posture: "closed" };
      duo.setPose = (values) => {
        duo.state = {
          fold: values.fold ?? duo.state?.fold ?? 0,
          yaw: values.yaw ?? duo.state?.yaw ?? -18,
          pitch: values.pitch ?? duo.state?.pitch ?? 7,
          roll: values.roll ?? duo.state?.roll ?? 0,
          posture: "closed",
        };
        duo.dispatchEvent({ type: "change" });
      };

      // First scroll establishes baseline timestamp, second scroll steps fold upward
      await act(async () => {
        setScrollY(60);
        flushRaf(16);
      });
      wakePoseCount = 0;
      await act(async () => {
        setScrollY(210);
        flushRaf(16);
      });
      assert.equal(wakePoseCount, 1, "Scroll sample must publish strictly once without zeroing velocity");
      assert.ok(ctrl.pose.foldVelocity > 0, `Expected positive foldVelocity on scroll unfold, got ${ctrl.pose.foldVelocity}`);
      assert.equal(ctrl.pose.posture, "landscape-ajar", "Scroll posture must be landscape-ajar");

      // Dragging after scrolling must retain scroll-derived posture even when vendor state.posture is "closed"
      await act(async () => {
        duo.dispatchEvent({ type: "rotate-start" });
        duo.state = { fold: 120, yaw: 14, pitch: 6, roll: 0, posture: "closed" };
        duo.dispatchEvent({ type: "change" });
      });
      assert.equal(ctrl.pose.posture, "landscape-ajar", "Drag handoff after scroll must preserve scroll posture");
      unsubWake();

      // S3: paint canvas once, pause optical motion, then resize & toggle theme -> must repaint frozen frame with 0 pending RAFs
      await act(async () => {
        triggerIntersection(0.9);
        flushRaf(16);
      });
      assert.ok(doc.paintCalls > 0, "Hero canvas must paint once owned");

      const pauseBtn = rootEl.findAll((el) => el.tagName === "BUTTON" && /optical motion/i.test(el.getAttribute("aria-label") ?? ""))[0];
      assert.ok(pauseBtn, "Pause optical motion button must be rendered");

      await act(async () => {
        pauseBtn.click();
      });
      assert.equal(storage.get(HERO_MOTION_PAUSED_STORAGE_KEY), "1", "Pause preference must persist to localStorage");
      assert.equal(pendingRafs.size, 0, "Pausing must cancel any pending animation frames");

      const paintsAfterPause = doc.paintCalls;
      await act(async () => {
        triggerResize();
      });
      assert.equal(doc.paintCalls, paintsAfterPause + 1, "Resizing while paused must repaint a frozen frame instead of staying blank");
      assert.equal(pendingRafs.size, 0, "Frozen resize repaint must schedule zero RAFs");

      await act(async () => {
        triggerThemeChange();
      });
      assert.equal(doc.paintCalls, paintsAfterPause + 2, "Theme change while paused must repaint frozen colors");
      assert.equal(pendingRafs.size, 0, "Frozen theme repaint must schedule zero RAFs");

      // S3 edge 1: resizing during 19s tour while paused still repaints the background canvas cleanly
      const tourBtn = rootEl.findAll((el) => el.tagName === "BUTTON" && el.textContent.includes("Watch 19s tour"))[0];
      assert.ok(tourBtn);
      await act(async () => {
        tourBtn.click();
      });
      const paintsInTour = doc.paintCalls;
      await act(async () => {
        triggerResize();
      });
      assert.equal(doc.paintCalls, paintsInTour + 1, "Resizing during tour while paused must repaint frozen canvas");
      assert.equal(pendingRafs.size, 0);

      // S3 edge 2: toggling reduced motion on and off while paused resets canvasReady so SVG stays visible over blank canvas
      await act(async () => {
        setReducedMotion(true);
      });
      await act(async () => {
        setReducedMotion(false);
      });
      const freshCanvas = rootEl.findAll((el) => el.tagName === "CANVAS")[0];
      assert.ok(freshCanvas);
      assert.match(freshCanvas.className, /\bopacity-0\b/, "Unpainted remounted canvas while paused must remain hidden");
      const stillWrapper = rootEl.findAll(
        (el) => el.tagName === "DIV" && el.findAll((c) => c.tagName === "svg").length > 0 && /\bopacity-100\b/.test(el.className),
      )[0];
      assert.ok(stillWrapper, "Permanent SVG still must remain visible when remounted paused canvas has zero paints");
    } finally {
      await act(async () => {
        root.unmount();
      });
    }

    // S5: remounting a fresh Hero with persisted pause restores paused state before animation starts
    doc.paintCalls = 0;
    const root2 = createRoot(rootEl as unknown as Element);
    try {
      await act(async () => {
        root2.render(React.createElement(HeroSceneProvider, null, React.createElement(Harness)));
      });
      await act(async () => {
        await new Promise((r) => setTimeout(r, 85));
        triggerIntersection(0.9);
        flushRaf(16);
      });

      const restoredPauseBtn = rootEl.findAll(
        (el) => el.tagName === "BUTTON" && /optical motion/i.test(el.getAttribute("aria-label") ?? ""),
      )[0];
      assert.equal(restoredPauseBtn?.getAttribute("aria-pressed"), "true", "Reloaded Hero must restore paused button state");
      assert.equal(doc.paintCalls, 0, "Reloaded paused Hero must not start live animation frames");
      assert.equal(pendingRafs.size, 0);
    } finally {
      await act(async () => {
        root2.unmount();
      });
    }
  });
});
