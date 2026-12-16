defmodule Bonfire.UI.Social.FeedPresetRowLive do
  @moduledoc "A feed in the feeds settings: its name and description, its RSS link, its drag handle when it can be reordered, its deletion when it's a custom one, and its pin."
  use Bonfire.UI.Common.Web, :stateless_component

  alias Bonfire.UI.Social.FeedNavigation

  @doc "The preset, with its `:id`."
  prop preset, :map, required: true
  prop pinned, :boolean, default: false
end
