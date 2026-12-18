defmodule Bonfire.UI.Social.Feeds.PubSub.Test do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui
  alias Bonfire.Social.Fake
  alias Bonfire.Social.Boosts
  alias Bonfire.Social.Likes
  alias Bonfire.Social.Graph.Follows
  alias Bonfire.Social.Markers
  alias Bonfire.Posts

  setup do
    me = fake_user!("meee")
    alice = fake_user!("alice")

    conn = conn(user: me)

    {:ok, conn: conn, alice: alice, me: me}
  end

  test "new post appears in the local feed in real time", %{conn: conn, alice: alice} do
    # Open the local feed as a user
    conn = visit(conn, "/feed/local")

    # The content for the new post
    new_post_content = "This is a live post in the local feed"

    # Post as another user in a separate process (simulate another tab/session)
    Task.start(fn ->
      # :timer.sleep(500) # Give the feed time to subscribe?
      Posts.publish(
        current_user: alice,
        post_attrs: %{post_content: %{html_body: new_post_content}},
        boundary: "public"
      )
    end)

    # Wait for the new post to appear via PubSub
    conn
    |> assert_has_or_open_browser("[data-id=object_body]", text: new_post_content, timeout: 3000)
  end

  test "new public post appears in the public feed in real time", %{conn: conn, alice: alice} do
    conn = visit(conn, "/feed/public")

    new_post_content = "This is a live post in the public feed"

    Task.start(fn ->
      Posts.publish(
        current_user: alice,
        post_attrs: %{post_content: %{html_body: new_post_content}},
        boundary: "public"
      )
    end)

    conn
    |> assert_has_or_open_browser("[data-id=object_body]", text: new_post_content, timeout: 3000)
  end

  test "new post appears in a profile feed in real time", %{
    conn: conn,
    alice: alice
  } do
    # Open Alice's profile feed as myself
    conn = visit(conn, "/user/#{alice.id}")

    new_post_content = "This is a live post from alice"

    # Post as Alice in a separate process
    Task.start(fn ->
      Bonfire.Posts.publish(
        current_user: alice,
        post_attrs: %{post_content: %{html_body: new_post_content}},
        boundary: "public"
      )
    end)

    conn
    |> assert_has_or_open_browser("[data-id=object_body]", text: new_post_content, timeout: 3000)
  end

  test "new reply appears in a thread feed in real time", %{conn: conn, alice: alice} do
    # Alice creates a thread
    {:ok, %{id: thread_id} = post} =
      Bonfire.Posts.publish(
        current_user: alice,
        post_attrs: %{post_content: %{html_body: "Thread root"}},
        boundary: "public"
      )

    # Visit the thread page as Alice (adjust path as needed)
    conn = visit(conn, "/post/#{thread_id}")

    reply_content = "This is a live reply in the thread"

    # Post a reply as Alice in a separate process
    Task.start(fn ->
      Bonfire.Posts.publish(
        current_user: alice,
        post_attrs: %{
          post_content: %{html_body: reply_content},
          reply_to: thread_id
        },
        boundary: "public"
      )
    end)

    conn
    |> assert_has_or_open_browser("[data-id=object_body]", text: reply_content, timeout: 3000)
  end

  test "own new post appears directly in feed without requiring 'show fresh' click", %{
    conn: conn,
    me: me
  } do
    conn = visit(conn, "/feed/local")

    new_post_content = "My own post should appear immediately"

    Task.start(fn ->
      Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: new_post_content}},
        boundary: "public"
      )
    end)

    conn
    |> assert_has_or_open_browser("[data-id=object_body]", text: new_post_content, timeout: 3000)
    |> refute_has("[id=show_fresh]")
  end

  test "jumping back to the top drops any saved reading position", %{
    conn: conn,
    alice: alice,
    me: me
  } do
    stale_cursor = Needle.ULID.generate()
    Markers.save_reading_position(me, "local", stale_cursor)

    # the shortcut is always rendered on a page feed — its hook decides when to reveal it, and
    # until then it stays `inert` so it is never a focus stop nobody can see
    conn = visit(conn, "/feed/local") |> assert_has("[data-id=jump_to_top][inert]")

    new_post_content = "A live post worth jumping back up for"

    Task.start(fn ->
      Posts.publish(
        current_user: alice,
        post_attrs: %{post_content: %{html_body: new_post_content}},
        boundary: "public"
      )
    end)

    conn =
      conn
      |> assert_has_or_open_browser("#show_fresh", text: "1 new activity", timeout: 3000)
      |> click_button("[data-id=jump_to_top]", "Back to the top")

    # the reader asked for the newest activities, so resuming from the old position is over
    refute Markers.get_reading_position(me, "local")

    conn
    |> assert_has("[data-id=object_body]", text: new_post_content)
    |> assert_has("[data-id=jump_to_top]", text: "Back to the top")
  end

  test "new boost appears in the local feed in real time with both booster and original creator",
       %{
         conn: conn,
         alice: alice,
         me: me
       } do
    # Alice creates a post first
    {:ok, post} =
      Bonfire.Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "my original post"}},
        boundary: "public"
      )

    # Open my feed
    conn = visit(conn, "/@alice")

    # alice boosts it in a separate process
    Task.start(fn ->
      Bonfire.Social.Boosts.boost(alice, post)
    end)

    # Wait for the boost to appear and check that both users are shown
    conn
    |> assert_has_or_open_browser("[data-id=object_body]",
      text: "my original post",
      timeout: 3000
    )
    # Should show the booster in SubjectMinimalLive
    |> assert_has_or_open_browser("[data-id=activity] [data-id=subject_name]", text: "alice")
    # Should show the original creator in SubjectLive  
    |> assert_has_or_open_browser("[data-id=activity] [data-id=subject_name]", text: "meee")
  end
end
