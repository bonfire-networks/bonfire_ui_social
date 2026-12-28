defmodule Bonfire.UI.Social.FeedOrderTest do
  use Bonfire.UI.Social.ConnCase, async: false
  require Phoenix.LiveViewTest
  @moduletag :ui

  test "the pinned feeds have a list of their own, and dragging sends only those" do
    user = fake_user!()

    pinned =
      for {id, %{exclude_from_nav: false}} <-
            Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user),
          do: to_string(id)

    order = Enum.reverse(pinned)
    assert length(order) > 1

    conn(user: user)
    |> visit("/settings/user/feeds")
    |> assert_has("#feed-presets-panel > li", count: length(pinned))
    |> assert_has("#feed-presets-more > li")
    |> assert_has("#feed-settings [id^=feed_subscribe_]")
    |> refute_has("#feed-presets-more [data-sortable-handler]")
    |> PhoenixTest.unwrap(fn view ->
      Phoenix.LiveViewTest.render_hook(view, "Bonfire.Social.Feeds:preset_nav_reorder", %{
        "target_order" => order
      })
    end)
    |> assert_has("#feed-presets-panel > li:first-child#feed-preset-#{hd(order)}")
    # a feed named twice is refused, so the order stays
    |> PhoenixTest.unwrap(fn view ->
      Phoenix.LiveViewTest.render_hook(view, "Bonfire.Social.Feeds:preset_nav_reorder", %{
        "target_order" => [List.last(order), List.last(order)]
      })
    end)
    |> assert_has("#feed-presets-panel > li:first-child#feed-preset-#{hd(order)}")
  end

  test "drag hook saves the navbar order and ignores invalid orders" do
    user = fake_user!()
    presets = Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user)
    ids = Enum.map(presets, fn {id, _} -> to_string(id) end)
    order = ["my", "local"] ++ Enum.reject(ids, &(&1 in ["my", "local"]))

    conn(user: user)
    |> visit("/settings/user/feeds")
    |> assert_has("#feed-presets-panel[phx-hook=Draggable]")
    |> refute_has("[phx-click=\"Bonfire.Social.Feeds:preset_nav_move\"]")
    |> assert_has("#feed-preset-my[data-sortable-item] [data-sortable-handler]")
    |> PhoenixTest.unwrap(fn view ->
      Phoenix.LiveViewTest.render_hook(view, "Bonfire.Social.Feeds:preset_nav_reorder", %{
        "target_order" => order
      })
    end)
    |> assert_has("#feed-presets-panel > li:first-child#feed-preset-my")
    |> PhoenixTest.unwrap(fn view ->
      Phoenix.LiveViewTest.render_hook(view, "Bonfire.Social.Feeds:preset_nav_reorder", %{
        "target_order" => ["unknown"]
      })
    end)
    |> visit("/feed/my")
    |> wait_async()
    |> assert_has("#feed-tabs li:first-child #feed-tab-my")
    |> assert_has("#feed-tabs li:nth-child(2) #feed-tab-local")
  end

  test "the + beside the feed tabs opens a panel that pins a feed, and shows it in the panel and the tabs" do
    user = fake_user!()

    {id, _} =
      Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user)
      |> Enum.find(fn {id, preset} ->
        preset[:exclude_from_nav] != false and id not in [:my, :local]
      end)

    conn(user: user)
    |> visit("/feed/local")
    |> wait_async()
    |> refute_has("#feed-tab-#{id}")
    |> click_button("#feed-tabs-manage button", "")
    |> assert_has("#feed-presets-more #feed-preset-#{id}")
    |> click_button("#pin-feed-preset-#{id}", "Pin to feed tabs")
    |> assert_has("#modal.modal-open #feed-presets-panel #feed-preset-#{id}")
    |> PhoenixTest.unwrap(fn view ->
      feed = to_string(id)
      Phoenix.LiveViewTest.assert_push_event(view, "feed_pin_toggled", %{id: ^feed})
      Phoenix.LiveViewTest.render(view)
    end)
    |> assert_has("#feed-tabs #feed-tab-#{id}")
    |> click_button("#pin-feed-preset-#{id}", "Unpin from feed tabs")
    |> assert_has("#modal.modal-open #feed-presets-more #feed-preset-#{id}")
    |> refute_has("#feed-tab-#{id}")
  end

  # in a modal of their own the links would replace the panel
  test "a feed's RSS links open and close in its row of the panel, which stays open" do
    row = "#modal.modal-open #feed-tabs-panel #feed-preset-my"
    button = "#feed-preset-my [data-role=open_modal]"

    conn(user: fake_user!())
    |> visit("/feed/local")
    |> wait_async()
    |> click_button("#feed-tabs-manage button", "")
    |> refute_has("#{row} a[type='application/rss+xml']")
    |> click_button(button, "Subscribe in external app")
    |> assert_has("#{row} a[type='application/rss+xml'][href*='/feed/my/']", count: 1)
    |> assert_has("#{row} a[type='application/atom+xml'][href*='/feed/my/']", count: 1)
    |> click_button("#{row} [data-role=reset_link]", "Reset links")
    |> click_button("#{row} [data-role=reset_cancel]", "Keep links")
    # the row redraws when its feed is pinned or unpinned
    |> click_button("#pin-feed-preset-my", "")
    |> assert_has("#{row} a[type='application/rss+xml']")
    |> click_button(button, "Subscribe in external app")
    |> refute_has("#{row} a[type='application/rss+xml']")
    |> assert_has(row)
  end

  # each save writes all of the person's settings, so one made from a stale copy would undo the one before
  test "the default feed chosen in the panel and a feed pinned there after it are both kept, and so the other way round" do
    user = fake_user!()

    saved = fn ->
      user = Bonfire.Me.Users.get_current(user.id)
      presets = Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user)

      {Bonfire.UI.Social.FeedNavigation.default_feed(presets, current_user: user),
       presets[:bookmarks][:exclude_from_nav] == false}
    end

    choose = fn session, name ->
      within(session, "#feed-tabs-panel", &PhoenixTest.select(&1, "Default feed", option: name))
    end

    {:my, was_pinned?} = saved.()

    session =
      conn(user: user)
      |> visit("/feed/local")
      |> wait_async()
      |> click_button("#feed-tabs-manage button", "")
      |> choose.("Trending")

    assert saved.() == {:trending, was_pinned?}

    # pins or unpins it, as flavours differ
    session = click_button(session, "#pin-feed-preset-bookmarks", "")
    assert saved.() == {:trending, !was_pinned?}

    session
    |> choose.("Local")
    |> assert_has("#modal.modal-open #feed-tabs-default-select option[selected]", text: "Local")

    assert saved.() == {:local, !was_pinned?}
  end

  # saving leaves the feed with its own copy of the user, which is stale once the panel saves
  test "saved feeds are listed in the panel, and pinning or unpinning one between saving two others keeps all three" do
    user = fake_user!()

    save_feed = fn session, name ->
      session
      |> wait_async()
      |> fill_in("Feed title", with: name)
      |> click_button("Save feed")
      |> wait_async()
    end

    pinned? = fn ->
      Bonfire.UI.Social.FeedNavigation.list_presets(
        current_user: Bonfire.Me.Users.get_current(user.id)
      )
      |> Enum.find_value(fn {id, preset} ->
        id == :bookmarks && preset[:exclude_from_nav] == false
      end)
    end

    was_pinned? = pinned?.()

    session =
      conn(user: user)
      |> visit("/feed/local")
      |> wait_async()
      |> uncheck("Boosts")
      |> save_feed.("first-saved")
      |> click_button("#feed-tabs-manage button", "")
      |> assert_has("#feed-presets-panel #feed-preset-first-saved")
      # pins or unpins it, as flavours differ
      |> click_button("#pin-feed-preset-bookmarks", "")

    assert pinned?.() != was_pinned?

    session
    |> uncheck("Replies")
    |> save_feed.("second-saved")
    |> visit("/settings/user/feeds")
    |> wait_async()
    |> assert_has("#feed-preset-first-saved")
    |> assert_has("#feed-preset-second-saved")

    assert pinned?.() != was_pinned?
  end

  test "guests have no + beside the feed tabs" do
    conn()
    |> visit("/feed/local")
    |> assert_has("#feed-tabs")
    |> refute_has("#feed-tabs-manage")
  end

  test "there is no + when the instance turned feed customisation off" do
    Process.put(
      [Bonfire.Common.Config.top_level_otp_app(), :ui, :sidebar, :disable_feeds_customization],
      true
    )

    conn(user: fake_user!())
    |> visit("/feed/local")
    |> wait_async()
    |> assert_has("#feed-tabs")
    |> refute_has("#feed-tabs-manage")
  end
end
