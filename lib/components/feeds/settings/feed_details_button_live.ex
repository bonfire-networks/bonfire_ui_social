defmodule Bonfire.UI.Social.FeedDetailsButtonLive do
  use Bonfire.UI.Common.Web, :stateless_component

  @doc "What the feed shows, from its preset."
  prop description, :string, required: true
end
