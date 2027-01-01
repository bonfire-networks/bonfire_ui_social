defmodule Bonfire.UI.Social.ActivityCW.Test do
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui
  alias Bonfire.Social.Fake
  alias Bonfire.Social.Boosts
  alias Bonfire.Social.Likes
  alias Bonfire.Social.Graph.Follows
  alias Bonfire.Posts

  import Tesla.Mock

  doctest Bonfire.UI.Social.Activity.NoteLive,
    import: true,
    only: [reply_context_in?: 1, reply_parent?: 2]

  doctest Bonfire.UI.Social.Activity.MediaLive, import: true, only: [count_files: 1]

  setup do
    account = fake_account!()
    me = fake_user!(account)
    alice = fake_user!(account)

    conn = conn(user: me, account: account)

    mock_global(fn
      %{method: :get, url: "https://example.com/elixir-phoenix"} ->
        %Tesla.Env{status: 200, body: "<title>Web Title Test</title>"}

      env ->
        ActivityPub.Test.HttpRequestMock.request(env)
    end)

    {:ok, conn: conn, account: account, alice: alice, me: me}
  end

  test "content warning hides text content behind CW toggle",
       %{conn: conn, me: me} do
    html_body = "epic html message"
    cw = "new cw"

    attrs = %{
      sensitive: true,
      post_content: %{
        html_body: html_body,
        summary: cw
      }
    }

    {:ok, _post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

    conn
    |> visit("/feed/local")
    # CW text is displayed
    |> assert_has("[data-role=cw]", text: cw)
    # Body text is in the DOM but inside a hidden wrapper
    |> assert_has("[data-id=activity_note] div.hidden", text: html_body)
    # Show button is visible
    |> assert_has(".show_more_toggle_action", text: "Show")
  end

  test "the warning's button names itself and says what the author wrote", %{conn: conn, me: me} do
    {:ok, _post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{
          sensitive: true,
          post_content: %{html_body: "hidden lunch", summary: "Food"}
        },
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has("[data-id=activity_note] button", text: "Content Warning")
    |> assert_has("[data-id=activity_note] button [data-role=cw]", text: "Food")
  end

  test "the post above a reply says its warning without a button, and keeps its text hidden",
       %{conn: conn, me: me, alice: alice} do
    {:ok, parent} =
      Posts.publish(
        current_user: alice,
        post_attrs: %{
          sensitive: true,
          post_content: %{html_body: "hidden parent text", summary: "parent warning"}
        },
        boundary: "public"
      )

    {:ok, _reply} =
      Posts.publish(
        current_user: me,
        post_attrs: %{
          reply_to_id: parent.id,
          post_content: %{html_body: "a reply in the open"}
        },
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has("article.replied [data-role=cw]", text: "Content Warning: parent warning")
    # what Translate acts on: the author's words, not the label
    |> assert_has("article.replied [data-role=cw] .translatable",
      text: "parent warning",
      exact: true
    )
    |> assert_has("article.replied div.hidden", text: "hidden parent text")
    |> refute_has("article.replied .show_more_toggle_action")
    # a reply doesn't inherit the warning unless it has its own
    |> assert_has("[data-id=activity_note]", text: "a reply in the open")
  end

  test "the warning's own Show opens the media too, and says how many files it hides",
       %{conn: conn, me: me} do
    {:ok, _post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{
          sensitive: true,
          post_content: %{html_body: "post with image", summary: "sensitive image"},
          uploaded_media: [Fake.upload_media(:images, me)]
        },
        boundary: "public"
      )

    for conn <- [conn, conn()] do
      conn
      |> visit("/feed/local")
      |> assert_has("[data-role=cw]", text: "sensitive image")
      |> assert_has("[data-role=cw_label]", text: "1 media file")
      |> assert_has("button[onclick] .show_more_toggle_action", text: "Show")
      |> assert_has("div.hidden[id^=cw_media_] [data-id=article_media]")
      # its Hide also stops what plays
      |> assert_has("button[onclick*='#cw_media_'][onclick*='.pause()'] .show_more_toggle_action")
      # no second button to press
      |> refute_has("[data-role=media_cover]")
    end
  end

  test "sensitive media with no text can still be opened", %{conn: conn, me: me} do
    {:ok, _post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{sensitive: true, uploaded_media: [Fake.upload_media(:images, me)]},
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has("div.hidden[id^=cw_media_] [data-id=article_media]")
    |> assert_has("[data-role=cw]", text: "1 media file", count: 1)
    |> assert_has(".show_more_toggle_action", text: "Show", count: 1)
    |> refute_has("article", text: "This content is not available")
  end

  test "\"Hide media\" covers media that has no warning, with its own button", %{
    conn: conn,
    me: me
  } do
    Process.put([:bonfire_ui_social, Bonfire.UI.Social.Activity.MediaLive, :hide], true)

    {:ok, _post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{
          post_content: %{html_body: "an ordinary photo"},
          uploaded_media: [Fake.upload_media(:images, me)]
        },
        boundary: "public"
      )

    for conn <- [conn, conn()] do
      conn
      |> visit("/feed/local")
      |> assert_has("button[data-role=media_cover]", text: "Media Hidden")
      |> assert_has("div.hidden[id$=_media] img")
      |> assert_has("div.hidden[data-role=covered_media] button[onclick*='.pause()']",
        text: "Hide"
      )
      |> refute_has("[data-role=cw]")
    end
  end

  test "a sensitive article has one warning, on its own page too", %{conn: conn, me: me} do
    {:ok, article} =
      Bonfire.Articles.publish(
        current_user: me,
        post_attrs: %{
          sensitive: true,
          post_content: %{name: "A title", summary: "article warning", html_body: "article text"}
        },
        boundary: "public"
      )

    conn
    |> visit("/post/#{article.id}")
    |> assert_has(".show_more_toggle_action", count: 1)
  end

  test "a sensitive article in a feed says its warning once, and its Show opens the excerpt", %{
    conn: conn,
    me: me
  } do
    {:ok, _article} =
      Bonfire.Articles.publish(
        current_user: me,
        post_attrs: %{
          sensitive: true,
          post_content: %{name: "A title", summary: "article warning", html_body: "article text"}
        },
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has("[data-role=cw]", text: "article warning", count: 1)
    |> refute_has("[data-id=activity_article]", text: "article warning")
    # what Show toggles (`CWLive`)
    |> assert_has("[data-id=activity_article] .hidden[id^=content_]", text: "article text")
  end

  test "an article with only a summary shows it in a feed, with no warning", %{conn: conn, me: me} do
    {:ok, _article} =
      Bonfire.Articles.publish(
        current_user: me,
        post_attrs: %{
          post_content: %{name: "A title", summary: "article summary", html_body: "article text"}
        },
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has("[data-id=activity_article] [data-role=summary]:not(.hidden)",
      text: "article summary"
    )
    |> refute_has("[data-role=cw]")
  end

  @tag :skip
  # FIXME: ap_instance table missing service_actor_uri column (needs migration)
  test "content warning hides link previews behind CW toggle",
       %{conn: conn, me: me} do
    html_body = "Check out https://example.com/elixir-phoenix"
    cw = "link cw"

    attrs = %{
      sensitive: true,
      post_content: %{
        html_body: html_body,
        summary: cw
      }
    }

    {:ok, _post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

    conn
    |> visit("/feed/local")
    |> wait_async()
    # CW text is displayed
    |> assert_has("[data-role=cw]", text: cw)
    # Link preview exists but is hidden behind the CW toggle
    |> assert_has_or_open_browser("[data-id=media_link]")
    |> assert_has("div.hidden [data-id=media_link]")
  end

  test "content warning hides quoted posts behind CW toggle",
       %{conn: conn, me: me} do
    # Create a post to quote
    {:ok, original} =
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "original post"}},
        boundary: "public"
      )

    original_url = Bonfire.Common.URIs.canonical_url(original, preload_if_needed: true)

    # Create a post with CW that quotes the original (include URL in body to create quote tag)
    attrs = %{
      sensitive: true,
      post_content: %{
        html_body: "quoting with cw #{original_url}",
        summary: "quote cw"
      }
    }

    {:ok, _post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

    conn
    |> visit("/feed/local")
    # CW text is displayed
    |> assert_has("[data-role=cw]", text: "quote cw")
    # Quoted post is hidden (inside a wrapper with hidden class)
    |> assert_has("div.hidden .quote-preview")
  end

  test "a quoted post shows its author's subject",
       %{conn: conn, me: me} do
    {:ok, original} =
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "original post"}},
        boundary: "public"
      )

    original_url = Bonfire.Common.URIs.canonical_url(original, preload_if_needed: true)

    {:ok, _quote_post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "quoting #{original_url}"}},
        boundary: "public"
      )

    conn
    |> visit("/feed/local")
    |> assert_has(".quote-preview")
    |> assert_has(".quote-preview [data-role=subject]", text: me.profile.name)
    |> refute_has(".quote-preview [data-role=no_subject]")
  end

  test "a quoted post with CW shows its own CW overlay",
       %{conn: conn, me: me} do
    # Create a post with CW
    {:ok, sensitive_post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{
          sensitive: true,
          post_content: %{html_body: "hidden content", summary: "trigger warning"}
        },
        boundary: "public"
      )

    sensitive_url = Bonfire.Common.URIs.canonical_url(sensitive_post, preload_if_needed: true)

    # Create a post that quotes the sensitive post (without its own CW)
    attrs = %{
      post_content: %{html_body: "look at this quote #{sensitive_url}"}
    }

    {:ok, _post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

    conn
    |> visit("/feed/local")
    # The quoting post text is visible
    |> assert_has("[data-id=activity_note]", text: "look at this quote")
    # The quoted post has its own CW toggle
    |> assert_has(".quote-preview [data-role=cw]", text: "trigger warning")
  end
end
