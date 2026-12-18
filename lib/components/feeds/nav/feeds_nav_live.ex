defmodule Bonfire.UI.Social.FeedsNavLive do
  use Bonfire.UI.Common.Web, :stateless_component

  alias Bonfire.UI.Social.FeedNavigation

  prop selected_tab, :any, default: nil

  declare_nav_component("Links to user's feeds", exclude_from_nav: false)

  def render(assigns) do
    assigns
    |> assign(links: links(assigns))
    |> render_sface()
  end

  @doc "The Feeds link (to the default feed), and Bookmarks for a signed-in user who has that feed, each with whether it is the current page. Also the source of these two tiles in `Bonfire.UI.Common.NavTilesLive`."
  def links(assigns) do
    current_user = current_user(assigns)
    available = FeedNavigation.list_presets(current_user: current_user)

    default = FeedNavigation.default_feed(available, assigns[:__context__])

    selected =
      case current_url(assigns) do
        url when is_binary(url) ->
          case URI.parse(url).path |> to_string() |> String.split("/", trim: true) do
            ["feed", slug | _] -> URI.decode(slug)
            ["feed"] -> if(current_user, do: "my", else: "local")
            _ -> nil
          end

        _ ->
          to_string(assigns[:selected_tab])
      end

    active? = Enum.any?(available, fn {slug, _} -> to_string(slug) == selected end)

    links = [
      %{
        id: "feeds",
        href: FeedNavigation.build_path(default),
        label: l("Feeds"),
        icon: "ph:rss-simple-fill",
        active?: active? and selected != "bookmarks"
      }
    ]

    if current_user &&
         Enum.any?(available, fn {slug, _} -> to_string(slug) == "bookmarks" end) do
      links ++
        [
          %{
            id: "bookmarks",
            href: FeedNavigation.build_path(:bookmarks),
            label: l("Bookmarks"),
            icon: "ph:bookmark-simple-fill",
            active?: selected == "bookmarks"
          }
        ]
    else
      links
    end
  end
end
