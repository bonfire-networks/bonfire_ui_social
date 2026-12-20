defmodule Bonfire.UI.Social.PostHistoryTest do
  @moduledoc "The version history page of a post: lists the versions of an edited post, and says so for one never edited."
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui

  import Bonfire.Posts.Fake, only: [fake_post!: 3]

  alias Bonfire.Social.PostContents

  setup do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, me: me, conn: conn(user: me, account: account)}
  end

  test "shows the previous version of an edited post", %{conn: conn, me: me} do
    post = fake_post!(me, "public", %{post_content: %{html_body: "history original body"}})
    {:ok, _} = PostContents.edit(me, post.id, %{html_body: "history updated body"})

    conn
    |> visit("/post/#{post.id}/history")
    |> wait_async()
    |> assert_has("[data-id=main_section]", text: "history original body")
  end

  test "says a post that was never edited is not edited", %{conn: conn, me: me} do
    post = fake_post!(me, "public", %{post_content: %{html_body: "history never edited"}})

    conn
    |> visit("/post/#{post.id}/history")
    |> wait_async()
    |> assert_has("[data-id=main_section]", text: "Not edited")
  end

  test "a path word in place of a post id is a not found", %{conn: conn} do
    assert_error_sent(404, fn -> get(conn, "/post/not-an-id/history") end)
  end
end
