defmodule Bonfire.UI.Social.NotificationsFeedTest do
  @moduledoc "The notifications feed a reader subscribes to, with the user's token, holds what the notifications page holds."
  use Bonfire.UI.Social.ConnCase, async: false

  import Bonfire.Posts.Fake, only: [fake_post!: 3]
  import PhoenixTest

  alias Bonfire.Posts
  alias Bonfire.Common.Settings
  alias Bonfire.Social.Notifications
  alias Bonfire.UI.Social.FeedController
  alias Bonfire.UI.Social.NotificationPreferencesLive

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)
    other = fake_user!(fake_account!())

    mine = fake_post!(me, "public", %{post_content: %{html_body: "my own original post"}})

    {:ok, _} =
      Posts.publish(
        current_user: other,
        post_attrs: %{
          post_content: %{html_body: "a reply to me from B"},
          reply_to_id: mine.id
        },
        boundary: "public"
      )

    {:ok, _} =
      Posts.publish(
        current_user: other,
        post_attrs: %{
          post_content: %{html_body: "a mention of me from B @#{me.character.username}"}
        },
        boundary: "public"
      )

    {:ok, _} =
      Posts.publish(
        current_user: other,
        post_attrs: %{post_content: %{html_body: "an unrelated public post by B"}},
        boundary: "public"
      )

    {:ok, account: account, me: me, other: other, mine: mine}
  end

  defp page_html(me, account) do
    conn(user: me, account: account)
    |> visit("/notifications")
    |> wait_async()
    |> Map.fetch!(:view)
    |> Phoenix.LiveViewTest.render()
  end

  defp feed_body(me, format \\ "rss") do
    path = FeedController.feed_path(format, :notifications, %{}, current_user: me)
    conn() |> get(path) |> response(200)
  end

  @texts [
    "my own original post",
    "a reply to me from B",
    "a mention of me from B",
    "an unrelated public post by B"
  ]

  defp shown(html), do: for(t <- @texts, html =~ t, do: t)

  test "the loader scopes to my notifications by name, as an atom or a string", %{me: me} do
    for name <- [:notifications, "notifications"] do
      for filters <- [%{}, %{sort_by: nil}] do
        edges = Bonfire.Social.FeedLoader.feed(name, filters, current_user: me, limit: 20).edges

        assert length(edges) == 2, "#{inspect(name)} #{inspect(filters)}: #{length(edges)} edges"
      end
    end
  end

  test "the feed with a token holds exactly what the notifications page holds", %{
    me: me,
    account: account
  } do
    page =
      conn(user: me, account: account)
      |> visit("/notifications")
      |> wait_async()
      |> Map.fetch!(:view)
      |> Phoenix.LiveViewTest.render()

    on_page = shown(page)

    # the positive first: the page shows the reply and the mention, and not the unrelated post
    assert "a reply to me from B" in on_page
    assert "a mention of me from B" in on_page
    refute "an unrelated public post by B" in on_page

    for format <- ["rss", "atom"] do
      path = FeedController.feed_path(format, :notifications, %{}, current_user: me)
      assert path =~ "token="

      conn = conn() |> get(path)
      assert conn.assigns.current_user.id == me.id, "the token did not load the user"
      body = response(conn, 200)

      assert shown(body) == on_page,
             "the #{format} feed shows #{inspect(shown(body))} but the page shows #{inspect(on_page)}"
    end
  end

  describe "this user's switches" do
    test "a category they hid is left out of the feed as of the page", ctx do
      %{me: me, account: account, other: other, mine: mine} = ctx
      {:ok, _} = Bonfire.Social.Boosts.boost(other, mine)

      # the positive first: the boost notifies, naming my original post, on the page and in the feed
      assert "my own original post" in shown(page_html(me, account))
      assert "my own original post" in shown(feed_body(me))

      me =
        Settings.put(Notifications.show_in_centre_key(:boost), false, current_user: me)
        |> current_user()

      on_page = shown(page_html(me, account))
      refute "my own original post" in on_page
      assert shown(feed_body(me)) == on_page
    end

    test "the grouping switch groups the feed's notifications as the page does", ctx do
      %{me: me, account: account, other: other, mine: mine} = ctx
      # a second reply to the same post, which grouping shows as one row with the first
      {:ok, _} =
        Bonfire.Posts.publish(
          current_user: fake_user!(fake_account!()),
          post_attrs: %{
            post_content: %{html_body: "another reply to me from C"},
            reply_to_id: mine.id
          },
          boundary: "public"
        )

      loaded = fn filters ->
        length(
          Bonfire.Social.FeedLoader.feed(:notifications, filters, current_user: me, limit: 20).edges
        )
      end

      assert loaded.(%{show_objects_only_once: true}) < loaded.(%{show_objects_only_once: false}),
             "the loader itself groups nothing here (#{loaded.(%{show_objects_only_once: true})} grouped, #{loaded.(%{show_objects_only_once: false})} not), so this is not a case for the feed"

      count = fn body -> length(String.split(body, "<item>")) - 1 end
      ungrouped = count.(feed_body(me))

      me =
        Settings.put(NotificationPreferencesLive.display_setting_key(:group), true,
          current_user: me
        )
        |> current_user()

      session = conn(user: me, account: account) |> visit("/notifications") |> wait_async()
      assert live_assigns(session)[:feed_filters] |> e(:show_objects_only_once, nil) == true

      assert count.(feed_body(me)) < ungrouped,
             "the feed still holds #{ungrouped} entries with grouping on"
    end
  end
end
