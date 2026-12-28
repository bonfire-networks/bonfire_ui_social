defmodule Bonfire.UI.Social.SubscribeFeedLinksLive do
  @moduledoc """
  The content of the "Subscribe to this feed" modal, or of a feed's row in the feed tabs' panel (`compact`), both opened by `Bonfire.UI.Social.SubscribeFeedLive`: one link to copy for a feed reader, buttons that add its events to a calendar, and for a signed-in user "Reset links". It is stateful so that a reset is confirmed in place, and after it the same open modal signs and shows the new links.

  A guest gets it in a plain `<dialog>` with no socket (`Bonfire.UI.Common.OpenModalLive`), so what a guest sees works without events: Atom is a second link to copy, not a switch.

  Cost: one HMAC signature per render for a signed-in viewer, no query.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  prop feed_name, :any, default: nil
  prop params, :map, default: %{}

  @doc "The modal's DOM id (`Bonfire.UI.Social.SubscribeFeedLive.modal_id/2`), which the ids inside start with."
  prop modal_id, :string, required: true

  @doc "For a row of a list: a button per link and the calendars in a menu, rather than a section for each."
  prop compact, :boolean, default: false

  @doc "Set by the reset event (`Bonfire.Me.Auth.URIAuthToken.LiveHandler`): a new value signs the links again."
  data subscription_links_reset, :any, default: nil

  @doc "Whether \"Reset links\" was pressed and waits for its confirmation."
  data confirm_reset, :boolean, default: false

  def handle_event("ask_reset", _, socket), do: {:noreply, assign(socket, confirm_reset: true)}

  def handle_event("cancel_reset", _, socket),
    do: {:noreply, assign(socket, confirm_reset: false)}

  # the reset itself is handled by `Bonfire.Me.Auth.URIAuthToken.LiveHandler`
  defp reset_and_close(target),
    do:
      JS.push("Bonfire.Me.Auth.URIAuthToken:reset", target: target)
      |> cancel_reset(target)

  # the pressed button goes away, so focus moves to the block it was in rather than out of the modal. Not found by id: a custom feed's id is the name typed for it, so it can hold a space
  defp cancel_reset(js \\ %JS{}, target),
    do:
      js
      |> JS.push("cancel_reset", target: target)
      |> JS.focus(to: {:closest, "[data-role=private_links]"})
end
