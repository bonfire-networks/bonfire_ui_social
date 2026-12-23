defmodule Bonfire.UI.Social.CustomFeedTest do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui
  use Bonfire.Common.Utils

  import Bonfire.Common.Simulation
  import Bonfire.Files.Simulation
  alias Bonfire.Files
  alias Bonfire.Files.ImageUploader

  alias Bonfire.Social.FeedActivities
  alias Bonfire.Social.FeedLoader
  alias Bonfire.Posts
  alias Bonfire.Messages
  alias Bonfire.Social.Activities
  alias Bonfire.Social.Objects
  alias Bonfire.Social.Likes

  alias Bonfire.Me.Users
  alias Bonfire.Me.Fake
  import Bonfire.Social.Fake
  import Bonfire.Posts.Fake, except: [fake_remote_user!: 0]
  import Tesla.Mock

  setup do
    account = fake_account!()
    me = fake_user!(account)
    alice = fake_user!(account)
    bob = fake_user!(account)

    # Alice creates a post
    alice_post_content = "This is Alice's post that I will like"
    alice_post_attrs = %{post_content: %{html_body: alice_post_content}}

    {:ok, alice_post} =
      Posts.publish(current_user: alice, post_attrs: alice_post_attrs, boundary: "public")

    # Bob creates a post
    bob_post_content = "This is Bob's post that I won't like"
    bob_post_attrs = %{post_content: %{html_body: bob_post_content}}

    {:ok, bob_post} =
      Posts.publish(current_user: bob, post_attrs: bob_post_attrs, boundary: "public")

    # Me likes Alice's post
    {:ok, like} = Likes.like(me, alice_post.id)

    conn = conn(user: me, account: account)

    {:ok,
     conn: conn,
     account: account,
     alice: alice,
     bob: bob,
     me: me,
     alice_post: alice_post,
     bob_post: bob_post,
     alice_post_content: alice_post_content,
     bob_post_content: bob_post_content}
  end

  test "create custom feed preset with day time limit", %{conn: conn, me: me} do
    # Create a custom feed with time limit set to day
    preset_name = "Daily Activities"
    preset_description = "Posts from the last day"

    conn
    |> visit("/feed")
    |> wait_async()
    # Set time limit via the advanced-filters editor (expanded inline from the customize widget)
    |> click_button("[data-role=open_modal]", "Filters")
    |> choose("Today", exact: false)
    # a change applies at once; wait for the feed to reload
    |> wait_async()

    # The editor stays open after applying — save as preset directly
    |> fill_in("Feed title", with: preset_name)
    |> click_button("Save feed")
    |> assert_has("[data-id=flash_info]", text: "Feed created successfully")

    # The feed should be saved and appear in the navigation
    |> visit("/settings/user/feeds")
    |> assert_has_or_open_browser("div", text: preset_name)
  end

  test "create custom feed when an existing preset has an atom name", %{conn: conn, me: me} do
    assert {:ok, _settings} =
             Bonfire.Common.Settings.put(
               [:bonfire_social, Bonfire.Social.Feeds, :feed_presets, :test],
               %{name: :test, filters: %{}},
               current_user: me
             )

    preset_name = "cavolofresco"

    conn
    |> visit("/feed")
    |> wait_async()
    # saving is offered once something differs from the defaults, so the filter change is what brings the form into the page rather than incidental setup
    |> click_button("[data-role=open_modal]", "Filters")
    |> choose("Today", exact: false)
    # a change applies at once; wait for the feed to reload
    |> wait_async()
    |> fill_in("Feed title", with: preset_name)
    |> click_button("Save feed")
    |> visit("/settings/user/feeds")
    |> assert_has_or_open_browser("div", text: preset_name)
  end

  # FIXME (regression from the filters-in-widget move): visiting the saved preset's feed and
  # expanding the editor shows no "Today" chip — the preset's time_limit isn't reflected in
  # the effective feed_filters (same merge family as the "All time" regression documented in
  # feed_filters_modal_test.exs).
  @tag :fixme
  test "custom feed preset maintains time limit settings for saved presets", %{
    conn: conn,
    me: me,
    alice_post: alice_post,
    bob_post: bob_post
  } do
    # First, create a feed preset with Day time limit
    preset_name = "daily"

    # for this test process (and the LiveViews it starts) only, so async tests running alongside keep the global value
    Process.put([:bonfire_ui_social, Bonfire.UI.Social.FeedLive, :time_limit], 0)
    # Create the feed preset in a separate visit/session
    conn
    |> visit("/feed")
    |> wait_async()
    # Set time limit via the advanced-filters editor (expanded inline from the customize widget)
    |> click_button("[data-role=open_modal]", "Advanced filters")
    |> choose("Today", exact: false)
    |> click_button("Apply filters")
    |> wait_async()

    # The editor stays open after applying — save as preset directly
    |> fill_in("Feed title", with: preset_name)
    |> click_button("Save feed")

    # Verify it was created by checking in settings
    |> visit("/settings/user/feeds")
    |> assert_has_or_open_browser("div", text: preset_name)

    # Check that the time limit is preserved in the custom feed
    |> visit("/feed/#{preset_name}")
    |> wait_async()
    |> click_button("[data-role=open_modal]", "Advanced filters")
    |> assert_has("button[aria-label='Remove filter: Today']")
    # Verify the time limit reverts to default on other feeds
    |> visit("/feed/local")
    |> wait_async()
    |> click_button("[data-role=open_modal]", "Advanced filters")
    |> refute_has("button[aria-label='Remove filter: Today']")
  end
end
