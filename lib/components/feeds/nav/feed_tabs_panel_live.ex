defmodule Bonfire.UI.Social.FeedTabsPanelLive do
  @moduledoc "The panel the feed tabs' \"+\" opens, to choose the default feed, and to pin, reorder, subscribe to and delete feeds. Stateful so it redraws in the open modal when one of its rows saves."
  use Bonfire.UI.Common.Web, :stateful_component

  alias Bonfire.UI.Social.FeedNavigation
end
