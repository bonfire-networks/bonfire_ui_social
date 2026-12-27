defmodule Bonfire.UI.Social.WidgetsPreviewTest do
  @moduledoc "A post opened as a preview from a dashboard widget shows its author's avatar, as on its own page."
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  alias Bonfire.Social.Pins

  setup do
    Process.put(:federating, false)
    Process.put([:bonfire, :feed_live_update_many_preload_mode], :inline)

    account = fake_account!()
    me = fake_user!(account)
    admin = fake_admin!(fake_account!())
    author = fake_user!(fake_account!())

    {:ok, post} =
      Bonfire.Posts.publish(
        current_user: author,
        post_attrs: %{post_content: %{html_body: "widget post to preview"}},
        boundary: "public"
      )

    Pins.pin(admin, post, :instance)

    # top discussions lists only posts with at least one reply
    {:ok, _} =
      Bonfire.Posts.publish(
        current_user: fake_user!(fake_account!()),
        post_attrs: %{post_content: %{html_body: "a reply"}, reply_to_id: post.id},
        boundary: "public"
      )

    Pins.list_spotlight_activities(cache: :reset)
    on_exit(fn -> Pins.list_spotlight_activities(cache: :reset) end)
    reset_trending_discussions_cache(me)

    {:ok, conn: conn(user: me, account: account), author: author}
  end

  for {name, widget} <- [
        {"Top discussions", "[data-id=trending_discussions]"},
        {"Spotlight", "[data-id=instance_pinned_widget]"}
      ] do
    test "#{name}: a card opens a preview with the author's avatar", %{
      conn: conn,
      author: author
    } do
      widget = unquote(widget)

      conn
      |> visit("/dashboard")
      |> wait_async()
      |> assert_has(widget, text: "widget post to preview")
      |> unwrap(fn view ->
        # the event the client hook pushes on a click
        view
        |> with_target("#{widget} [id*='open_preview']")
        |> render_hook("open", %{})

        render(view)
      end)
      |> assert_has("#preview_content", text: "widget post to preview")
      |> assert_has("#preview_content [data-id=subject_avatar][data-subject-id='#{author.id}']")
    end
  end
end
