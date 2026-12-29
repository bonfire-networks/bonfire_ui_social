import { findVisible, scrollToOffset, takePlace, trackPlace, untrackPlace } from "rejoin_place.js";

const REJOIN_PARAM = "thread_rejoin";
const REPLY_ID_PREFIX = "cc_";

const replyId = (el) => el.id.replace(REPLY_ID_PREFIX, "");

// Keeps the reader's place in a thread when the socket reconnects (see rejoin_place.js). The server gives `data-rejoined-reply` when it brought back the reply that was on screen.
let ThreadPlaceTracker = {
  mounted() {
    this.restoredReply = null;
    this.list = {
      param: REJOIN_PARAM,
      name: () => this.el.dataset.threadId,
      visible: () => findVisible(this.renderedReplies()),
      entryId: replyId,
      value: (id) => ({ reply: id, loaded: this.loadedCount() }),
    };
    trackPlace(this.list);
    this.restorePlace();
  },

  updated() {
    this.restorePlace();
  },

  // the next reconnect may be at the same reply
  reconnected() {
    this.restoredReply = null;
    this.restorePlace();
  },

  // replies in a collapsed branch have no box
  renderedReplies() {
    return [...this.el.querySelectorAll('[data-id="comment"]')].filter(
      (el) => el.getClientRects().length > 0,
    );
  },

  // top-level replies when nested, all of them when flat: what the server pages by
  loadedCount() {
    const stream = document.getElementById(this.el.id.replace("thread_", "stream_"));
    return stream ? stream.children.length : 0;
  },

  restorePlace() {
    const id = this.el.dataset.rejoinedReply;
    if (!id || id === this.restoredReply) return;

    const reply = this.renderedReplies().find((el) => replyId(el) === id);
    if (!reply) return;

    this.restoredReply = id;
    const place = takePlace(REJOIN_PARAM, this.el.dataset.threadId, id);
    // in this same task, before the browser paints the replies at the old scroll position
    if (place) scrollToOffset(reply, place.offset);
  },

  destroyed() {
    untrackPlace(this.list);
  },
};

export { ThreadPlaceTracker };
