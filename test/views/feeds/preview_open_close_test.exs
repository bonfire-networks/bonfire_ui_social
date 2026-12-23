defmodule Bonfire.UI.Social.PreviewOpenClose.Test do
  @moduledoc """
  Opening a post from a feed into the preview (`Bonfire.UI.Common.PreviewContentLive`) and closing it, pushing the events the client hook pushes.
  """
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui
  use Bonfire.Common.E

  alias Bonfire.Posts

  setup do
    account = fake_account!()
    me = fake_user!(account)
    conn = conn(user: me, account: account)

    {:ok, conn: conn, me: me}
  end

  defp publish!(user, body) do
    {:ok, post} =
      Posts.publish(
        current_user: user,
        post_attrs: %{post_content: %{html_body: body}},
        boundary: "public"
      )

    post
  end

  # the post's `OpenModalLive` wrapper, whose id ends in `open_preview_<object id>`
  defp open_preview(view, post) do
    view
    |> with_target(~s([id$="open_preview_#{id(post)}"]))
    |> render_hook("open", %{"previous_url" => "/feed/local", "previous_scroll" => 0})

    # content and layout arrive as messages handled after the event
    render(view)
  end

  defp close_preview(view) do
    view |> with_target("#preview_content") |> render_hook("close", %{})
    render(view)
  end

  defp preview_html(view), do: view |> element("#preview_content") |> render()

  test "the tapped post's content shows in the preview, not the loader", %{conn: conn, me: me} do
    post = publish!(me, "previewed post body")
    {:ok, view, _html} = live(conn, "/feed/local")

    open_preview(view, post)

    assert preview_html(view) =~ "previewed post body"
    refute preview_html(view) =~ "Loading..."
  end

  test "closing clears the preview, so the next post opened never shows the last one",
       %{conn: conn, me: me} do
    first = publish!(me, "first previewed post")
    {:ok, view, _html} = live(conn, "/feed/local")

    open_preview(view, first)
    # control: it was showing
    assert preview_html(view) =~ "first previewed post"

    close_preview(view)

    refute preview_html(view) =~ "first previewed post"
  end

  test "a patch navigation that hides the preview clears it too", %{conn: conn, me: me} do
    post = publish!(me, "previewed then patched away")
    {:ok, view, _html} = live(conn, "/feed/local")

    open_preview(view, post)
    # control: it was showing
    assert preview_html(view) =~ "previewed then patched away"

    render_patch(view, "/feed/local?patched=1")

    refute preview_html(view) =~ "previewed then patched away"
  end

  test "the feed preferences keep what was chosen while a thread is open", %{conn: conn, me: me} do
    post = publish!(me, "previewed after a choice")
    {:ok, view, _html} = live(conn, "/feed/local")

    widget = "[data-id=secondary_sidebar_widgets] [data-id=widget_customize_feed]"

    chosen =
      "#{widget} [data-role=feed_order_option][phx-value-feed_order=oldest][aria-pressed=true]"

    view
    |> element("#{widget} [data-role=feed_order_option][phx-value-feed_order=oldest]")
    |> render_click()

    render(view)
    # control: the choice applied, and the post is still listed
    assert has_element?(view, chosen)
    assert has_element?(view, ~s([id$="open_preview_#{id(post)}"]))

    open_preview(view, post)

    # threads load without their widgets in tests, so send them as `Threads.LiveHandler.load_thread_maybe_async/3` does
    send(
      view.pid,
      {:assign,
       preview_sidebar_widgets: [
         users: [secondary: [{Bonfire.UI.Social.WidgetParticipantsLive, [participants: [me]]}]]
       ]}
    )

    render(view)
    # control: the thread's own widgets took over the sidebar
    assert has_element?(
             view,
             "[data-id=secondary_sidebar_widgets] #widget_participants_list_wrapper"
           )

    close_preview(view)

    refute has_element?(
             view,
             "[data-id=secondary_sidebar_widgets] #widget_participants_list_wrapper"
           )

    assert has_element?(view, chosen)
    refute has_element?(view, "#{widget}[inert]")
  end
end
