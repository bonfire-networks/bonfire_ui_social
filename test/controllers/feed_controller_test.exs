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

  # a feed reader lists a subscribed feed by its title and shows its description, both from the feed's preset (here `:local`)
  test "a named feed has its preset's name and description, in rss and atom" do
    rss = conn() |> get("/feed/local/feed.rss") |> response(200)
    assert rss =~ "<title>Local</title>"
    assert rss =~ "<description>Posts and conversations from people on this server.</description>"

    atom = conn() |> get("/feed/local/feed.atom") |> response(200)
    assert atom =~ "<title>Local</title>"
    assert atom =~ "<subtitle>Posts and conversations from people on this server.</subtitle>"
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

  describe "an item's content in the rss feed" do
    # what a feed reader sees once the XML is decoded one time
    defp decoded_description(body) do
      [_, description] = Regex.run(~r{<description>(.*?)</description>}s, body)

      description
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")
      |> String.replace("&quot;", "\"")
      |> String.replace("&amp;", "&")
    end

    test "of a local post written in markdown is HTML, not escaped HTML" do
      author = fake_user!()

      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{
            post_content: %{html_body: "**bold** and a [link](https://example.com)"}
          },
          boundary: "public"
        )

      body =
        conn()
        |> get("/feed/user_activities/#{author.character.username}/feed.rss")
        |> response(200)

      description = decoded_description(body)

      assert description =~ "<strong>bold</strong>"
      refute description =~ "&lt;"
    end

    test "of a local post written in HTML is HTML, not escaped HTML" do
      author = fake_user!()

      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: "<p>local <strong>bold</strong></p>"}},
          boundary: "public"
        )

      body =
        conn()
        |> get("/feed/user_activities/#{author.character.username}/feed.rss")
        |> response(200)

      description = decoded_description(body)

      assert description =~ "<strong>bold</strong>"
      refute description =~ "&lt;"
    end

    test "of a remote post stored as HTML is HTML, not escaped HTML" do
      actor = "https://mocked.local/users/karen"

      Tesla.Mock.mock(fn %{method: :get, url: ^actor} ->
        Tesla.Mock.json(Bonfire.Federate.ActivityPub.Simulate.actor_json(actor))
      end)

      {:ok, remote} = Bonfire.Federate.ActivityPub.Simulate.fake_remote_user(actor)

      {:ok, _} =
        Posts.publish(
          current_user: remote,
          post_attrs: %{post_content: %{html_body: "<p>remote <strong>bold</strong></p>"}},
          boundary: "public"
        )

      body =
        conn()
        |> get("/feed/user_activities/#{remote.character.username}/feed.rss")
        |> response(200)

      description = decoded_description(body)

      assert description =~ "<strong>bold</strong>"
      refute description =~ "&lt;"
    end
  end

  describe "an entry's content in the atom feed" do
    # what a feed reader sees once the XML is decoded one time
    defp decoded_atom_content(body) do
      [_, content] = Regex.run(~r{<content type="html">(.*?)</content>}s, body)

      content
      |> String.replace("&lt;", "<")
      |> String.replace("&gt;", ">")
      |> String.replace("&quot;", "\"")
      |> String.replace("&amp;", "&")
    end

    defp atom_body(username) do
      conn()
      |> get("/feed/user_activities/#{username}/feed.atom")
      |> response(200)
    end

    test "of a local post written in markdown is HTML, not escaped HTML" do
      author = fake_user!()

      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{
            post_content: %{html_body: "**bold** and a [link](https://example.com)"}
          },
          boundary: "public"
        )

      content = decoded_atom_content(atom_body(author.character.username))

      assert content =~ "<strong>bold</strong>"
      refute content =~ "&lt;"
    end

    test "of a local post written in HTML is HTML, not escaped HTML" do
      author = fake_user!()

      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: "<p>local <strong>bold</strong></p>"}},
          boundary: "public"
        )

      content = decoded_atom_content(atom_body(author.character.username))

      assert content =~ "<strong>bold</strong>"
      refute content =~ "&lt;"
    end

    test "of a remote post stored as HTML is HTML, not escaped HTML" do
      actor = "https://mocked.local/users/karen"

      Tesla.Mock.mock(fn %{method: :get, url: ^actor} ->
        Tesla.Mock.json(Bonfire.Federate.ActivityPub.Simulate.actor_json(actor))
      end)

      {:ok, remote} = Bonfire.Federate.ActivityPub.Simulate.fake_remote_user(actor)

      {:ok, _} =
        Posts.publish(
          current_user: remote,
          post_attrs: %{post_content: %{html_body: "<p>remote <strong>bold</strong></p>"}},
          boundary: "public"
        )

      content = decoded_atom_content(atom_body(remote.character.username))

      assert content =~ "<strong>bold</strong>"
      refute content =~ "&lt;"
    end
  end

  describe "a remote post's unsafe HTML in a feed" do
    setup do
      actor = "https://mocked.local/users/karen"

      Tesla.Mock.mock(fn %{method: :get, url: ^actor} ->
        Tesla.Mock.json(Bonfire.Federate.ActivityPub.Simulate.actor_json(actor))
      end)

      {:ok, _} = ActivityPub.Actor.get_cached_or_fetch(ap_id: actor)
      {:ok, remote} = Bonfire.Me.Users.by_ap_id(actor)

      # the incoming note carries the unsafe markup, so what the feed shows went through the real ingest
      unsafe = "<p onclick=\"alert(2)\">ok</p><script>alert(1)</script>"
      note_id = "#{actor}/statuses/unsafe-#{System.unique_integer([:positive])}"
      public = "https://www.w3.org/ns/activitystreams#Public"

      note = %{
        "@context" => "https://www.w3.org/ns/activitystreams",
        "type" => "Note",
        "id" => note_id,
        "attributedTo" => actor,
        "to" => [public],
        "cc" => [],
        "content" => unsafe,
        "published" => DateTime.to_iso8601(DateTime.utc_now())
      }

      assert {:ok, _} =
               ActivityPub.Federator.Transformer.handle_incoming(%{
                 "@context" => "https://www.w3.org/ns/activitystreams",
                 "type" => "Create",
                 "id" => note_id <> "/activity",
                 "actor" => actor,
                 "to" => [public],
                 "cc" => [],
                 "object" => note
               })

      # the control: what arrived was unsafe, so a feed free of it was made safe on the way in
      assert note["content"] =~ "<script"
      assert {:ok, %{pointer_id: pointer_id}} = ActivityPub.Object.get_cached(ap_id: note_id)
      assert is_binary(pointer_id), "the note was not stored as a post"

      {:ok, remote: remote}
    end

    for {format, pattern} <- [
          {"rss", ~S{<description>(.*?)</description>}},
          {"atom", ~S{<content type="html">(.*?)</content>}}
        ] do
      test "is sanitized in the #{format} feed", %{remote: remote} do
        body =
          conn()
          |> get("/feed/user_activities/#{remote.character.username}/feed.#{unquote(format)}")
          |> response(200)

        [_, content] = Regex.run(Regex.compile!(unquote(pattern), "s"), body)

        decoded =
          content
          |> String.replace("&lt;", "<")
          |> String.replace("&gt;", ">")
          |> String.replace("&quot;", "\"")
          |> String.replace("&amp;", "&")

        # the positive first, so an empty content cannot pass the refutes below
        assert decoded =~ "<p"
        assert decoded =~ "ok</p>"
        refute decoded =~ "<script"
        refute decoded =~ "onclick"
      end
    end
  end

  test "a local markdown link with a script URL is not live in the rss item" do
    author = fake_user!()

    {:ok, _} =
      Posts.publish(
        current_user: author,
        post_attrs: %{post_content: %{html_body: "[x](javascript:alert(1)) and **bold**"}},
        boundary: "public"
      )

    body =
      conn()
      |> get("/feed/user_activities/#{author.character.username}/feed.rss")
      |> response(200)

    # the positive first, so an empty feed cannot pass the refute below
    assert decoded_description(body) =~ "<strong>bold</strong>"
    refute body =~ "javascript:"
  end

  test "a summary holding HTML cannot add markup to the rss item" do
    author = fake_user!()

    {:ok, _} =
      Posts.publish(
        current_user: author,
        post_attrs: %{
          post_content: %{
            summary: "<p>warning</p><script>alert(1)</script>",
            html_body: "the body"
          }
        },
        boundary: "public"
      )

    body =
      conn()
      |> get("/feed/user_activities/#{author.character.username}/feed.rss")
      |> response(200)

    # the positive first, so an empty feed cannot pass the refute below
    assert body =~ "the body"
    refute body =~ "<script"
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

  describe "a feed that is about one character" do
    # `user_activities` is scoped by the character in the URL: with none, or none that exists, there is nothing to show, so a 404 before the feed is loaded
    for format <- ["rss", "atom"] do
      test "with no character in the #{format} URL is a 404, as a guest" do
        assert error =
                 assert_raise(Bonfire.Fail, fn ->
                   get(conn(), "/feed/user_activities/feed.#{unquote(format)}")
                 end)

        assert Plug.Exception.status(error) == 404
      end

      test "with no character in the #{format} URL is a 404, signed in" do
        account = fake_account!()
        me = fake_user!(account)

        assert error =
                 assert_raise(Bonfire.Fail, fn ->
                   get(
                     conn(user: me, account: account),
                     "/feed/user_activities/feed.#{unquote(format)}"
                   )
                 end)

        assert Plug.Exception.status(error) == 404
      end

      test "of a character that does not exist, as #{format}, is a 404" do
        assert error =
                 assert_raise(Bonfire.Fail, fn ->
                   get(
                     conn(),
                     "/feed/user_activities/no_such_character_here/feed.#{unquote(format)}"
                   )
                 end)

        assert Plug.Exception.status(error) == 404
      end
    end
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
