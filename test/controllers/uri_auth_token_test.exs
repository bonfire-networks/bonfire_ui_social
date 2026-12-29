defmodule Bonfire.UI.Social.URIAuthTokenTest do
  @moduledoc "A `?token=` on the feed routes (Atom, RSS, ics) and the Markdown export routes signs a reader in without a session cookie: feed readers send none. Tokens are signed for one feed name and, for a URL about one subject or object, for it too; rotating a name ends its older tokens."
  use Bonfire.UI.Social.ConnCase, async: false

  import Bonfire.Posts.Fake, only: [fake_post!: 3]

  alias Bonfire.Me.Auth.URIAuthToken

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, account: account, me: me}
  end

  # the `:my` feed is for signed-in users only, so a guest cannot see the entry
  defp my_post!(me) do
    {:ok, post} =
      Bonfire.Posts.publish(
        current_user: me,
        post_attrs: %{post_content: %{html_body: "an entry of my own feed"}},
        boundary: "public"
      )

    assert Bonfire.Social.FeedLoader.feed_contains?(:my, post, current_user: me),
           "the post is missing from the `:my` feed, so the data is at fault rather than the token"

    post
  end

  defp guest_refused?(path) do
    assert_raise(Bonfire.Fail, fn -> get(conn(), path) end)
    true
  end

  for format <- ["atom", "rss"] do
    describe "the #{format} feed" do
      test "a token loads the feed as that user", %{me: me} do
        my_post!(me)
        path = "/feed/my/feed.#{unquote(format)}"

        assert guest_refused?(path)

        body = conn() |> get(path <> "?token=" <> URIAuthToken.sign(me, "my")) |> response(200)
        assert body =~ "an entry of my own feed"
      end

      test "a token signed for another feed is refused", %{me: me} do
        my_post!(me)

        assert_raise(Bonfire.Fail, fn ->
          get(
            conn(),
            "/feed/my/feed.#{unquote(format)}?token=" <> URIAuthToken.sign(me, "local")
          )
        end)
      end

      test "a bad token gets the guest's answer, not an error page", %{me: me} do
        my_post!(me)

        # a public feed answers a guest, so does with a bad token
        assert conn() |> get("/feed/local/feed.#{unquote(format)}?token=garbage") |> response(200)

        # a feed for signed-in users refuses a guest, so does with a bad token
        assert_raise(Bonfire.Fail, fn ->
          get(conn(), "/feed/my/feed.#{unquote(format)}?token=garbage")
        end)
      end
    end
  end

  describe "the ics feed" do
    if !Bonfire.Common.Extend.extension_enabled?(:bonfire_gatherings),
      do: @tag(skip: "the calendar format is in `bonfire_gatherings`")

    test "a token loads the calendar as that user", %{me: me} do
      assert_raise(Bonfire.Fail, fn -> get(conn(), "/feed/my/feed.ics") end)

      conn = get(conn(), "/feed/my/feed.ics?token=" <> URIAuthToken.sign(me, "my"))
      assert ["text/calendar" <> _] = get_resp_header(conn, "content-type")
      assert response(conn, 200) =~ "BEGIN:VCALENDAR"
    end
  end

  describe "a feed of a subject (the param in its URL)" do
    # a post only this instance's users read, so only a token's user sees it
    setup %{me: me} do
      other = fake_user!(fake_account!())

      for {user, text} <- [{me, "local post by A"}, {other, "local post by B"}] do
        {:ok, _} =
          Bonfire.Posts.publish(
            current_user: user,
            post_attrs: %{post_content: %{html_body: text}},
            boundary: "local"
          )
      end

      {:ok,
       a_path: "/feed/user_activities/#{me.character.username}/feed.atom",
       b_path: "/feed/user_activities/#{other.character.username}/feed.atom",
       a: me.character.username}
    end

    test "a token for a subject loads the user on that subject's URL", ctx do
      refute conn() |> get(ctx.a_path) |> response(200) =~ "local post by A"

      body =
        conn()
        |> get(ctx.a_path <> "?token=" <> URIAuthToken.sign(ctx.me, "user_activities", ctx.a))
        |> response(200)

      assert body =~ "local post by A"
    end

    test "the same token on another subject's URL gets the guest's answer", ctx do
      token = URIAuthToken.sign(ctx.me, "user_activities", ctx.a)

      # the positive first
      assert conn() |> get(ctx.a_path <> "?token=" <> token) |> response(200) =~ "local post by A"

      refute conn() |> get(ctx.b_path <> "?token=" <> token) |> response(200) =~ "local post by B"
    end

    test "a token with no subject is refused on a URL with one", ctx do
      refute conn()
             |> get(ctx.a_path <> "?token=" <> URIAuthToken.sign(ctx.me, "user_activities"))
             |> response(200) =~ "local post by A"
    end

    test "rotating the feed name refuses the older tokens of every subject", ctx do
      old = URIAuthToken.sign(ctx.me, "user_activities", ctx.a)
      assert {:ok, _} = URIAuthToken.rotate(ctx.me, "user_activities")

      refute conn() |> get(ctx.a_path <> "?token=" <> old) |> response(200) =~ "local post by A"

      new = URIAuthToken.sign(ctx.me, "user_activities", ctx.a)
      assert conn() |> get(ctx.a_path <> "?token=" <> new) |> response(200) =~ "local post by A"
    end
  end

  describe "rotating" do
    setup %{me: me} do
      my_post!(me)
      {:ok, path: "/feed/my/feed.atom"}
    end

    test "that feed's token ends the older ones, and a new one works", %{me: me, path: path} do
      old = URIAuthToken.sign(me, "my")
      assert conn() |> get(path <> "?token=" <> old) |> response(200)

      assert {:ok, _} = URIAuthToken.rotate(me, "my")

      assert_raise(Bonfire.Fail, fn -> get(conn(), path <> "?token=" <> old) end)
      assert conn() |> get(path <> "?token=" <> URIAuthToken.sign(me, "my")) |> response(200)
    end

    test "another feed's token leaves it working", %{me: me, path: path} do
      token = URIAuthToken.sign(me, "my")
      assert {:ok, _} = URIAuthToken.rotate(me, "local")
      assert conn() |> get(path <> "?token=" <> token) |> response(200)
    end

    test "all of them ends every feed's older tokens, and a new one works", %{me: me, path: path} do
      old = URIAuthToken.sign(me, "my")
      assert {:ok, _} = URIAuthToken.rotate_all(me)

      assert_raise(Bonfire.Fail, fn -> get(conn(), path <> "?token=" <> old) end)
      assert conn() |> get(path <> "?token=" <> URIAuthToken.sign(me, "my")) |> response(200)
    end

    test "a password change leaves a token working", %{me: me, account: account, path: path} do
      token = URIAuthToken.sign(me, "my")
      assert {:ok, _} = Bonfire.Me.Accounts.revoke_other_sessions(account)
      assert conn() |> get(path <> "?token=" <> token) |> response(200)
    end
  end

  describe "resetting links from the settings pages" do
    import PhoenixTest

    setup %{me: me, account: account} do
      my_post!(me)

      {:ok, _} =
        Bonfire.Posts.publish(
          current_user: me,
          post_attrs: %{post_content: %{html_body: "local post by me"}},
          boundary: "local"
        )

      username = me.character.username
      my_path = "/feed/my/feed.atom"
      person_path = "/feed/user_activities/#{username}/feed.atom"

      {:ok,
       conn: conn(user: me, account: account),
       me: me,
       my_path: my_path,
       person_path: person_path,
       old_my: URIAuthToken.sign(me, "my"),
       old_person: URIAuthToken.sign(me, "user_activities", username)}
    end

    defp works?(path, token),
      do: conn() |> get(path <> "?token=" <> token) |> response(200) =~ "an entry of my own feed"

    defp person_works?(path, token),
      do: conn() |> get(path <> "?token=" <> token) |> response(200) =~ "local post by me"

    # "Reset links" asks first, in the modal
    defp reset_links(session) do
      session
      |> click_button("[data-role=reset_link]", "Reset links")
      |> click_button("[data-role=reset_confirm]", "Reset links")
    end

    # the token in the RSS link the open modal shows
    defp modal_rss_token(session) do
      session.view
      |> Phoenix.LiveViewTest.render()
      |> Floki.parse_document!()
      |> Floki.find("a[type='application/rss+xml']")
      |> Floki.attribute("href")
      |> List.first()
      |> URI.parse()
      |> Map.fetch!(:query)
      |> URI.decode_query()
      |> Map.fetch!("token")
    end

    test "the feed settings rows have no Reset link, but the settings page keeps Reset all",
         ctx do
      ctx.conn
      |> visit("/settings/user/feeds")
      |> wait_async()
      |> assert_has("#feed-preset-my")
      |> refute_has("[data-role^=reset_link_]")

      ctx.conn
      |> visit("/settings/user/bonfire_ui_me")
      |> wait_async()
      |> assert_has("button", text: "Reset all subscription links")
    end

    test "a feed's modal has Reset link, which ends that feed's older links only, and shows new ones",
         ctx do
      # the positive first: both work before
      assert works?(ctx.my_path, ctx.old_my)
      assert person_works?(ctx.person_path, ctx.old_person)

      session =
        ctx.conn
        |> visit("/settings/user/feeds")
        |> wait_async()
        |> click_button("#feed_subscribe_my_ [data-role=open_modal]", "Subscribe in external app")

      before_token = modal_rss_token(session)
      assert works?(ctx.my_path, before_token)

      session = reset_links(session)

      # the same open modal now has a new token, and the older one is refused
      after_token = modal_rss_token(session)
      assert after_token != before_token
      assert works?(ctx.my_path, after_token)

      # the feed's older link gets the guest's answer, another feed's still works
      assert_raise(Bonfire.Fail, fn -> get(conn(), ctx.my_path <> "?token=" <> ctx.old_my) end)
      assert person_works?(ctx.person_path, ctx.old_person)
    end

    # a reset and a pin are both saved in the person's settings, so one made from a stale copy would undo the other, and a link that was reset would work again
    for {place, path, open} <- [
          {"the feeds settings", "/settings/user/feeds", nil},
          {"the feed tabs' panel", "/feed/local", "#feed-tabs-manage button"}
        ] do
      test "pinning a feed before and after resetting links in #{place} keeps the pins and the reset",
           ctx do
        session = ctx.conn |> visit(unquote(path)) |> wait_async()
        session = if unquote(open), do: click_button(session, unquote(open), ""), else: session

        pinned = fn ->
          presets =
            Bonfire.UI.Social.FeedNavigation.list_presets(
              current_user: Bonfire.Me.Users.get_current(ctx.me.id)
            )

          for id <- [:bookmarks, :trending], do: presets[id][:exclude_from_nav] == false
        end

        [bookmarks?, trending?] = pinned.()
        assert works?(ctx.my_path, ctx.old_my)

        session =
          session
          |> click_button("#pin-feed-preset-bookmarks", "")
          |> click_button("#feed-preset-my [data-role=open_modal]", "Subscribe in external app")
          |> reset_links()

        assert_raise(Bonfire.Fail, fn -> get(conn(), ctx.my_path <> "?token=" <> ctx.old_my) end)
        assert pinned.() == [!bookmarks?, trending?]

        click_button(session, "#pin-feed-preset-trending", "")

        assert pinned.() == [!bookmarks?, !trending?]
        assert_raise(Bonfire.Fail, fn -> get(conn(), ctx.my_path <> "?token=" <> ctx.old_my) end)
      end
    end

    test "resetting a second feed's links from an older copy of the user keeps the first one's reset",
         ctx do
      assert {:ok, _} = URIAuthToken.rotate(ctx.me, "my")
      assert {:ok, _} = URIAuthToken.rotate(ctx.me, "local")

      assert_raise(Bonfire.Fail, fn -> get(conn(), ctx.my_path <> "?token=" <> ctx.old_my) end)
    end

    test "\"Keep links\" in a feed's modal leaves its links working", ctx do
      session =
        ctx.conn
        |> visit("/settings/user/feeds")
        |> wait_async()
        |> click_button("#feed_subscribe_my_ [data-role=open_modal]", "Subscribe in external app")

      token = modal_rss_token(session)

      session =
        session
        |> click_button("[data-role=reset_link]", "Reset links")
        |> assert_has("[data-role=reset_confirm]")
        |> click_button("[data-role=reset_cancel]", "Keep links")
        |> refute_has("[data-role=reset_confirm]")
        |> assert_has("[data-role=reset_link]")

      # each render signs a new token, so the links' text differs, but the older ones still work
      assert works?(ctx.my_path, modal_rss_token(session))
      assert works?(ctx.my_path, token)
      assert works?(ctx.my_path, ctx.old_my)
    end

    test "a person's modal has Reset link, which ends the person's, group's and topic's links",
         ctx do
      session =
        ctx.conn
        |> visit("/@#{ctx.me.character.username}")
        |> click_button(
          "[id^=feed_subscribe_user_activities_] [data-role=open_modal]",
          "Subscribe in external app"
        )

      before_token = modal_rss_token(session)
      assert person_works?(ctx.person_path, before_token)

      session = reset_links(session)

      refute person_works?(ctx.person_path, ctx.old_person)
      assert works?(ctx.my_path, ctx.old_my)

      after_token = modal_rss_token(session)
      assert after_token != before_token
      assert person_works?(ctx.person_path, after_token)
    end

    test "the settings page has Reset all subscription links, which ends every older link", ctx do
      ctx.conn
      |> visit("/settings/user/bonfire_ui_me")
      |> wait_async()
      |> click_button("Reset all subscription links")

      assert_raise(Bonfire.Fail, fn -> get(conn(), ctx.my_path <> "?token=" <> ctx.old_my) end)
      refute person_works?(ctx.person_path, ctx.old_person)

      # new ones work
      assert works?(ctx.my_path, URIAuthToken.sign(ctx.me, "my"))
    end
  end

  # a feed reader signs in with the link's token, so feeds that need a signed-in viewer can be subscribed to, except the sensitive ones
  describe "subscribing to a feed that needs a signed-in viewer" do
    import PhoenixTest

    test "its row in feed settings has a subscribe item, whose RSS link holds what the user bookmarked",
         %{me: me, account: account} do
      other = fake_user!(fake_account!())

      post =
        fake_post!(other, "public", %{post_content: %{html_body: "a post worth keeping"}})

      {:ok, _} = Bonfire.Social.Bookmarks.bookmark(me, post)

      session =
        conn(user: me, account: account)
        |> visit("/settings/user/feeds")
        |> wait_async()
        |> click_button(
          "#feed_subscribe_bookmarks_ [data-role=open_modal]",
          "Subscribe in external app"
        )

      rss_url =
        Phoenix.LiveViewTest.render(session.view)
        |> Floki.parse_document!()
        |> Floki.find("a[type='application/rss+xml'][href*='/feed/bookmarks/']")
        |> Floki.attribute("href")
        |> List.first()

      assert rss_url =~ "token="
      assert conn() |> get(rss_url) |> response(200) =~ "a post worth keeping"
    end

    test "the modal's RSS, Atom and calendar links carry one same token", %{
      me: me,
      account: account
    } do
      html =
        conn(user: me, account: account)
        |> visit("/settings/user/feeds")
        |> wait_async()
        |> click_button(
          "#feed_subscribe_bookmarks_ [data-role=open_modal]",
          "Subscribe in external app"
        )
        |> Map.fetch!(:view)
        |> Phoenix.LiveViewTest.render()
        |> Floki.parse_document!()

      # the modal has a calendar link only with the events extension
      calendar =
        if Bonfire.Common.Extend.extension_enabled?(:bonfire_gatherings),
          do: ["a[href^='webcal://'][href*='/feed/bookmarks/']"],
          else: []

      # only here is the `webcal:` item called this, not in the menu of `/events`
      if calendar != [],
        do: assert(html |> Floki.find("[data-role=add_ics]") |> Floki.text() =~ "This device")

      tokens =
        for selector <-
              [
                "a[type='application/rss+xml'][href*='/feed/bookmarks/']",
                "a[type='application/atom+xml'][href*='/feed/bookmarks/']"
              ] ++ calendar do
          href = html |> Floki.find(selector) |> Floki.attribute("href") |> List.first()
          assert href, "no link for #{selector}"
          URI.decode_query(URI.parse(href).query)["token"]
        end

      assert [token] = Enum.uniq(tokens)
      assert is_binary(token)
    end

    test "a sensitive feed's row has no subscribe item", %{
      me: me,
      account: account
    } do
      conn(user: me, account: account)
      |> visit("/settings/user/feeds")
      |> wait_async()
      # control: the row is there, and a subscribable row has its subscribe item
      |> assert_has("#feed-preset-my_flags")
      |> assert_has("#feed_subscribe_bookmarks_")
      |> refute_has("#feed_subscribe_my_flags_")
    end
  end

  describe "the token or the session, never both" do
    test "a token wins over a session, and the response is private", %{me: me, account: account} do
      my_post!(me)
      someone = fake_user!(fake_account!())

      conn =
        conn(user: someone, account: fake_account!())
        |> get("/feed/my/feed.atom?token=" <> URIAuthToken.sign(me, "my"))

      assert response(conn, 200) =~ "an entry of my own feed"
      assert conn.assigns.current_user.id == me.id
      assert ["private, no-store"] == get_resp_header(conn, "cache-control")
      _ = account
    end

    test "with no token the session works as before", %{me: me, account: account} do
      my_post!(me)

      conn = conn(user: me, account: account) |> get("/feed/my/feed.atom")

      assert response(conn, 200) =~ "an entry of my own feed"
      assert ["private, no-store"] == get_resp_header(conn, "cache-control")
    end

    test "a guest's public feed is not marked private", %{me: _me} do
      conn = get(conn(), "/feed/local/feed.atom")
      assert conn.status == 200
      refute ["private, no-store"] == get_resp_header(conn, "cache-control")
    end
  end

  describe "the Markdown export" do
    setup %{me: me} do
      # readable by this instance's users, not by a guest
      post = fake_post!(me, "local", %{post_content: %{html_body: "for this instance only"}})
      {:ok, post: post}
    end

    test "a token loads the user who may read it", %{me: me, post: post} do
      path = "/post/markdown/#{id(post)}"

      assert conn() |> get(path) |> response(404)

      conn = conn() |> get(path <> "?token=" <> URIAuthToken.sign(me, "markdown", id(post)))
      assert response(conn, 200) =~ "for this instance only"
      assert ["private, no-store"] == get_resp_header(conn, "cache-control")
    end

    test "a token signed for a feed is refused", %{me: me, post: post} do
      assert conn()
             |> get("/post/markdown/#{id(post)}?token=" <> URIAuthToken.sign(me, "my", id(post)))
             |> response(404)
    end

    test "a token is for the one object it was signed for", %{me: me, post: post} do
      other = fake_post!(me, "local", %{post_content: %{html_body: "another thread"}})
      token = URIAuthToken.sign(me, "markdown", id(post))

      assert conn() |> get("/post/markdown/#{id(post)}?token=" <> token) |> response(200)
      # another object's URL gets the guest's answer
      assert conn() |> get("/post/markdown/#{id(other)}?token=" <> token) |> response(404)
      # and so does a token with no object
      assert conn()
             |> get("/post/markdown/#{id(post)}?token=" <> URIAuthToken.sign(me, "markdown"))
             |> response(404)
    end

    test "rotating `markdown` ends the older tokens of every object", %{me: me, post: post} do
      other = fake_post!(me, "local", %{post_content: %{html_body: "another thread"}})
      old_a = URIAuthToken.sign(me, "markdown", id(post))
      old_b = URIAuthToken.sign(me, "markdown", id(other))

      assert {:ok, _} = URIAuthToken.rotate(me, "markdown")

      assert conn() |> get("/post/markdown/#{id(post)}?token=" <> old_a) |> response(404)
      assert conn() |> get("/post/markdown/#{id(other)}?token=" <> old_b) |> response(404)

      assert conn()
             |> get(
               "/post/markdown/#{id(other)}?token=" <>
                 URIAuthToken.sign(me, "markdown", id(other))
             )
             |> response(200)
    end
  end
end
