import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";
import vm from "node:vm";

const read = (path) => fs.readFileSync(new URL(path, import.meta.url), "utf8");
// both are ES modules: run them as one script, handing back what the tests need
const source = [
  read("../../bonfire_ui_common/assets/js/rejoin_place.js").replace(/^export /gm, ""),
  read("../lib/components/thread/thread_live.hooks.js")
    .replace(/^import .*$/gm, "")
    .replace(/export\s+\{[^}]+\};\s*$/, ""),
  "globalThis.hook = ThreadPlaceTracker; globalThis.params = rejoinParams; globalThis.carry = () => carryPlaces('thread_rejoin');",
].join("\n");

const THREAD = "01KTHREAD00000000000000000";

// `top`/`bottom` are on screen, as in a real rect; a collapsed reply has no box at all
function reply(id, top, bottom, { collapsed = false } = {}) {
  const position = { top, bottom };
  return {
    id: `cc_${id}`,
    position,
    getClientRects: () => (collapsed ? [] : [position]),
    getBoundingClientRect: () => (collapsed ? { top: 0, bottom: 0 } : position),
  };
}

function mount({ replies = [], loaded = replies.length, scrollY = 1000 } = {}) {
  const scrolls = [];
  const window = {
    innerHeight: 800,
    scrollY,
    scrollTo({ top }) {
      scrolls.push(top - this.scrollY);
      this.scrollY = top;
    },
  };
  const document = {
    getElementById: (id) => (id === `stream_${THREAD}` ? { children: { length: loaded } } : null),
  };
  const context = { window, document };
  vm.runInNewContext(source, context);

  const el = {
    id: `thread_${THREAD}`,
    dataset: { threadId: THREAD },
    querySelectorAll: () => replies,
  };
  const hook = { ...context.hook, el };
  hook.mounted();

  return {
    el,
    hook,
    scrolls,
    carry: context.carry,
    // the same thread on a page of its own, as the browser has it after navigating there
    mountPage(dataset) {
      const page = { ...context.hook, el: { ...el, dataset: { ...el.dataset, ...dataset } } };
      page.mounted();
      return page;
    },
    params: () => JSON.parse(JSON.stringify(context.params())),
  };
}

// a thread in a preview goes with it when the feed's page reconnects, and then opens on its own page
test("a thread's place can be carried to its own page, once", () => {
  const onScreen = reply("b", -100, 300);
  const { hook, params, carry, mountPage, scrolls } = mount({
    replies: [reply("a", -900, -100), onScreen],
  });
  params();
  hook.destroyed();
  carry();

  assert.deepEqual(params(), {
    thread_rejoin: { [THREAD]: { reply: "b", loaded: 2 } },
    thread_rejoin_carried: true,
  });

  onScreen.position.top = 450;
  mountPage({ rejoinedReply: "b" });
  assert.deepEqual(scrolls, [550]);

  assert.equal(params().thread_rejoin_carried, undefined);
});

test("reports the first reply on screen and how many top-level replies are loaded", () => {
  const { params } = mount({
    replies: [reply("a", -900, -100), reply("b", -100, 300), reply("c", 300, 700)],
    loaded: 2,
  });

  assert.deepEqual(params(), { thread_rejoin: { [THREAD]: { reply: "b", loaded: 2 } } });
});

test("reports no reply while the main post is on screen, but still how many are loaded", () => {
  const { params } = mount({ replies: [reply("a", 400, 700), reply("b", 700, 900)] });

  assert.deepEqual(params(), { thread_rejoin: { [THREAD]: { reply: "", loaded: 2 } } });
});

test("a collapsed reply is never the one on screen, nor taken for the top of the thread", () => {
  const { params } = mount({
    replies: [reply("a", 0, 0, { collapsed: true }), reply("b", -500, -20), reply("c", -20, 400)],
  });

  assert.equal(params().thread_rejoin[THREAD].reply, "c");
});

test("after a reconnect the reply is scrolled back to where it was, once", () => {
  const onScreen = reply("b", -100, 300);
  const { el, hook, params, scrolls } = mount({ replies: [reply("a", -900, -100), onScreen] });
  params();

  // the thread came back with the reply further down
  onScreen.position.top = 450;
  el.dataset.rejoinedReply = "b";
  hook.updated();
  assert.deepEqual(scrolls, [550]);

  // later updates of the thread, eg. a new reply, leave the reader alone
  hook.updated();
  assert.deepEqual(scrolls, [550]);
});

test("another part of the page connecting doesn't move the reader", () => {
  const onScreen = reply("b", -100, 300);
  const { el, hook, params, scrolls } = mount({ replies: [reply("a", -900, -100), onScreen] });
  params();
  hook.updated();
  assert.deepEqual(scrolls, []);

  el.dataset.rejoinedReply = "b";
  hook.updated();
  params();
  onScreen.position.top = 200;
  hook.updated();
  assert.equal(scrolls.length, 1);
});

test("a second reconnect at the same reply restores it again", () => {
  const onScreen = reply("b", -100, 300);
  const { el, hook, params, scrolls } = mount({ replies: [reply("a", -900, -100), onScreen] });
  el.dataset.rejoinedReply = "b";
  params();
  hook.updated();

  params();
  onScreen.position.top = 200;
  hook.reconnected();
  hook.updated();
  assert.equal(scrolls.length, 2);
});

test("a reply that is gone leaves the position alone", () => {
  const { el, hook, params, scrolls } = mount({ replies: [reply("a", -100, 300)] });
  params();
  el.dataset.rejoinedReply = "gone";
  hook.updated();

  assert.deepEqual(scrolls, []);
});

test("a thread that is closed is no longer reported", () => {
  const { hook, params } = mount({ replies: [reply("a", -100, 300)] });
  hook.destroyed();

  assert.deepEqual(params(), {});
});
