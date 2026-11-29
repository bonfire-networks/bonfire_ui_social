defmodule Bonfire.UI.Social.WidgetTrendingDomIdsTest do
  @moduledoc "The dashboard shows a post in its \"Top discussions\" widget and in the feed beside it at once, so the two cards must not share DOM ids (the browser warns, and LiveView patches whichever it finds first)."
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  doctest Bonfire.UI.Social.WidgetTrendingDiscussionsLive, only: [card_id: 1]

  test "a trending post that is also in the dashboard feed doesn't repeat DOM ids" do
    Process.put([:bonfire, :feed_live_update_many_preload_mode], :inline)

    account = fake_account!()
    me = fake_user!(account)
    reset_trending_discussions_cache(me)

    post =
      Bonfire.Posts.Fake.fake_post!(me, "public", %{
        post_content: %{html_body: "trending and in my feed"}
      })

    # top discussions lists only posts with at least one reply; this one is by someone I don't follow, so it isn't in my feed
    Bonfire.Posts.Fake.fake_post!(fake_user!(), "public", %{
      post_content: %{html_body: "a reply"},
      reply_to_id: post.id
    })

    # the dashboard's feed is off unless the user turns it on
    {:ok, %{__context__: %{current_user: me}}} =
      Bonfire.Common.Settings.put([Bonfire.Web.Views.DashboardLive, :include, :feed], true,
        current_user: me
      )

    # a feed my public post is in: with none chosen, the widget shows the first of my feeds, which in some flavours is My groups
    {:ok, %{__context__: %{current_user: me}}} =
      Bonfire.Common.Settings.put([Bonfire.UI.Social.WidgetFeedLive, :feed], :local,
        current_user: me
      )

    {:ok, view, _html} = live(conn(user: me, account: account), "/dashboard")
    html = render_async(view)

    doc = Floki.parse_document!(html)

    assert [_ | _] =
             Floki.find(doc, "[data-id=trending_discussions] [data-object_id='#{id(post)}']"),
           "control: in the widget"

    assert length(Floki.find(doc, "article[data-object_id='#{id(post)}']")) > 1,
           "control: in the feed as well"

    duplicates =
      doc
      |> Floki.attribute("[id]", "id")
      |> Enum.frequencies()
      |> Enum.filter(fn {_id, count} -> count > 1 end)

    assert duplicates == []
  end
end
