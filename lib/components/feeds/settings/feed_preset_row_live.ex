defmodule Bonfire.UI.Social.FeedPresetRowLive do
  @moduledoc "A feed in `Bonfire.UI.Social.FeedPresetsLive`: its name and description, its RSS link, its deletion when it's a custom one, its drag handle when it can be reordered, and its pin."
  use Bonfire.UI.Common.Web, :stateless_component

  alias Bonfire.UI.Social.FeedNavigation

  @doc "The preset, with its `:id`."
  prop preset, :map, required: true
  prop pinned, :boolean, default: false

  @doc "Whether the RSS links open in the row rather than in the modal."
  prop subscribe_inline, :boolean, default: false

  @doc "The component that gets the row's events; the page when not set."
  prop target, :any, default: nil
end
