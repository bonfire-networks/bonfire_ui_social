// Full screen keeps a video the way up it was shot. Run with: node --test extensions/bonfire_ui_social/test/js/
import assert from "node:assert/strict";
import fs from "node:fs";
import test from "node:test";
import vm from "node:vm";

const hookUrl = new URL(
  "../../lib/components/activity/media/remote_media_live.hooks.js",
  import.meta.url
);

// runs the hook in a vm with the player bundle replaced by a fake, which puts the options it is given on the player as `VidstackPlayer.create` does
async function playVideo(videoWidth, videoHeight) {
  const listeners = {};
  const player = {
    style: {},
    provider: null,
    addEventListener: (type, listener) => (listeners[type] ||= []).push(listener),
    querySelector: (selector) => (selector === "video" ? { videoWidth, videoHeight } : null),
    setAttribute(name, value) {
      if (name === "fullscreen-orientation") this.fullscreenOrientation = value;
    }
  };
  const playerModule = {
    VidstackPlayer: {
      create: async ({ target, layout, ...props }) => Object.assign(player, props)
    },
    VidstackPlayerLayout: class {},
    HLS: {}
  };

  const context = {
    console,
    URL,
    window: { location: { origin: "http://localhost" } },
    document: { createElement: () => ({ canPlayType: () => "maybe" }) },
    importPlayer: async () => playerModule
  };
  context.globalThis = context;

  const source = fs
    .readFileSync(hookUrl, "utf8")
    .replace("import(url)", "importPlayer(url)")
    .replace(/export default \{/, "globalThis.__hook = {");
  vm.runInNewContext(source, context, { filename: hookUrl.pathname });

  const target = {
    tagName: "VIDEO",
    dataset: {},
    hasAttribute: () => false,
    querySelector: () => ({ type: "video/mp4", src: "http://localhost/video.mp4" })
  };
  const hook = Object.create(context.__hook);
  hook.el = { querySelector: (selector) => (selector === "[data-vidstack]" ? target : null) };

  await hook.initPlayer();
  for (const listener of listeners["loaded-metadata"] || []) listener();

  // Vidstack locks to landscape unless told otherwise
  return { player, orientation: player.fullscreenOrientation ?? "landscape" };
}

test("full screen does not turn a vertical video to landscape", async () => {
  const { player, orientation } = await playVideo(720, 1280);

  // control: the player was created and read the video's size
  assert.equal(player.style.aspectRatio, "720 / 1280");
  assert.match(orientation, /^(none|any|natural|portrait(-primary|-secondary)?)$/);
});

test("full screen still rotates a horizontal video to landscape", async () => {
  const { player, orientation } = await playVideo(1280, 720);

  assert.equal(player.style.aspectRatio, "1280 / 720");
  assert.equal(orientation, "landscape");
});
