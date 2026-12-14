defmodule Bonfire.UI.Social.SubscribeFeedLinksLive do
  @moduledoc """
  The content of the "Subscribe to this feed" modal (`Bonfire.UI.Social.SubscribeFeedLive`): the feed's RSS, Atom and calendar links, and for a signed-in user a "Reset link" button. It is stateful so that, after a reset, the same open modal signs and shows the new links.

  Cost: one HMAC signature per render for a signed-in viewer, no query.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  prop feed_name, :any, default: nil
  prop params, :map, default: %{}

  @doc "The modal's DOM id (`Bonfire.UI.Social.SubscribeFeedLive.modal_id/2`), which the ids inside start with."
  prop modal_id, :string, required: true

  @doc "Set by the reset event (`Bonfire.Me.Auth.URIAuthToken.LiveHandler`): a new value signs the links again."
  data subscription_links_reset, :any, default: nil
end
