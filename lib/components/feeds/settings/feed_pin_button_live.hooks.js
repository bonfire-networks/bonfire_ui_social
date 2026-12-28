export default {
  mounted() {
    this.handleEvent("feed_pin_toggled", ({ id }) => {
      if (this.el.getAttribute("phx-value-id") !== id) return;

      // scroll to the row only for keyboard users: someone pinning several with a mouse stays where they are
      this.el.focus({ preventScroll: true });
      if (this.el.matches(":focus-visible")) this.el.scrollIntoView({ block: "nearest" });
    });
  },
};
