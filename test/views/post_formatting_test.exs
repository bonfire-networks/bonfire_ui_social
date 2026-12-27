# SPDX-License-Identifier: AGPL-3.0-only
defmodule Bonfire.UI.Social.PostFormattingTest do
  @moduledoc """
  A post's page keeps the paragraphs and line breaks it was written with, the same ones Mastodon-API apps and other fediverse servers get (see `Bonfire.Social.MastoApi.StatusFormattingTest`).
  """
  use Bonfire.UI.Social.ConnCase, async: false

  alias Bonfire.Posts

  @moduletag :ui

  # two paragraphs, with a single line break (as the composer writes Shift+Enter) in the first
  @body "I wonder what it would take to\\\nimplement this as an extension?\n\nI feel like this would be really cool for community instances."

  setup do
    account = fake_account!()
    me = fake_user!(account)

    {:ok, conn: conn(user: me, account: account), me: me}
  end

  test "the post page keeps the paragraphs and the single line break", %{conn: conn, me: me} do
    {:ok, post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: @body}},
        boundary: "public"
      )

    conn
    |> visit("/post/#{post.id}")
    |> assert_has("[data-id=object_body] p", count: 2)
    |> assert_has("[data-id=object_body] p:first-of-type br", count: 1)
    |> assert_has("[data-id=object_body] br", count: 1)
  end

  test "a post sent from the composer keeps its line breaks in the federated and Mastodon API content",
       %{conn: conn, me: me} do
    Process.put(:federating, true)

    conn
    |> visit("/feed/local")
    |> PhoenixTest.unwrap(fn view ->
      view
      |> Phoenix.LiveViewTest.element("#smart_input_form")
      # the Markdown the composer submits, ending in a newline
      |> Phoenix.LiveViewTest.render_submit(%{
        "post" => %{"post_content" => %{"html_body" => @body <> "\n"}}
      })
    end)
    |> wait_async()

    assert %{edges: [post]} = Posts.list_by(me, current_user: me)

    # control: what is stored is still Markdown with a single line break, so the `<br>` asserted below comes from rendering it
    post = Bonfire.Common.Repo.maybe_preload(post, :post_content)
    assert post.post_content.html_body =~ "take to\\\nimplement this"

    # publishing from the composer federates by itself
    assert {:ok, object} = ActivityPub.Object.get_cached(pointer: post.id)
    federated = object.data["content"]

    api =
      Phoenix.ConnTest.build_conn()
      |> Plug.Conn.put_req_header("accept", "application/json")
      |> Phoenix.ConnTest.get("/api/v1/statuses/#{post.id}")
      |> Phoenix.ConnTest.json_response(200)

    for content <- [federated, api["content"]] do
      assert content =~
               ~r{<p>I wonder what it would take to<br ?/?>implement this as an extension\?</p>},
             "content was: #{inspect(content)}"
    end
  end

  test "the article page keeps the paragraphs and the single line break", %{conn: conn, me: me} do
    article =
      Bonfire.Articles.Fake.fake_article!(me, "public", %{
        post_content: %{name: "Formatting", html_body: @body}
      })

    conn
    |> visit("/post/#{article.id}")
    |> assert_has("[data-id=object_body] p", count: 2)
    |> assert_has("[data-id=object_body] br", count: 1)
  end

  test "the post page keeps an empty line between paragraphs", %{conn: conn, me: me} do
    {:ok, post} =
      Posts.publish(
        current_user: me,
        # as the composer writes an empty paragraph
        post_attrs: %{post_content: %{html_body: "First.\n\n<br />\n\nSecond."}},
        boundary: "public"
      )

    conn
    |> visit("/post/#{post.id}")
    |> assert_has("[data-id=object_body] p", count: 2)
    |> assert_has("[data-id=object_body] br", count: 1)
  end
end
