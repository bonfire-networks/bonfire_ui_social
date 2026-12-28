defmodule Bonfire.UI.Social.SubscribeFeedLive do
  use Bonfire.UI.Common.Web, :stateless_component
  # import Bonfire.UI.Me

  prop feed_name, :any, default: nil
  prop params, :map, default: %{}
  prop as_icon, :boolean, default: false
  prop icon_button_class, :css_class, default: "btn btn-sm btn-square"
  prop icon_class, :css_class, default: nil
  prop parent_id, :any, default: nil

  @doc "Whether the links open where the button is, in their compact layout, rather than in the modal. For a button that is itself in the modal, which they would replace. The button and the links are then two items of the parent, which is a wrapping flex row."
  prop inline, :boolean, default: false

  @doc "The feed's paths in the three formats, `{rss, atom, ics}`: a signed-in viewer's (`context`) carry one same token (`FeedController.feed_paths/4`), so the feed reader or calendar app reads what they may read, and a guest's do not. `signed_at` is not used: a caller passes a value that changes after a reset (`Bonfire.Me.Auth.URIAuthToken.LiveHandler`), so a template that calls this signs again. Cost: one HMAC signature for a signed-in viewer, no query."
  def feed_urls(feed_name, params, context, _signed_at \\ nil) do
    [rss, atom, ics] =
      Bonfire.UI.Social.FeedController.feed_paths(["rss", "atom", "ics"], feed_name, params,
        current_user: current_user(context)
      )

    {rss, atom, ics}
  end

  @doc "The modal's DOM id, unique per feed and caller (`parent_id`). The ids inside it start with it, so a page with more than one of these repeats none."
  def modal_id(feed_name, parent_id), do: "feed_subscribe_#{feed_name}_#{parent_id}"
end
