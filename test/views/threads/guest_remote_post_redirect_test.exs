defmodule Bonfire.UI.Social.GuestRemotePostRedirectTest do
  @moduledoc """
  A logged-out visitor (or a crawler) opening a remote post's page is sent to the post at its origin, as for remote profiles; a signed-in user sees it here.

  A guest has no LiveView socket, so their page is the static render: these tests GET it and read the response rather than `visit/2`, which connects a LiveView.
  """
  use Bonfire.UI.Social.ConnCase, async: true
  @moduletag :ui

  import Bonfire.Posts.Fake, only: [fake_post!: 3]

  setup do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, me: me, account: account}
  end

  defp remote_post!(me, canonical_uri) do
    post = fake_post!(me, "public", %{post_content: %{html_body: "<p>a remote post</p>"}})

    {:ok, _} =
      Bonfire.Federate.ActivityPub.Peered.save_canonical_uri(post, canonical_uri.(post))

    post
  end

  defp origin(post), do: "https://mocked.local/objects/#{id(post)}"

  test "a logged-out visitor sees a local post here", %{me: me} do
    post = fake_post!(me, "public", %{post_content: %{html_body: "<p>a local post</p>"}})

    assert html_response(get(conn(), "/post/#{id(post)}"), 200) =~ "a local post"
  end

  test "a signed-in user sees a remote post here", %{me: me, account: account} do
    post = remote_post!(me, &origin/1)

    conn(user: me, account: account)
    |> visit("/post/#{id(post)}")
    |> assert_has("article", text: "a remote post")
  end

  test "a logged-out visitor to a remote post is sent to its origin", %{me: me} do
    post = remote_post!(me, &origin/1)

    assert redirected_to(get(conn(), "/post/#{id(post)}"), 302) == origin(post)
  end

  test "a logged-out visitor to a remote post's discussion is sent to its origin", %{me: me} do
    post = remote_post!(me, &origin/1)

    assert redirected_to(get(conn(), "/discussion/#{id(post)}"), 302) == origin(post)
  end

  test "a logged-out visitor to a remote post's edit history is sent to its origin", %{me: me} do
    post = remote_post!(me, &origin/1)

    assert redirected_to(get(conn(), "/post/#{id(post)}/history"), 302) == origin(post)
  end
end
