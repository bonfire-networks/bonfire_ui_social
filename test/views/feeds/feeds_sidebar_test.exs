defmodule Bonfire.UI.Social.FeedsSidebarTest do
  use Bonfire.UI.Social.ConnCase, async: false

  @moduletag :ui

  # the default feed always keeps its tab, Following included when no default was chosen, so tests that unpin Following make Local the default first
  defp user_with_local_default do
    user = fake_user!()

    {:ok, %{__context__: %{current_user: user}}} =
      Bonfire.Common.Settings.put([Bonfire.UI.Social.FeedLive, :default_feed], :local,
        current_user: user
      )

    user
  end

  test "setting a default feed twice, or to one that doesn't exist, keeps it" do
    conn(user: fake_user!())
    |> visit("/feed/local")
    |> wait_async()
    |> PhoenixTest.unwrap(fn view ->
      for id <- ["local", "local", "unknown-feed"] do
        Phoenix.LiveViewTest.render_hook(view, "Bonfire.Social.Feeds:preset_set_default", %{
          "id" => id
        })
      end

      Phoenix.LiveViewTest.render(view)
    end)
    |> visit("/settings/user/feeds")
    |> assert_has("#default-feed-select option[value=local][selected]")
    |> visit("/feed/my")
    |> wait_async()
    |> click_link("#sidebar-feeds-link", "Feeds")
    |> assert_path("/feed/local")
  end

  test "Bookmarks remains in the sidebar when unpinned and has its own active state" do
    user = fake_user!()

    assert {:ok, _} =
             Bonfire.Common.Settings.put(
               [
                 :bonfire_social,
                 Bonfire.Social.Feeds,
                 :feed_presets,
                 :bookmarks,
                 :exclude_from_nav
               ],
               true,
               current_user: user
             )

    conn(user: user)
    |> visit("/feed/my")
    |> wait_async()
    |> assert_has("#sidebar-feeds-link[aria-current=page]")
    |> assert_has("#sidebar-bookmarks-link[href='/feed/bookmarks']", text: "Bookmarks")
    |> refute_has("#feed-tab-bookmarks")
    |> click_link("#sidebar-bookmarks-link", "Bookmarks")
    |> assert_path("/feed/bookmarks")
    |> assert_has("#sidebar-bookmarks-link[aria-current=page]")
    |> refute_has("#sidebar-feeds-link[aria-current=page]")
  end

  test "Feeds opens Following and has no sidebar dropdown" do
    conn(user: fake_user!())
    |> visit("/")
    |> wait_async()
    |> refute_has("#sidebar-feeds-list")
    |> refute_has("#sidebar-feeds-settings")
    |> assert_has("#sidebar-feeds-link[href='/feed/my']", text: "Feeds")
    |> click_link("#sidebar-feeds-link", "Feeds")
    |> assert_path("/feed/my")
    |> assert_has("#feed-tab-my[aria-current='page']", text: "Following", timeout: 2000)
  end

  test "feed pages show navigation below the feed's own heading" do
    conn(user: fake_user!())
    |> visit("/feed/my")
    |> wait_async()
    |> refute_has("#sidebar-feeds-list")
    # what the preset says it is, which for this one is its name, since it declares no page title of its own
    |> assert_has("h1[data-role=page_title]", text: "Following")
    |> assert_has("#feed-tabs[aria-label=Feeds]")
    |> assert_has("#feed-tab-my[aria-current='page']", timeout: 2000)
    |> assert_has("[data-role=feed_preferences_widget]", count: 1)
    |> assert_has("[data-role=feed_preferences_widget] #feed-menu-manage", text: "Manage feeds")
    |> refute_has("aside #feed-description")
  end

  test "the header's info button tells what the feed is, and follows the open feed" do
    conn(user: fake_user!())
    |> visit("/feed/my")
    |> wait_async()
    |> assert_has("header #header-feed-details_trigger[aria-label='About this feed']", count: 1)
    |> assert_has("#header-feed-details_panel",
      text: "Posts and conversations from people you follow."
    )
    |> click_link("#feed-tab-local", "Local")
    |> wait_async()
    |> assert_has("header #header-feed-details_trigger", count: 1)
    |> assert_has("#header-feed-details_panel",
      text: "Posts and conversations from people on this server."
    )
  end

  test "a feed that can't be filtered has no feed preferences, but still says what it is" do
    conn(user: fake_user!())
    |> visit("/feed/trending")
    |> wait_async()
    |> assert_has("#feed-tabs")
    |> refute_has("[data-role=feed_preferences_widget]")
    |> assert_has("#header-feed-details_trigger")
  end

  test "Manage feeds opens the settings at the feed's own row" do
    conn(user: fake_user!())
    |> visit("/feed/local")
    |> wait_async()
    |> assert_has("#feed-menu-manage[href='/settings/user/feeds#feed-preset-local']")
    |> click_link("#feed-menu-manage", "Manage feeds")
    |> assert_has("#feed-preset-local",
      text: "Posts and conversations from people on this server."
    )
  end

  test "Manage feeds still opens the settings when sidebar customization is disabled" do
    Process.put(
      [Bonfire.Common.Config.top_level_otp_app(), :ui, :sidebar, :disable_feeds_customization],
      true
    )

    conn(user: fake_user!())
    |> visit("/feed/my")
    |> wait_async()
    |> click_link("#feed-menu-manage", "Manage feeds")
    |> assert_has("#default-feed-select")
    |> refute_has("#feed-presets-panel")
  end

  test "tabs navigate between feeds and bring each feed's heading with them" do
    conn(user: fake_user!())
    |> visit("/feed/my")
    |> wait_async()
    |> click_link("#feed-tab-local", "Local")
    |> assert_path("/feed/local")
    |> wait_async()
    |> assert_has("#feed-tab-local[aria-current='page']", text: "Local")
    |> refute_has("#feed-tab-my[aria-current='page']")
    # switching feeds switches the heading with it
    |> assert_has("h1[data-role=page_title]", text: "Explore local activities")
  end

  test "unpinning a feed in the settings removes its tab, and pinning brings it back" do
    Process.put(
      [Bonfire.Common.Config.top_level_otp_app(), :ui, :sidebar, :disable_feeds_customization],
      false
    )

    conn(user: user_with_local_default())
    |> visit("/settings/user/feeds")
    |> assert_has("#pin-feed-preset-my[aria-pressed=true]", text: "Unpin from feed tabs")
    |> click_button("#pin-feed-preset-my", "Unpin from feed tabs")
    |> assert_has("#pin-feed-preset-my[aria-pressed=false]", text: "Pin to feed tabs")
    |> visit("/feed/local")
    |> wait_async()
    |> refute_has("#feed-tab-my")
    |> visit("/feed/my")
    |> wait_async()
    |> visit("/settings/user/feeds")
    |> click_button("#pin-feed-preset-my", "Pin to feed tabs")
    |> assert_has("#pin-feed-preset-my[aria-pressed=true]", text: "Unpin from feed tabs")
    |> visit("/feed/local")
    |> wait_async()
    |> assert_has("#feed-tab-my")
  end

  test "notifications keep their heading and do not show feed tabs" do
    conn(user: fake_user!())
    |> visit("/notifications")
    |> wait_async()
    |> assert_has("h1[data-role=page_title]", text: "Notifications")
    |> refute_has("#feed-tabs")
    |> refute_has("#feed-menu-manage")
    |> refute_has("#header-feed-details")
  end

  test "guests see permitted feed tabs" do
    # a guest has no LiveView socket, so the page they get is the static render, which `visit` does not give (it connects a LiveView), and there is no async load to wait for
    # conn()
    # |> visit("/feed/local")
    # |> wait_async()
    conn()
    |> get_conn_render("/feed/local")
    |> assert_has("#feed-tab-local[aria-current='page']", text: "Local")
    |> refute_has("#feed-tab-my")
    |> refute_has("#sidebar-bookmarks-link")
    |> assert_has("h1[data-role=page_title]", text: "Explore local activities")
    # guests have no feeds to manage; the sidebar tells them what the feed is
    |> refute_has("#feed-menu-manage")
    |> refute_has("#header-feed-details")
    |> assert_has("aside #feed-description",
      text: "Posts and conversations from people on this server."
    )
    |> refute_has("#feed-description dl")
  end

  test "default feed can be changed in settings" do
    conn(user: fake_user!())
    |> visit("/settings/user/feeds")
    |> PhoenixTest.select("Default feed", option: "Local")
    |> visit("/")
    |> wait_async()
    |> click_link("#sidebar-feeds-link", "Feeds")
    |> assert_path("/feed/local")
    |> assert_has("#feed-tab-local[aria-current='page']", timeout: 2000)
  end

  test "custom presets are selectable even when hidden from sidebar navigation" do
    user = fake_user!()
    name = Faker.Lorem.sentence()

    # keep the user the put returns, as settings are preloaded on it and the next put would drop this preset
    assert {:ok, %{__context__: %{current_user: user}}} =
             Bonfire.Common.Settings.put(
               [:bonfire_social, Bonfire.Social.Feeds, :feed_presets, :sidebar_custom],
               %{
                 name: name,
                 icon: "ph:rss-simple-fill",
                 exclude_from_nav: true,
                 filters: %{feed_name: :local}
               },
               current_user: user
             )

    # a second hidden preset, not the default, which stays out of the tabs
    assert {:ok, _} =
             Bonfire.Common.Settings.put(
               [:bonfire_social, Bonfire.Social.Feeds, :feed_presets, :sidebar_hidden],
               %{
                 name: Faker.Lorem.sentence(),
                 icon: "ph:rss-simple-fill",
                 exclude_from_nav: true,
                 filters: %{feed_name: :local}
               },
               current_user: user
             )

    conn(user: user)
    |> visit("/settings/user/feeds")
    |> assert_has("#default-feed-select option[value='sidebar_custom']", text: name)
    # a `hidden` preset is loaded by name, never picked: the moderation one only means something with a group's feeds
    |> refute_has("#default-feed-select option[value='moderation']")
    |> PhoenixTest.select("Default feed", option: name)
    |> visit("/")
    |> wait_async()
    |> click_link("#sidebar-feeds-link", "Feeds")
    |> assert_path("/feed/sidebar_custom")
    |> visit("/feed/local")
    |> wait_async()
    |> assert_has("#feed-tab-local[aria-current='page']")
    # the default feed keeps its tab on every tab bar, even when hidden from the tabs
    |> assert_has("a#feed-tab-sidebar_custom[href='/feed/sidebar_custom']", text: name)
    |> refute_has("#feed-tab-sidebar_hidden")
  end

  test "a removed default falls back to Following" do
    user = fake_user!()

    assert {:ok, _} =
             Bonfire.Common.Settings.put(
               [Bonfire.UI.Social.FeedLive, :default_feed],
               "deleted-feed",
               current_user: user
             )

    conn(user: user)
    |> visit("/")
    |> wait_async()
    |> click_link("#sidebar-feeds-link", "Feeds")
    |> assert_path("/feed/my")
  end

  describe "Subscribe in external app" do
    setup do
      author = fake_user!()

      {:ok, _} =
        Bonfire.Posts.publish(
          current_user: author,
          boundary: "public",
          post_attrs: %{post_content: %{html_body: "a local post to follow"}}
        )

      :ok
    end

    defp rss_href(html) do
      html
      |> Floki.parse_document!()
      |> Floki.find("#feed-description a[type='application/rss+xml']")
      |> Floki.attribute("href")
      |> List.first()
    end

    test "in the feed settings, with the signed-in user's token" do
      session =
        conn(user: fake_user!())
        |> visit("/settings/user/feeds")
        |> click_button("#feed-preset-local [data-role=open_modal]", "Subscribe in external app")

      rss_url =
        Phoenix.LiveViewTest.render(session.view)
        |> Floki.parse_document!()
        |> Floki.find("a[type='application/rss+xml'][href*='/feed/local/']")
        |> Floki.attribute("href")
        |> List.first()

      assert rss_url =~ "token="
      assert conn() |> get(rss_url) |> response(200) =~ "a local post to follow"
    end

    # a guest has no LiveView socket: the sidebar widget holds the dialog in the page
    test "in a guest's sidebar widget, with no token" do
      html = conn() |> get("/feed/local") |> html_response(200)

      assert html |> Floki.parse_document!() |> Floki.find("#feed-description") |> Floki.text() =~
               "Subscribe in external app"

      rss_url = rss_href(html)
      assert rss_url
      refute rss_url =~ "token="
      assert conn() |> get(rss_url) |> response(200) =~ "a local post to follow"
    end
  end
end
