defmodule Bonfire.UI.Social.FeedsSettingsLive do
  use Bonfire.UI.Common.Web, :stateless_component

  Bonfire.Common.Settings.declare_settings_category(:content_feeds,
    name: l("Feeds"),
    parent: :content,
    link: "/settings/user/feeds",
    scopes: [:user],
    order: 1
  )

  Bonfire.Common.Settings.declare_settings_category(:content_feed_defaults,
    name: l("Feed defaults"),
    parent: :content,
    link: "/settings/instance/feeds",
    scopes: [:instance],
    order: 1
  )

  alias Bonfire.UI.Social.FeedNavigation

  Settings.declare_settings_category(:interface,
    name: l("Interface"),
    description: l("Instance-wide defaults for navigation and lists."),
    parent: :look,
    order: 5
  )

  # read by `FeedNavigation.customizable?/0`
  Settings.declare_key([:ui, :sidebar, :disable_feeds_customization],
    category: :interface,
    name: l("Disable user feed customization"),
    description:
      l("When enabled, users cannot customize which feed presets appear in their sidebar."),
    scopes: [:instance],
    access: [read: :edit],
    type: :boolean
  )

  prop scope, :atom, default: nil
  data available, :list, default: []

  @doc "Renders feed defaults and permitted built-in and custom preset settings."
  def render(assigns) do
    if assigns[:scope] == :instance and
         Bonfire.Common.Settings.can_configure_instance?(assigns[:__context__]) != true do
      raise Bonfire.Fail, :unauthorized
    else
      # loaded once, for the default feed select and the list of pins
      available = FeedNavigation.list_presets(current_user: current_user(assigns))

      assigns
      |> assign(
        available: available,
        default_feed_form: Phoenix.Component.to_form(%{})
      )
      |> render_sface()
    end
  end
end
