defmodule Bonfire.UI.Social.WidgetFeedDescriptionLive do
  @moduledoc "A sidebar widget telling guests what a feed is, with Subscribe in external app. Signed-in users have both in the feed settings."
  use Bonfire.UI.Common.Web, :stateless_component

  prop feed_name, :any, default: nil

  @doc "Renders a permitted feed's description."
  def render(assigns) do
    preset = preset(assigns.feed_name, assigns.__context__)

    assigns
    |> assign(
      preset: preset,
      # a feed that needs a signed-in viewer too, as a signed-in user's links carry their token; not the sensitive ones
      subscribable?: not is_nil(preset) and e(preset, :exclude_from_subscribe, nil) != true
    )
    |> render_sface()
  end

  @doc "Looks up a feed's localized preset with its normal permission checks."
  def preset(nil, _context), do: nil

  def preset(feed_name, context) do
    case Bonfire.Social.Feeds.feed_preset_if_permitted(feed_name, context) do
      {:ok, preset} -> preset
      _ -> nil
    end
  end
end
