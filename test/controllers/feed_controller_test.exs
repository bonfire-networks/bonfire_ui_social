defmodule Bonfire.UI.Social.FeedControllerTest do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"

  alias Bonfire.Posts

  test "serves the local feed as atom" do
    user = fake_user!()

    {:ok, post} =
      Posts.publish(
        current_user: user,
        post_attrs: %{post_content: %{html_body: "an atom feed entry"}},
        boundary: "public"
      )

    # assert the precondition separately: if the activity never reached the :local feed, fail here (naming the cause) rather than further down on an empty XML document, which can't tell a publishing/boundary problem apart from a rendering one
    assert Bonfire.Social.FeedLoader.feed_contains?(:local, post),
           "the published post is missing from the :local feed, so the feed data is at fault rather than the atom rendering"

    conn = get(conn(), "/feed/local/feed.atom")

    assert conn.status == 200
    assert [content_type] = get_resp_header(conn, "content-type")
    assert content_type =~ "application/atom+xml"
    assert response(conn, 200) =~ "an atom feed entry"
  end

  for format <- ["rss", "atom"] do
    test "a person's #{format} feed holds their posts, and not somebody else's" do
      author = fake_user!()
      somebody_else = fake_user!()

      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: "written by the author"}},
          boundary: "public"
        )

      {:ok, _} =
        Posts.publish(
          current_user: somebody_else,
          post_attrs: %{post_content: %{html_body: "written by somebody else"}},
          boundary: "public"
        )

      body =
        conn()
        |> get("/feed/user_activities/#{author.character.username}/feed.#{unquote(format)}")
        |> response(200)

      # the positive first, so an empty feed cannot pass the refute below
      assert body =~ "written by the author"
      refute body =~ "written by somebody else"
    end
  end

  test "an unknown feed name renders a 404 instead of crashing (was: uncaught throw :not_found)" do
    # Bonfire.Fail implements Plug.Exception, so in prod it renders a 404 page;
    # in tests the raise surfaces wrapped with the 404 plug_status
    assert error =
             assert_raise(Bonfire.Fail, fn ->
               get(conn(), "/feed/no_such_feed_preset/feed.atom")
             end)

    assert Plug.Exception.status(error) == 404
  end

  describe "an `after` cursor in the URL" do
    setup do
      {:ok, post} =
        Posts.publish(
          current_user: fake_user!(),
          post_attrs: %{post_content: %{html_body: "a paginated feed entry"}},
          boundary: "public"
        )

      {:ok, post: post}
    end

    # the positive first, so the 400s below cannot come from every cursor being refused
    test "that fits the feed's sort serves the page", %{post: post} do
      assert conn() |> get("/feed/local/feed.atom?after=#{post.id}") |> response(200)
    end

    # the shape of a cursor from a feed sorted by likes, which `:local` (sorted by id) cannot use
    test "from another sort gets a 400 instead of crashing (was: ArgumentError)", %{post: post} do
      cursor =
        Paginator.Cursor.encode(%{{:activity, :like_count, :object_count} => 1, id: post.id})

      assert error =
               assert_raise(Bonfire.Fail, fn ->
                 get(conn(), "/feed/local/feed.atom?after=#{cursor}")
               end)

      assert Plug.Exception.status(error) == 400
    end

    # the feed links in the UI carry the feed's `sort_by` and `after` together (`FeedController.feed_path/3`), so the cursor of a feed sorted by likes has to page that same sort
    # likes run opposite to date order, so a feed still sorted by date cannot pass. Both posts are liked, since a feed sorted by likes leaves out posts with none
    test "with the `sort_by` it was made under pages that sort", %{post: most_liked} do
      [liker, other_liker] = [fake_user!(), fake_user!()]

      {:ok, less_liked} =
        Posts.publish(
          current_user: liker,
          post_attrs: %{post_content: %{html_body: "a newer entry with fewer likes"}},
          boundary: "public"
        )

      {:ok, _} = Bonfire.Social.Likes.like(liker, most_liked)
      {:ok, _} = Bonfire.Social.Likes.like(other_liker, most_liked)
      {:ok, _} = Bonfire.Social.Likes.like(other_liker, less_liked)

      body = conn() |> get("/feed/local/feed.atom?sort_by=like_count") |> response(200)

      # by date the newer post would come first
      assert {most_liked_at, _} = :binary.match(body, "a paginated feed entry")
      assert {less_liked_at, _} = :binary.match(body, "a newer entry with fewer likes")
      assert most_liked_at < less_liked_at

      # the cursor the first page would end on if it held only the most liked post
      cursor =
        Paginator.Cursor.encode(%{
          {:activity, :like_count, :object_count} => 2,
          id: most_liked.id
        })

      body =
        conn()
        |> get("/feed/local/feed.atom?sort_by=like_count&after=#{cursor}")
        |> response(200)

      assert body =~ "a newer entry with fewer likes"
      refute body =~ "a paginated feed entry"
    end

    test "that cannot be decoded gets a 400 instead of crashing (was: ArgumentError)" do
      assert error =
               assert_raise(Bonfire.Fail, fn ->
                 get(conn(), "/feed/local/feed.atom?after=not-a-cursor!!")
               end)

      assert Plug.Exception.status(error) == 400
    end
  end
end
