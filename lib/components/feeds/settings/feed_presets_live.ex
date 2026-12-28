defmodule Bonfire.UI.Social.FeedPresetsLive do
  @moduledoc "The feeds to pin as tabs, reorder, subscribe to or delete: the pinned ones, then the others. Shared by the feeds settings and the panel that the feed tabs open (`Bonfire.UI.Social.FeedTabsPanelLive`)."
  use Bonfire.UI.Common.Web, :stateless_component

  @doc "The presets, as listed by `FeedNavigation.list_presets/1`."
  prop presets, :list, required: true

  @doc "The component that gets the rows' events; the page when not set."
  prop target, :any, default: nil

  @doc "Whether a feed's RSS links open in its row; for use inside the modal, which they would replace otherwise."
  prop subscribe_inline, :boolean, default: false

  data pinned, :list, default: []
  data unpinned, :list, default: []

  @doc "Splits the presets into pinned and not."
  def render(assigns) do
    {pinned, unpinned} =
      assigns.presets
      # a preset saved on this page is a keyword list until the settings are loaded again
      |> Enum.map(fn {id, preset} -> preset |> Map.new() |> Map.put(:id, id) end)
      |> Enum.split_with(&(&1[:exclude_from_nav] == false))

    assigns
    |> assign(pinned: pinned, unpinned: unpinned)
    |> render_sface()
  end
end
