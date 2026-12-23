defmodule Bonfire.UI.Social.FeedsFilterTimeLimit.Test do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui
  alias Bonfire.Social.Fake
  alias Bonfire.Social.Boosts
  alias Bonfire.Social.Likes
  alias Bonfire.Social.Graph.Follows
  alias Bonfire.Posts
  import Bonfire.Posts.Fake, except: [fake_remote_user!: 0]
  import Bonfire.Files.Simulation
  use Bonfire.Common.Repo
  alias Bonfire.Common.DatesTimes

  setup do
    Process.put([:bonfire, :default_pagination_limit], 15)

    _ = fake_admin!()
    user = fake_user!("test user")
    other_user = fake_user!("other user")

    # Create posts with systematically varied dates for all tests

    # Today's post
    today_post =
      fake_post!(user, "public", %{
        post_content: %{name: "Today post", html_body: "Today's post content"},
        id: DatesTimes.now() |> DatesTimes.generate_ulid()
      })

    # Yesterday's post
    yesterday_post =
      fake_post!(user, "public", %{
        post_content: %{name: "Yesterday post", html_body: "Yesterday's content"},
        id: DatesTimes.past(1, :day) |> DatesTimes.generate_ulid()
      })

    # Three days ago
    three_days_ago_post =
      fake_post!(other_user, "public", %{
        post_content: %{name: "3 days ago post", html_body: "Three days ago content"},
        id: DatesTimes.past(3, :day) |> DatesTimes.generate_ulid()
      })

    # A week ago
    week_ago_post =
      fake_post!(other_user, "public", %{
        post_content: %{name: "Week old post", html_body: "Week-old content"},
        id: DatesTimes.past(7, :day) |> DatesTimes.generate_ulid()
      })

    # 25 days ago (within a month)
    month_post =
      fake_post!(user, "public", %{
        post_content: %{name: "Month post", html_body: "Month-old content"},
        id: DatesTimes.past(25, :day) |> DatesTimes.generate_ulid()
      })

    # 45 days ago
    old_post =
      fake_post!(user, "public", %{
        post_content: %{name: "Old post", html_body: "Post from 60 days ago"},
        id: DatesTimes.past(60, :day) |> DatesTimes.generate_ulid()
      })

    # One year ago
    year_ago_post =
      fake_post!(other_user, "public", %{
        post_content: %{name: "Year old post", html_body: "Year-old content"},
        id: DatesTimes.past(365, :day) |> DatesTimes.generate_ulid()
      })

    # Create tagged posts for hashtag filter tests
    # recent_tagged_post =
    #   fake_post!(other_user, "public", %{
    #     post_content: %{name: "Recent tagged", html_body: "Recent content with #test_tag"},
    #     id: DatesTimes.now() |> DatesTimes.generate_ulid()
    #   })

    # old_tagged_post =
    #   fake_post!(other_user, "public", %{
    #     post_content: %{name: "Old tagged", html_body: "Old content with #test_tag"},
    #     id: DatesTimes.past(45, :day) |> DatesTimes.generate_ulid()
    #   })

    # recent_untagged_post =
    #   fake_post!(other_user, "public", %{
    #     post_content: %{name: "Recent untagged", html_body: "Recent content without tag"},
    #     id: DatesTimes.now() |> DatesTimes.generate_ulid()
    #   })

    {:ok,
     %{
       user: user,
       other_user: other_user,
       today_post: today_post,
       yesterday_post: yesterday_post,
       three_days_ago_post: three_days_ago_post,
       week_ago_post: week_ago_post,
       month_post: month_post,
       old_post: old_post,
       year_ago_post: year_ago_post
       # recent_tagged_post: recent_tagged_post,
       # old_tagged_post: old_tagged_post,
       # recent_untagged_post: recent_untagged_post
     }}
  end

  # FIXME (regression from the filters-in-widget move): the final "All time" step doesn't widen
  # the window — an explicit `time_limit: 0` is dropped in the apply→set_filters→reload merge
  # (documented in detail in feed_filters_modal_test.exs "selecting All time shows all posts").
  @tag :fixme
  test "user can set time limit filters", %{
    user: user,
    today_post: today_post,
    old_post: old_post
  } do
    conn(user: user)
    |> visit("/feed")
    |> wait_async()
    # The advanced-filters editor expands inline from the customize widget and stays open
    # after applying, so filters are chained without re-opening.
    |> click_button("[data-role=open_modal]", "Advanced filters")

    # Set to "Today"
    |> choose("Today", exact: false)
    |> click_button("Apply filters")
    |> wait_async()
    |> assert_has_or_open_browser("[data-id=feed] article")
    |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
    |> refute_has_or_open_browser("[data-id=feed] article", text: "Post from 60 days ago")
    |> assert_has("button[aria-label='Remove filter: Today']")

    # Set to "This month"
    |> choose("This month", exact: false)
    |> click_button("Apply filters")
    |> wait_async()
    |> assert_has_or_open_browser("[data-id=feed] article")
    |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
    |> refute_has_or_open_browser("[data-id=feed] article", text: "Post from 60 days ago")
    |> assert_has("button[aria-label='Remove filter: This month']")

    # Set to "All time"
    |> choose("All time", exact: false)
    |> click_button("Apply filters")
    |> wait_async()
    |> assert_has_or_open_browser("[data-id=feed] article")
    |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
    |> assert_has("[data-id=feed] article", text: "Post from 60 days ago")
  end

  # FIXME (regression from the filters-in-widget move): applying "This month" doesn't widen the
  # window beyond the 7-day default — the month-old post stays hidden, i.e. the applied
  # time_limit doesn't survive the apply→set_filters→reload merge (same family as the
  # "All time" regression documented in feed_filters_modal_test.exs).
  @tag :fixme
  test "respects time filters", %{
    user: user,
    today_post: today_post,
    month_post: month_post,
    old_post: old_post
  } do
    conn(user: user)
    |> visit("/feed/local")

    # Select Month filter
    |> wait_async()
    |> click_button("[data-role=open_modal]", "Advanced filters")
    |> choose("This month", exact: false)
    |> click_button("Apply filters")
    |> wait_async()
    |> assert_has_or_open_browser("[data-id=feed] article")
    |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
    |> assert_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
    |> refute_has_or_open_browser("[data-id=feed] article", text: "Post from 60 days ago")
  end

  describe "time limit feed filters:" do
    @tag :skip
    # FIXME: time filter pagination count mismatch with ULID-based timestamps
    test "applies different time limit filters correctly", %{
      user: user,
      today_post: today_post,
      week_ago_post: week_ago_post,
      month_post: month_post,
      year_ago_post: year_ago_post
    } do
      # Test with Day filter
      conn(user: user)
      |> visit("/feed/local")
      # |> PhoenixTest.open_browser()
      # Select Day from dropdown
      |> click_link("Today")
      |> assert_has_or_open_browser("[data-id=feed] article")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Week-old content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Year-old content")
      |> assert_has("label", text: "Today")

      # Test with Week filter

      |> click_link("This week")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Week-old content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Year-old content")
      |> assert_has("label", text: "This week")

      # Test with Month filter

      |> click_link("This month")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Week-old content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Year-old content")
      |> assert_has("label", text: "This month")

      # Test with Year filter

      |> click_link("This year")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Week-old content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Year-old content")
      |> assert_has("label", text: "This year")

      # Test with All Time filter (should show everything)

      # Select All time from dropdown

      |> click_link("All time")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Today's post content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Week-old content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Month-old content")
      |> assert_has_or_open_browser("[data-id=feed] article", text: "Year-old content")
      |> assert_has("label", text: "All time")
    end

    #  do we want to show time limit on hashtag page?
    @tag :todo
    test "combines time limit with other filters", %{
      user: user,
      recent_tagged_post: recent_tagged_post,
      old_tagged_post: old_tagged_post,
      recent_untagged_post: recent_untagged_post
    } do
      # Apply both time limit and hashtag filters
      conn(user: user)
      |> visit("/hashtag/test_tag")
      # Select Month from dropdown
      |> click_link("This month")
      |> wait_async()
      # Should show recent tagged post but not old tagged or untagged posts
      |> assert_has("[data-id=feed] article", text: "Recent content with #test_tag")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Old content with #test_tag")
      |> refute_has_or_open_browser("[data-id=feed] article", text: "Recent content without tag")
      |> assert_has("label", text: "This month")
    end
  end
end
