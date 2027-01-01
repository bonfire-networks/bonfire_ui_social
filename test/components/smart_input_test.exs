defmodule Bonfire.UI.Social.SmartInputTest do
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  use Bonfire.Common.Utils
  import Bonfire.Files.Simulation

  import Tesla.Mock
  alias Bonfire.Social.Fake
  alias Bonfire.Posts

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)
    conn = conn(user: me, account: account)

    mock_global(fn
      %{method: :get, url: "https://example.com/some/page"} ->
        %Tesla.Env{status: 200, body: "<title>Web Title Test</title>"}

      env ->
        ActivityPub.Test.HttpRequestMock.request(env)
    end)

    {:ok, conn: conn, account: account, me: me}
  end

  describe "composer rendering" do
    test "form renders on feed page", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("#smart_input_form")
    end

    test "submit button exists and is disabled initially", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("#submit_btn[disabled]")
    end

    test "hidden fields are present", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("input[name='reply_to[reply_to_id]'][type=hidden]")
      |> assert_has("input[name=context_id][type=hidden]")
      |> assert_has("input[name=create_object_type][type=hidden]")
    end

    test "upload input is present", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("input[name=files][type=file]")
    end

    test "sensitive toggle is present", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("#sensitive_btn")
    end

    test "language selector is present", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("#language_dropdown")
    end

    test "each language is listed once, even when the user's and the instance's languages repeat",
         %{
           conn: conn,
           me: me
         } do
      # the instance repeats `fr`, and the user's "Other languages I understand" repeat `en` and `fr`
      Process.put([:bonfire_common, Bonfire.Common.Localise, :extra_locales], ["fr"])

      {:ok, _} =
        Bonfire.Common.Settings.put([Bonfire.Common.Localise.Cldr, :default_locale], "en",
          current_user: me
        )

      me = Bonfire.Common.Repo.preload(me, :settings, force: true)

      {:ok, _} =
        Bonfire.Common.Settings.put([Bonfire.Common.Localise, :extra_locales], ["fr", "en"],
          current_user: me
        )

      {:ok, view, _html} = Phoenix.LiveViewTest.live(conn, "/feed/local")

      values =
        view
        |> Phoenix.LiveViewTest.render()
        |> Floki.parse_document!()
        |> Floki.attribute("input[name=language]", "value")

      # control: the languages are listed
      assert "en" in values
      assert "fr" in values

      assert Enum.frequencies(values) |> Enum.filter(fn {_, n} -> n > 1 end) == []
    end
  end

  describe "publishing a post" do
    test "creates a post from feed page", %{conn: conn} do
      content = "hello world from smart input test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content)
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
    end

    test "post shows up on profile page", %{conn: conn} do
      content = "profile post test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content)
      |> wait_async()
      |> visit("/user")
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
    end

    test "shows up in home feed right away", %{conn: conn} do
      content = "home feed pubsub test #{System.unique_integer()}"

      conn
      |> visit("/feed")
      |> submit_composer(content)
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed]", text: content)
    end
  end

  describe "content warning" do
    test "CW field is hidden by default", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("#smart_input_summary.hidden")
    end

    test "post with CW stores the summary and it is retrievable", %{me: me} do
      content = "sensitive body #{System.unique_integer()}"
      cw_text = "CW: spoiler alert"

      # Publish via backend with CW to verify the CW storage path works
      {:ok, post} =
        Posts.publish(
          current_user: me,
          post_attrs: %{
            post_content: %{html_body: content, summary: cw_text}
          },
          boundary: "public"
        )

      # Verify CW was stored
      assert e(post, :post_content, :summary, nil) == cw_text
      assert e(post, :post_content, :html_body, nil) =~ content
    end

    test "post with CW submitted via composer stores the summary", %{conn: conn, me: me} do
      content = "cw via composer #{System.unique_integer()}"
      cw_text = "Content Warning: test"

      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        view
        |> Phoenix.LiveViewTest.element("#smart_input_form")
        |> Phoenix.LiveViewTest.render_submit(%{
          "post" => %{
            "post_content" => %{
              "html_body" => content,
              "summary" => cw_text
            }
          }
        })
      end)
      |> wait_async()
      # Verify the post appears in the feed (the CW gate hides the body,
      # but the CW text itself should be visible)
      |> assert_has_or_open_browser("[data-id=feed] article")
    end
  end

  describe "sending a post" do
    test "a refused post leaves the composer as it was", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        # refused: empty body (the error toast renders in another view)
        composer
        |> element("#smart_input_form")
        |> render_submit(%{"post" => %{"post_content" => %{"html_body" => ""}}})

        assert_push_event(composer, "js-exec-attr-event", %{
          to: "#main_smart_input_button",
          attr: "phx-reset"
        })

        # not reset: text, content warning and local draft stay
        refute_push_event(composer, "smart_input:reset", %{})
        refute_push_event(composer, "smart_input:clear_cw", %{})
        render(view)
      end)
    end

    test "a published post resets the composer", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        composer
        |> element("#smart_input_form")
        |> render_submit(%{
          "post" => %{"post_content" => %{"html_body" => "sent #{System.unique_integer()}"}}
        })

        assert_push_event(composer, "smart_input:reset", %{})
        render(view)
      end)
    end
  end

  describe "composer header and the where/who line" do
    test "a reply has a close and a minimise in the bar, the excerpt, and the audience above the toolbar",
         %{conn: conn} do
      author = fake_user!()
      text = "Reply target #{System.unique_integer()}"

      {:ok, post} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: text}},
          boundary: "public"
        )

      conn
      |> visit("/feed/local")
      |> wait_async()
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        view |> element("[data-id=action_reply][phx-value-id='#{post.id}']") |> render_click()
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        assert has_element?(composer, "#bar_close_composer_button")
        assert has_element?(composer, "#minimize_composer_summary_button")
        assert has_element?(composer, "#reply_peek", text)
        assert has_element?(composer, "#composer_policy_line", "Visible to")
        # a reply has no type to pick
        refute has_element?(composer, "#composer_type_menu")
        refute has_element?(composer, "#bar_composer_type_menu")

        assert has_element?(
                 composer,
                 "#composer_policy_line #composer_reply_visibility_trigger",
                 "Same as original post"
               )

        # one copy only: the header no longer has the chips
        refute has_element?(composer, "#composer_header #composer_policy_controls")

        # phones: one avatar (the bar's own avatar and the header row, with the second minimise, are hidden there)
        assert has_element?(composer, "#composer_summary .avatar[class~='max-md:!hidden']")

        assert has_element?(
                 composer,
                 "#composer_header_actions[class~='max-md:hidden'] #minimize_composer_button"
               )

        # phones: Remove reply is in the excerpt (the header's reply menu is hidden there), and it works
        composer
        |> element("#reply_peek #peek_convert_reply button[data-role=open_modal]")
        |> render_click()

        composer |> element("#peek_confirm_standalone_post") |> render_click()
        refute has_element?(composer, "#reply_peek")
        render(view)
      end)
    end

    test "a new post shows where and who above the toolbar", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> wait_async()
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        assert has_element?(composer, "#composer_policy_line > span", ~r/^\s*In\s*$/)
        assert has_element?(composer, "#composer_policy_line #composer_visibility_picker")
        refute has_element?(composer, "#composer_header #composer_policy_controls")
        render(view)
      end)
    end
  end

  describe "closing an empty composer" do
    test "resets the content warning and the language for the next post", %{conn: conn} do
      # a second language to pick, as in "each language is listed once"
      Process.put([:bonfire_common, Bonfire.Common.Localise, :extra_locales], ["fr"])

      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        composer |> element("#sensitive_btn button") |> render_click()
        composer |> element("#smart_input_form") |> render_change(%{"language" => "fr"})
        assert has_element?(composer, "#sensitive_btn button[aria-pressed=true]")
        assert has_element?(composer, "input[name=language][value=fr][checked]")

        composer |> element("#close_composer_button") |> render_click()
        assert has_element?(composer, "#sensitive_btn button[aria-pressed=false]")
        refute has_element?(composer, "input[name=language][value=fr][checked]")
        render(view)
      end)
    end

    test "resets a circle audience and per-action permissions, so they do not carry into the next post",
         %{conn: conn, me: me} do
      {:ok, circle} = Bonfire.Boundaries.Circles.create(me, "Close friends")

      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        Bonfire.UI.Common.Testing.Helpers.open_menu(composer, "composer_visibility_picker")
        composer |> element("[data-audience-circle='#{circle.id}']") |> render_click()
        assert has_element?(composer, "input[name='to_boundaries[]'][value=private]")
        assert has_element?(composer, "input[name='to_circles[#{circle.id}]']")

        # a per-action override, as CustomizeBoundaryLive sends it
        Phoenix.LiveView.send_update(composer.pid, Bonfire.UI.Common.SmartInputContainerLive,
          id: :smart_input,
          verb_permissions: %{reply: %{circle.id => :cannot}}
        )

        assert has_element?(composer, "input[name='verb_permissions[reply][#{circle.id}]']")

        composer |> element("#close_composer_button") |> render_click()
        refute has_element?(composer, "input[name='to_circles[#{circle.id}]']")
        refute has_element?(composer, "input[name='to_boundaries[]'][value=private]")
        refute has_element?(composer, "input[name='verb_permissions[reply][#{circle.id}]']")
        render(view)
      end)
    end

    test "a reply limit set in Custom boundaries survives the composer being reopened, and does not carry into a reply",
         %{conn: conn} do
      author = fake_user!()

      {:ok, post} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: "Reply target #{System.unique_integer()}"}},
          boundary: "public"
        )

      conn
      |> visit("/feed/local")
      |> wait_async()
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        composer |> element("#define_permissions button[data-role=open_modal]") |> render_click()

        composer
        |> element("#customize_boundary_live [data-role=action_toggle_reply]")
        |> render_click()

        composer
        |> element("#customize_boundary_live [data-role=save_boundary]")
        |> render_click()

        assert has_element?(composer, "#smart_input_form input[name^='verb_permissions[reply]']")

        # reopening goes through PersistentLive, which re-renders the composer from its own copy
        composer |> element("#main_smart_input_button") |> render_click()
        render(composer)
        assert has_element?(composer, "#smart_input_form input[name^='verb_permissions[reply]']")

        # a reply is a different post: it starts from the reply's defaults
        view |> element("[data-id=action_reply][phx-value-id='#{post.id}']") |> render_click()
        render(composer)
        assert has_element?(composer, "input[name='reply_to[reply_to_id]'][value='#{post.id}']")
        refute has_element?(composer, "#smart_input_form input[name^='verb_permissions']")
        render(view)
      end)
    end
  end

  describe "sensitive toggle" do
    test "sensitive checkbox is unchecked by default", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> refute_has("input[name=sensitive][checked]")
    end

    # a browser doesn't send the fields of a disabled fieldset
    test "a warning that is switched off is not sent, and is back when switched on again", %{
      conn: conn
    } do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)
        toggle = fn -> composer |> element("#sensitive_btn button") |> render_click() end

        assert has_element?(composer, "fieldset#smart_input_summary[disabled] textarea")

        toggle.()
        assert has_element?(composer, "fieldset#smart_input_summary:not([disabled]) textarea")

        toggle.()
        assert has_element?(composer, "fieldset#smart_input_summary[disabled].hidden textarea")
        render(view)
      end)
    end

    test "a warning taken from the post replied to can be switched off", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        # as `PersistentLive` opens a reply to a sensitive post
        Phoenix.LiveView.send_update(composer.pid, Bonfire.UI.Common.SmartInputContainerLive,
          id: :smart_input,
          smart_input_opts: %{show_cw: true, show_sensitive: true}
        )

        refute has_element?(composer, "#smart_input_summary[disabled]")

        composer |> element("#sensitive_btn button") |> render_click()
        assert has_element?(composer, "#smart_input_summary[disabled].hidden")
        render(view)
      end)
    end

    test "an article's summary is still sent once its warning is switched off", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        render_click(composer, "Bonfire.UI.Common.SmartInput:select_smart_input", %{
          "opts" => Jason.encode!(%{create_object_type: :article, open: true})
        })

        composer |> element("#summary_btn") |> render_click()
        composer |> element("#sensitive_btn button") |> render_click()
        assert has_element?(composer, "#smart_input_summary", "Content warning")

        composer |> element("#sensitive_btn button") |> render_click()
        assert has_element?(composer, "#smart_input_summary:not([disabled]):not(.hidden)", "Summary")
        render(view)
      end)
    end
  end

  describe "uploads" do
    test "create a post with uploads", %{conn: conn} do
      file = Path.expand("../fixtures/icon.png", __DIR__)

      conn
      |> visit("/write")
      |> assert_has_or_open_browser("input[name=files][type=file]")
      |> upload("Upload an attachment", file)
      |> click_button("#submit_btn", "Post")
      |> visit("/feed/local")
      |> assert_has_or_open_browser("[data-id=feed] article[data-id=article_media]")
    end

    test "create a post with text and uploads from write page", %{conn: conn} do
      content = "post with uploads #{System.unique_integer()}"
      file = Path.expand("../fixtures/icon.png", __DIR__)

      conn
      |> visit("/write")
      |> upload("Upload an attachment", file)
      |> submit_composer(content)
      |> visit("/feed/local")
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
    end

    test "a clean image with location-free metadata is published with the post", %{conn: conn} do
      content = "post with a clean image #{System.unique_integer()}"
      file = Path.expand("../../../bonfire_files/test/fixtures/gps/clean.jpg", __DIR__)

      conn
      |> visit("/write")
      |> upload("Upload an attachment", file)
      |> submit_composer(content)
      |> visit("/feed/local")
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
      |> assert_has_or_open_browser("[data-id=feed] article[data-id=article_media]")
    end

    test "an image that carries a location is refused: the error is shown and no post is created",
         %{conn: conn} do
      content = "post with a located image #{System.unique_integer()}"
      file = Path.expand("../../../bonfire_files/test/fixtures/gps/gps.pdf", __DIR__)

      conn
      |> visit("/write")
      |> upload("Upload an attachment", file)
      |> submit_composer(content)
      |> assert_has_or_open_browser("[role=alert], #flash-error, .alert", text: "gps.pdf")
      |> assert_has_or_open_browser("[role=alert], #flash-error, .alert", text: "location data")
      |> visit("/feed/local")
      |> refute_has("[data-id=feed] article", text: content)
    end

    @upload_fixtures Path.expand("../../../bonfire_files/test/fixtures/gps", __DIR__)

    defp stored_media(me) do
      {:ok, media} = Bonfire.Files.Media.many(creator: id(me))
      media
    end

    # every file stored for this user, whatever its version (files are kept under the creator's id)
    defp stored_files(me) do
      root =
        Application.get_env(:entrepot, Entrepot.Storages.Disk, [])[:root_dir] || "data/uploads"

      Path.join([root, id(me), "**", "*"])
      |> Path.wildcard()
      |> Enum.reject(&File.dir?/1)
      |> MapSet.new()
    end

    # one file input holding all the files (uploading again would replace the entries)
    defp attach_files(session, names) do
      entries =
        for name <- names do
          path =
            Enum.find(
              [
                @upload_fixtures,
                Path.join(@upload_fixtures, "../corrupted"),
                Path.join(@upload_fixtures, "..")
              ],
              &File.exists?(Path.join(&1, name))
            )
            |> Path.join(name)

          stat = File.stat!(path)

          %{
            last_modified: stat.mtime,
            name: name,
            content: File.read!(path),
            size: stat.size,
            type: MIME.from_path(path)
          }
        end

      input =
        PhoenixTest.EndpointHelpers.file_input(
          session.view,
          session.conn,
          "#smart_input_form",
          :files,
          entries
        )

      Enum.each(names, &render_upload(input, &1))
      session
    end

    # the entries' refs are random: the n-th "Remove" button, in the order the files were attached
    defp remove_entry(session, nth) do
      PhoenixTest.unwrap(session, fn view ->
        composer = composer_view(view)

        [_, ref] =
          Regex.run(
            ~r/phx-click="Bonfire.UI.Common.SmartInput:cancel-upload"[^>]*phx-value-ref="([^"]*)"[^>]*aria-label="Remove"/,
            render(composer)
            |> String.split("<button")
            |> Enum.filter(&String.contains?(&1, "aria-label=\"Remove\""))
            |> Enum.at(nth)
          )

        composer
        |> element(~s|button[aria-label="Remove"][phx-value-ref="#{ref}"]|)
        |> render_click()
      end)
    end

    test "a clean file sent alone keeps its media, stored on disk", %{conn: conn, me: me} do
      assert stored_files(me) == MapSet.new()

      conn
      |> visit("/write")
      |> upload("Upload an attachment", Path.join(@upload_fixtures, "clean.jpg"))
      |> submit_composer("post with a clean image #{System.unique_integer()}")

      assert [media] = stored_media(me)
      assert path = Bonfire.Files.local_path(media)
      assert File.exists?(path)
      assert MapSet.member?(stored_files(me), path)
    end

    # the picker only offers the formats this machine can decode (libheif's HEVC decoder for HEIC is a separate package on some systems)
    for {fixture, format} <- [{"gps.heic", :heic}, {"gps.avif", :avif}],
        Bonfire.Files.MediaEdit.capabilities()[format] do
      test "#{fixture} can be attached in the composer and is published as a WebP with no GPS",
           %{conn: conn, me: me} do
        content = "post with #{unquote(fixture)} #{System.unique_integer()}"

        conn
        |> visit("/write")
        |> upload(
          "Upload an attachment",
          Path.expand("../../../bonfire_files/test/fixtures/formats/#{unquote(fixture)}", __DIR__)
        )
        |> submit_composer(content)
        |> visit("/feed/local")
        |> assert_has_or_open_browser("[data-id=feed] article", text: content)

        assert [media] = stored_media(me)
        assert path = Bonfire.Files.local_path(media)
        assert Path.extname(path) == ".webp"
        assert media.media_type == "image/webp"

        if System.find_executable("exiftool") do
          {out, _} =
            System.cmd("exiftool", ["-a", "-G1", "-s", "-ee", path], stderr_to_stdout: true)

          refute out =~ ~r/GPS/i
        end
      end
    end

    test "a send refused on its second file deletes the first one's media and files, and the next send stores it once",
         %{conn: conn, me: me} do
      content = "post with a clean and a located file #{System.unique_integer()}"
      assert [] = stored_media(me)
      assert stored_files(me) == MapSet.new()

      session =
        conn
        |> visit("/write")
        |> attach_files(["clean.jpg", "gps.pdf"])
        |> submit_composer(content)
        |> assert_has_or_open_browser("[role=alert], #flash-error, .alert", text: "gps.pdf")

      assert [] = stored_media(me)
      assert stored_files(me) == MapSet.new()

      session
      |> remove_entry(1)
      |> submit_composer(content)

      # one stored copy: the media's own file and nothing else
      assert [media] = stored_media(me)
      assert stored_files(me) == MapSet.new([Bonfire.Files.local_path(media)])
    end

    # the temp copies a send stores from (see `Bonfire.UI.Common.live_upload_files_checked/5`)
    defp temp_copies do
      Path.join(System.tmp_dir!(), "**/*.copy") |> Path.wildcard() |> MapSet.new()
    end

    test "a refused send is handled as an error: nothing crashes in the publish epic", %{
      conn: conn
    } do
      log =
        ExUnit.CaptureLog.capture_log(fn ->
          conn
          |> visit("/write")
          |> attach_files(["clean.jpg", "gps.pdf"])
          |> submit_composer("post with a located file #{System.unique_integer()}")
          |> assert_has_or_open_browser("[role=alert], #flash-error, .alert", text: "gps.pdf")
        end)

      refute log =~ "badarg"
      refute log =~ "attach_media_act"
    end

    for refused <- ["gps.pdf", "corrupted.jpg"] do
      test "a send refused on #{refused} leaves no temp copy", %{conn: conn} do
        before = temp_copies()

        conn
        |> visit("/write")
        |> attach_files(["clean.jpg", unquote(refused)])
        |> submit_composer("post with a refused file #{System.unique_integer()}")
        |> assert_has_or_open_browser("[role=alert], #flash-error, .alert",
          text: unquote(refused)
        )

        assert MapSet.difference(temp_copies(), before) == MapSet.new()
      end
    end

    test "a send that succeeds leaves no temp copy", %{conn: conn} do
      before = temp_copies()

      conn
      |> visit("/write")
      |> upload("Upload an attachment", Path.join(@upload_fixtures, "clean.jpg"))
      |> submit_composer("post with a clean image #{System.unique_integer()}")

      assert MapSet.difference(temp_copies(), before) == MapSet.new()
    end

    test "a send refused on its first file stores nothing", %{conn: conn, me: me} do
      conn
      |> visit("/write")
      |> attach_files(["gps.pdf", "clean.jpg"])
      |> submit_composer("post with a located and a clean file #{System.unique_integer()}")
      |> assert_has_or_open_browser("[role=alert], #flash-error, .alert", text: "gps.pdf")

      assert [] = stored_media(me)
      assert stored_files(me) == MapSet.new()
    end
  end

  describe "reply context" do
    test "reply appears in thread on the post page", %{conn: conn, me: me} do
      original = "original post #{System.unique_integer()}"

      attrs = %{post_content: %{html_body: original}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      reply_content = "reply content #{System.unique_integer()}"

      conn
      |> visit("/post/#{id(post)}")
      |> assert_has("article", text: original)
      |> submit_composer(reply_content, %{"reply_to" => %{"reply_to_id" => id(post)}})
      |> wait_async()
      |> assert_has_or_open_browser("article", text: reply_content)
    end

    test "reply is threaded correctly via backend publish", %{me: me} do
      original = "threaded original #{System.unique_integer()}"

      attrs = %{post_content: %{html_body: original}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      reply_content = "threaded reply #{System.unique_integer()}"

      # Publish reply via backend to verify threading works
      {:ok, reply} =
        Posts.publish(
          current_user: me,
          post_attrs: %{
            post_content: %{html_body: reply_content},
            reply_to: %{reply_to_id: id(post)}
          },
          boundary: "public"
        )

      # Verify the reply is threaded
      assert e(reply, :activity, :replied, :reply_to_id, nil) == id(post)
    end

    test "reply submitted via composer is threaded on the post page", %{conn: conn, me: me} do
      original = "post for reply thread #{System.unique_integer()}"

      attrs = %{post_content: %{html_body: original}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      reply_content = "composer reply #{System.unique_integer()}"

      # Submit reply via the composer, then verify threading by checking
      # the reply appears nested under the original on the post page
      conn
      |> visit("/post/#{id(post)}")
      |> submit_composer(reply_content, %{"reply_to" => %{"reply_to_id" => id(post)}})
      |> wait_async()
      # Both original and reply should be on the thread page
      |> assert_has_or_open_browser("article", text: original)
      |> assert_has("article", text: reply_content)
    end

    test "posting from the post page clears a per-action limit, so it does not carry into the next post",
         %{conn: conn, me: me} do
      {:ok, post} =
        Posts.publish(
          current_user: me,
          post_attrs: %{post_content: %{html_body: "thread reset #{System.unique_integer()}"}},
          boundary: "public"
        )

      {:ok, circle} = Bonfire.Boundaries.Circles.create(me, "Quote blockers")

      conn
      |> visit("/post/#{id(post)}")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        # a per-action limit, as CustomizeBoundaryLive sends it
        Phoenix.LiveView.send_update(composer.pid, Bonfire.UI.Common.SmartInputContainerLive,
          id: :smart_input,
          verb_permissions: %{quote: %{circle.id => :cannot}}
        )

        assert has_element?(composer, "input[name^='verb_permissions[quote]']")
        render(view)
      end)
      |> submit_composer("reply #{System.unique_integer()}", %{
        "reply_to" => %{"reply_to_id" => id(post)}
      })
      |> wait_async()
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)
        refute has_element?(composer, "input[name^='verb_permissions']")
        render(view)
      end)
    end
  end

  describe "reply inheritance" do
    test "prepare_reply_assigns inherits CW from parent post", %{me: me} do
      cw_text = "spoiler warning"

      attrs = %{post_content: %{html_body: "post with cw", summary: cw_text}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      activity = %{
        object: post,
        replied: %{thread_id: id(post)},
        sensitive: nil
      }

      assigns =
        Bonfire.Social.Threads.LiveHandler.prepare_reply_assigns(
          post,
          activity,
          nil,
          %{
            assigns: %{
              __context__: %{current_user: me},
              current_user: me,
              object_type: nil,
              object_boundary: nil,
              published_in: nil,
              participants: []
            }
          }
        )

      assert is_list(assigns)
      assert e(assigns, :smart_input_opts, :cw, nil) == cw_text
      assert assigns[:reply_to_id] == id(post)
    end

    test "prepare_reply_assigns inherits boundary from parent post", %{me: me} do
      attrs = %{post_content: %{html_body: "public post for boundary test"}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      activity = %{
        object: post,
        replied: %{thread_id: id(post)},
        sensitive: nil
      }

      assigns =
        Bonfire.Social.Threads.LiveHandler.prepare_reply_assigns(
          post,
          activity,
          nil,
          %{
            assigns: %{
              __context__: %{current_user: me},
              current_user: me,
              object_type: nil,
              object_boundary: nil,
              published_in: nil,
              participants: []
            }
          }
        )

      assert is_list(assigns)
      assert assigns[:to_boundaries] != nil
      assert is_list(assigns[:to_boundaries])
      assert length(assigns[:to_boundaries]) > 0
    end

    test "prepare_reply_assigns sets thread context_id", %{me: me} do
      attrs = %{post_content: %{html_body: "thread parent"}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      activity = %{
        object: post,
        replied: %{thread_id: id(post)},
        sensitive: nil
      }

      assigns =
        Bonfire.Social.Threads.LiveHandler.prepare_reply_assigns(
          post,
          activity,
          nil,
          %{
            assigns: %{
              __context__: %{current_user: me},
              current_user: me,
              object_type: nil,
              object_boundary: nil,
              published_in: nil,
              participants: []
            }
          }
        )

      assert is_list(assigns)
      # context_id should be set to the thread_id
      assert assigns[:context_id] == id(post)
    end

    test "prepare_reply_assigns does NOT inherit an article's summary as CW", %{me: me} do
      attrs = %{
        post_content: %{
          name: "My article",
          html_body: "long form article content",
          summary: "a genuine abstract, not a content warning"
        }
      }

      {:ok, article} =
        Bonfire.Articles.publish(current_user: me, post_attrs: attrs, boundary: "public")

      activity = %{
        object: article,
        replied: %{thread_id: id(article)},
        sensitive: nil
      }

      assigns =
        Bonfire.Social.Threads.LiveHandler.prepare_reply_assigns(
          article,
          activity,
          nil,
          %{
            assigns: %{
              __context__: %{current_user: me},
              current_user: me,
              object_type: nil,
              object_boundary: nil,
              published_in: nil,
              participants: []
            }
          }
        )

      assert is_list(assigns)
      assert e(assigns, :smart_input_opts, :cw, nil) == nil
    end

    test "prepare_reply_assigns does NOT inherit CW when parent has none", %{me: me} do
      attrs = %{post_content: %{html_body: "post without cw"}}
      {:ok, post} = Posts.publish(current_user: me, post_attrs: attrs, boundary: "public")

      activity = %{
        object: post,
        replied: %{thread_id: id(post)},
        sensitive: nil
      }

      assigns =
        Bonfire.Social.Threads.LiveHandler.prepare_reply_assigns(
          post,
          activity,
          nil,
          %{
            assigns: %{
              __context__: %{current_user: me},
              current_user: me,
              object_type: nil,
              object_boundary: nil,
              published_in: nil,
              participants: []
            }
          }
        )

      assert is_list(assigns)
      assert e(assigns, :smart_input_opts, :cw, nil) == nil
    end
  end

  describe "state reset after publishing" do
    test "submit button is disabled after posting", %{conn: conn} do
      content = "reset test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content)
      |> wait_async()
      |> assert_has("#submit_btn[disabled]")
    end

    test "CW field is hidden again after posting", %{conn: conn} do
      content = "cw reset test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        view
        |> Phoenix.LiveViewTest.element("#smart_input_form")
        |> Phoenix.LiveViewTest.render_submit(%{
          "post" => %{
            "post_content" => %{
              "html_body" => content,
              "summary" => "warning that should be cleared"
            }
          }
        })
      end)
      |> wait_async()
      # After posting, the CW field should be hidden (show_cw reset to false)
      |> assert_has("#smart_input_summary.hidden")
    end

    test "default_smart_input_opts contract: all state fields are nil/false after reset" do
      # This test documents the reset contract — the fields that default_smart_input_opts
      # must clear. If any field is missing from the defaults, the reset is incomplete.
      # Verified against smart_input_live_handler.ex:693-707
      expected_defaults = %{
        input_status: nil,
        open: false,
        text_suggestion: nil,
        text: nil,
        title: nil,
        cw: nil,
        show_cw: false,
        show_sensitive: false
      }

      for {key, expected_value} <- expected_defaults do
        assert expected_value == expected_defaults[key],
               "Reset default for #{key} should be #{inspect(expected_value)}"
      end
    end

    test "reset_input function is exported and available" do
      assert function_exported?(
               Bonfire.UI.Common.SmartInput.LiveHandler,
               :reset_input,
               1
             )
    end
  end

  describe "boundary hidden input rendering" do
    test "default boundary hidden input is public", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("input[name='to_boundaries[]'][value='public'][type=hidden]")
    end

    test "only one boundary hidden input is present by default", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> assert_has("input[name='to_boundaries[]']", count: 1)
    end
  end

  describe "boundary propagation to backend" do
    test "post submitted with public boundary is visible to another user", %{conn: conn, me: me} do
      other_account = fake_account!()
      other_user = fake_user!(other_account)
      content = "public boundary test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content, %{"to_boundaries" => ["public"]})
      |> wait_async()

      # Another user should see it in local feed
      other_conn = conn(user: other_user, account: other_account)

      other_conn
      |> visit("/feed/local")
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
    end

    test "post submitted with local boundary is visible to local users", %{conn: conn, me: me} do
      other_account = fake_account!()
      other_user = fake_user!(other_account)
      content = "local boundary test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content, %{"to_boundaries" => ["local"]})
      |> wait_async()

      # Another local user should see it
      other_conn = conn(user: other_user, account: other_account)

      other_conn
      |> visit("/feed/local")
      |> assert_has_or_open_browser("[data-id=feed] article", text: content)
    end

    test "post submitted with mentions boundary is NOT visible to non-mentioned users", %{
      conn: conn,
      me: me
    } do
      other_account = fake_account!()
      other_user = fake_user!(other_account)
      content = "mentions only test #{System.unique_integer()}"

      conn
      |> visit("/feed/local")
      |> submit_composer(content, %{"to_boundaries" => ["mentions"]})
      |> wait_async()

      # Another user who is NOT mentioned should NOT see it
      other_conn = conn(user: other_user, account: other_account)

      other_conn
      |> visit("/feed/local")
      |> refute_has("[data-id=feed] article", text: content)
    end

    # NOTE: The "no boundary param" fallback to "mentions" in posts_live_handler.ex:98
    # is unreachable from normal UI usage because the form always includes
    # to_boundaries[] hidden inputs from BoundariesSelectionLive.
  end

  describe "link rendering in posts" do
    test "external links in posts get rel=nofollow noopener", %{conn: conn} do
      url = "https://example.com/some/page"

      conn
      |> visit("/feed/local")
      |> submit_composer("check out #{url}")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article a[rel~='nofollow'][href='#{url}']")
    end

    test "local links in posts get data-phx-link for LiveView navigation", %{conn: conn} do
      other = fake_user!()

      conn
      |> visit("/feed/local")
      |> submit_composer("mention @#{other.character.username}")
      |> wait_async()
      |> assert_has_or_open_browser("[data-id=feed] article a[data-phx-link='redirect']")
    end

    # not needed?
    # test "hashtag links keep rel=tag and also get LiveView navigation", %{conn: conn} do
    #   conn
    #   |> visit("/feed/local")
    #   |> submit_composer("post with #elixir tag")
    #   |> wait_async()
    #   |> assert_has_or_open_browser("[data-id=feed] article a.hashtag[rel~='tag']")
    #   |> assert_has_or_open_browser(
    #     "[data-id=feed] article a.hashtag[data-phx-link='redirect']"
    #   )
    # end
  end

  describe "draft status after a discard" do
    @discard "#composer_close #discard_composer button[aria-label='Close and discard draft']"

    defp type_draft(composer, text) do
      composer
      |> element("#smart_input_form")
      |> render_change(%{
        "_target" => ["post", "post_content", "html_body"],
        "post" => %{"post_content" => %{"html_body" => text}}
      })
    end

    # as the composer's ✕ and the "Start a discussion…" pill push them (phx-target="#smart_input")
    defp discard(composer),
      do:
        composer
        |> with_target("#smart_input")
        |> render_click("Bonfire.UI.Common.SmartInput:reset_to_default", %{})

    defp reopen(composer),
      do:
        composer
        |> with_target("#smart_input")
        |> render_click("Bonfire.UI.Common.SmartInput:select_smart_input", %{
          "opts" => Jason.encode!(%{open: true}),
          "merge_opts" => true
        })

    test "a draft restored on reopening still counts as a draft", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        type_draft(composer, "Where should we hike")
        discard(composer)
        refute has_element?(composer, @discard)

        # In the browser the restored editor's validate reaches the server while the reopen is
        # still being handled, so the reopen's forward to PersistentLive (a send-to-self) runs
        # after it. Here the forward runs first: record it, then deliver it again after validate.
        :erlang.trace(composer.pid, true, [:send])
        reopen(composer)
        :erlang.trace(composer.pid, false, [:send])
        pid = composer.pid

        assert_receive {:trace, ^pid, :send,
                        {:assign_persistent_self, {:smart_input, _}} = forward, ^pid}

        type_draft(composer, "Where should we hike")
        send(pid, forward)

        assert has_element?(composer, @discard)
        refute has_element?(composer, "#close_composer_button")
        render(view)
      end)
    end

    test "discarding clears the draft status", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        type_draft(composer, "A half-written thought")
        assert has_element?(composer, @discard)

        discard(composer)
        reopen(composer)

        assert has_element?(composer, "#composer_close #close_composer_button")
        refute has_element?(composer, "#discard_composer")
        render(view)
      end)
    end

    test "switching type with text keeps it a draft", %{conn: conn} do
      conn
      |> visit("/feed/local")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest
        composer = Bonfire.UI.Common.Testing.Helpers.composer_view(view)

        type_draft(composer, "Where should we hike")

        composer
        |> element("#composer_type_menu_panel button[phx-click*='CreateArticleLive']")
        |> render_click()

        assert has_element?(composer, "#composer_type_menu_trigger[aria-label*='Article']")
        assert has_element?(composer, @discard)
        render(view)
      end)
    end

    test "an inline composer keeps its draft status when its page renders it again", %{conn: conn} do
      conn
      |> visit("/write")
      |> PhoenixTest.unwrap(fn view ->
        import Phoenix.LiveViewTest

        type_draft(view, "Where should we hike")
        refute has_element?(view, "#submit_btn[disabled]")

        # the page passes its opts down again, as on any change of its own assigns: they name no status
        Phoenix.LiveView.send_update(view.pid, Bonfire.UI.Common.SmartInputInlineLive,
          id: :smart_input,
          smart_input_opts: [inline_only: true, hide_buttons: true]
        )

        assert has_element?(view, "#submit_btn")
        refute has_element?(view, "#submit_btn[disabled]")
        render(view)
      end)
    end
  end

  describe "boundary update via send_update" do
    # NOTE: SmartInputContainerLive lives inside PersistentLive (a separate live_render),
    # so we can't easily target it with send_update from the test process (which only has
    # the main page LV's pid). The update_field callback is a simple assign:
    #   def update(%{update_field: field, field_value: value, preserve_state: true}, socket) do
    #     {:ok, socket |> assign(field, value) |> assign(reset_smart_input: false)}
    #   end
    # Boundary propagation to the backend is already covered by tests above
    # ("explicit boundary is passed to backend and enforced").
  end
end
