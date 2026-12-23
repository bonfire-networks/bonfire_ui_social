defmodule Bonfire.UI.Social.FeedsNavigation.Test do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui
  describe "feed navigation" do
    test "user can navigate between different feed types", %{} do
      account = fake_account!()
      user = fake_user!(account)

      conn(user: user, account: account)
      |> visit("/feed")
      |> click_link("#feed-tabs a", "Following")
      |> assert_path("/feed/my")
      |> wait_async()
      |> refute_has("[data-role=feed_source_toggle]")
      |> click_link("#feed-tabs a", "Explore")
      |> assert_path("/feed/explore")
      |> wait_async()
      |> refute_has("[data-role=feed_source_toggle]")
    end

    test "user can change ranking and return to chronological order" do
      session =
        conn(user: fake_user!())
        |> visit("/feed")
        |> wait_async()

      Enum.reduce(
        [
          {"Most replied", "reply_count"},
          {"Most boosted", "boost_count"},
          {"Most liked", "like_count"},
          {"Oldest first", "oldest"},
          {"Newest first", "newest"}
        ],
        session,
        fn {label, value}, session ->
          session
          |> click_button("[data-role=feed_order_option]", label)
          |> wait_async()
          |> assert_has(
            "[data-role=feed_order_option][phx-value-feed_order='#{value}'][aria-pressed=true]"
          )
        end
      )
    end

    test "with no top sections, Happening is inside Filters and not above them" do
      conn(user: fake_user!())
      |> visit("/feed/local")
      |> wait_async()
      |> refute_has("[data-role=feed_top_filters]")
      |> refute_has("[data-row=happening]")
      |> click_button("[data-role=open_modal]", "Filters")
      |> assert_has("[data-role=feed_advanced_filters_wrapper] [data-row=happening]")
    end

    test "the sort offers Soonest first only with a Happening filter set" do
      conn(user: fake_user!())
      |> visit("/feed/local")
      |> wait_async()
      # control: the other orders are there
      |> assert_has("[data-role=feed_order_option][phx-value-feed_order=oldest]")
      |> refute_has("[data-role=feed_order_option][phx-value-feed_order=starts_at]")
      |> click_button("[data-role=open_modal]", "Filters")
      |> unwrap(fn view ->
        view
        |> Phoenix.LiveViewTest.element("[data-row=happening] form[phx-change]")
        |> Phoenix.LiveViewTest.render_change(%{"happening" => "upcoming"})
      end)
      # the change applies at once; wait for the feed to reload
      |> wait_async()
      |> assert_has("[data-role=feed_order_option][phx-value-feed_order=starts_at]",
        text: "Soonest first"
      )
      |> click_button("[data-role=feed_order_option]", "Soonest first")
      |> wait_async()
      |> assert_has(
        "[data-role=feed_order_option][phx-value-feed_order=starts_at][aria-pressed=true]"
      )
    end
  end
end
