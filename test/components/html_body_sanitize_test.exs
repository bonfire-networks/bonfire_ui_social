defmodule Bonfire.UI.Social.HtmlBodySanitizeTest do
  @moduledoc "A body that starts with HTML is sanitized when shown, whatever was stored."
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui

  alias Bonfire.Posts

  setup do
    account = fake_account!()
    me = fake_user!(account)
    conn = conn(user: me, account: account)

    {:ok, conn: conn, me: me}
  end

  test "a local post stored with a script after its first paragraph shows no script", %{
    conn: conn,
    me: me
  } do
    {:ok, post} =
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "placeholder"}},
        boundary: "public"
      )

    # publishing sanitizes the body, so set the unsafe one directly, as a body that got stored without it
    {1, _} =
      Bonfire.Common.Repo.update_all(
        Ecto.Query.from(p in Bonfire.Data.Social.PostContent, where: p.id == ^post.id),
        set: [html_body: "<p onclick=\"alert(2)\">ok shown</p><script>alert(1)</script>"]
      )

    conn
    |> visit("/post/#{id(post)}")
    |> assert_has("article", text: "ok shown")
    |> refute_has("article script")
    |> refute_has("article [onclick]")
  end
end
