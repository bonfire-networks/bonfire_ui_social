defmodule Bonfire.UI.Social.SettingsTest do
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui
  use Mneme
  import Bonfire.Files.Simulation

  alias Bonfire.Posts
  alias Bonfire.Social.Boosts
  alias Bonfire.Social.Likes
  alias Bonfire.Social.Graph.Follows
  use Bonfire.Common.Config
  alias Bonfire.Common.Enums
  require Bonfire.Common.Settings

  @moduletag :mneme

  setup_all do
    orig1 = Config.get(:pagination_hard_max_limit)
    orig2 = Config.get(:default_pagination_limit)

    Config.put(:pagination_hard_max_limit, 5)
    Config.put(:default_pagination_limit, 5)

    on_exit(fn ->
      Config.put(:pagination_hard_max_limit, orig1)
      Config.put(:default_pagination_limit, orig2)
    end)
  end

  describe "Behaviours" do
    # seems this setting is commented in behaviours
    @tag :todo
    test "Feed activities" do
      Config.put(:pagination_hard_max_limit, 10)
      Config.put(:default_pagination_limit, 10)

      # create alice user
      account = fake_account!()
      alice = fake_user!(account)
      # create bob user
      bob = fake_user!(account)

      # create post by alice
      attrs = %{
        post_content: %{summary: "summary", html_body: "first post"}
      }

      assert {:ok, post} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

      # create a reply by bob
      alice_post = %{
        post_content: %{
          html_body: "reply"
        },
        reply_to_id: post.id
      }

      assert {:ok, post_reply} =
               Posts.publish(current_user: bob, post_attrs: alice_post, boundary: "public")

      # boost the post
      assert {:ok, boost} = Boosts.boost(bob, post_reply)
      # bob follows alice
      assert {:ok, follow} = Follows.follow(alice, bob)

      assert {:ok, op2} =
               Posts.publish(current_user: alice, post_attrs: attrs, boundary: "public")

      # navigate to the settings page
      conn = conn(user: alice, account: account)

      # Visit the settings page
      conn = visit(conn, "/settings/user/preferences/behaviours")

      # Toggle boosts setting - uncheck the toggle
      conn =
        within(conn, "form[data-scope=boosts]", fn c ->
          c = uncheck(c, "Boosts")
          c
        end)

      # Toggle replies setting - uncheck the toggle
      conn =
        within(conn, "form[data-scope=replies]", fn c ->
          c = uncheck(c, "Replies")
          c
        end)

      # Toggle outbox setting - uncheck the toggle
      conn =
        within(conn, "form[data-scope=outbox]", fn c ->
          c = uncheck(c, "My own activities")
          c
        end)

      # Visit the feed and check results
      conn =
        visit(conn, "/feed/explore")
        # |> PhoenixTest.open_browser()
        |> assert_has("[data-id=feed] article", text: "first post")
        |> refute_has("[data-id=feed] article", text: "reply")
        |> refute_has("[data-id=feed] article", text: "boosted")

      conn = visit(conn, "/settings/user/preferences/behaviours")

      # Toggle boosts setting - uncheck the toggle
      conn =
        within(conn, "form[data-scope=boosts]", fn c ->
          c = check(c, "Boosts")
          c
        end)

      # Toggle replies setting - uncheck the toggle
      conn =
        within(conn, "form[data-scope=replies]", fn c ->
          c = check(c, "Replies")
          c
        end)

      conn =
        within(conn, "form[data-scope=outbox]", fn c ->
          c = check(c, "My own activities")
          c
        end)

      conn =
        visit(conn, "/feed/explore")
        # |> PhoenixTest.open_browser()
        |> assert_has("[data-id=feed] article", text: "first post")
        |> assert_has("[data-id=feed] article", text: "reply")
        |> assert_has("[data-id=feed] article", text: "boosted")
    end

    # Suspended with the default-sort setting; retain for re-enabling.
    # test "feed default sort" do
    #   # create 2 users
    #   account = fake_account!()
    #   alice = fake_user!(account)
    #   bob = fake_user!(account)

    #   # create a post that has 2 replies
    #   attrs = %{
    #     post_content: %{html_body: "alice post"}
    #   }

    #   assert {:ok, post} =
    #            Posts.publish(current_user: alice, post_attrs: attrs, boundary: "public")

    #   attrs = %{
    #     post_content: %{html_body: "reply 1"},
    #     reply_to_id: post.id
    #   }

    #   assert {:ok, p1} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

    #   attrs = %{
    #     post_content: %{html_body: "reply 2"},
    #     reply_to_id: post.id
    #   }

    #   assert {:ok, p2} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

    #   # create a post that has 2 likes
    #   assert {:ok, like} = Likes.like(alice, p1)
    #   assert {:ok, like} = Likes.like(bob, p1)

    #   # create a post that has 2 boosts
    #   assert {:ok, boost} = Boosts.boost(alice, p2)
    #   assert {:ok, boost} = Boosts.boost(bob, p2)

    #   conn = conn(user: alice, account: account)

    #   # Check initial post ordering (newest first)
    #   conn = visit(conn, "/feed/local")
    #   assert_has(conn, "article", text: "reply 2")

    #   conn = visit(conn, "/settings/user/feeds")

    #   # Change sort to likes
    #   conn =
    #     within(conn, "form[data-scope=reactions_sort]", fn c ->
    #       # Select "Number of likes" from dropdown
    #       c = PhoenixTest.select(c, "Sort by", option: "Amount of likes")
    #       # Submit the form
    #       c
    #     end)

    #   # Check most liked post is first
    #   conn = visit(conn, "/feed/local")
    #   # PhoenixTest.open_browser(conn)
    #   assert_has_or_open_browser(conn, "article", text: "reply 1")

    #   # Change sort to replies
    #   conn = visit(conn, "/settings/user/feeds")

    #   conn =
    #     within(conn, "form[data-scope=reactions_sort]", fn c ->
    #       # Select "Amount of replies" from dropdown
    #       c = PhoenixTest.select(c, "Sort by", option: "Amount of replies")
    #       # Submit the form
    #       c
    #     end)

    #   # Check post with most replies is first
    #   conn = visit(conn, "/feed/local")
    #   assert_has(conn, "article", text: "alice post")
    # end

    test "discussion default layout" do
      account = fake_account!()
      alice = fake_user!(account)
      bob = fake_user!(account)

      # Create a post with replies
      attrs = %{
        post_content: %{html_body: "alice post"}
      }

      assert {:ok, post} =
               Posts.publish(current_user: alice, post_attrs: attrs, boundary: "public")

      attrs = %{
        post_content: %{html_body: "reply 1"},
        reply_to_id: post.id
      }

      assert {:ok, p1} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

      conn = conn(user: alice, account: account)

      # Change thread layout to flat, on the page generated from the declared Discussions settings
      conn = visit(conn, "/settings/user/discussions")

      conn =
        within(conn, "[data-role=generated_settings]", fn c ->
          PhoenixTest.select(c, "Default layout", option: "Flat")
        end)

      # Check thread layout is flat
      conn = visit(conn, "/discussion/#{post.id}")
      assert_has(conn, "[data-role=comment-flat]")
    end

    test "discussion default sort" do
      account = fake_account!()
      alice = fake_user!(account)
      bob = fake_user!(account)

      # Create a post with replies
      attrs = %{
        post_content: %{html_body: "alice post"}
      }

      assert {:ok, post} =
               Posts.publish(current_user: alice, post_attrs: attrs, boundary: "public")

      attrs = %{
        post_content: %{html_body: "reply 1"},
        reply_to_id: post.id
      }

      assert {:ok, p1} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

      conn = conn(user: alice, account: account)

      # Change thread sorting to reply_count, on the page generated from the declared Discussions settings
      conn = visit(conn, "/settings/user/discussions")

      conn =
        within(conn, "[data-role=generated_settings]", fn c ->
          PhoenixTest.select(c, "Default sort", option: "Amount of replies")
        end)

      # Check thread is sorted by replies
      conn = visit(conn, "/discussion/#{post.id}")
      assert_has(conn, "[data-sorted=reply_count]")
    end

    test "the Discussions page lists the four declared discussion settings" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/discussions")
      |> assert_has("[data-role=generated_settings]",
        text: "How discussions are laid out and sorted"
      )
      |> assert_has("[data-role=generated_settings]", text: "Default layout")
      |> assert_has("[data-role=generated_settings]", text: "Max nesting depth")
      |> assert_has("[data-role=generated_settings]", text: "Default sort")
      |> assert_has("[data-role=generated_settings]", text: "Reply context in feeds")
    end

    test "Behaviours links to the Discussions page instead of showing its settings" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/preferences/behaviours")
      |> assert_has("a[href='/settings/user/discussions']", text: "Discussion settings")
      |> refute_has("form[data-scope=set_thread_layout]")
      |> refute_has("form[data-scope=set_max_visual_depth]")
      |> refute_has("form[data-scope=set_thread_sorting]")
      |> refute_has("form[data-scope=reply_context_mode]")
    end

    test "the Appearance page lists the settings moved from Behaviours" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/appearance")
      |> assert_has("[data-role=generated_settings]", text: "Interface preset")
      |> assert_has("[data-role=generated_settings]", text: "Icon style")
      |> assert_has("[data-role=generated_settings]", text: "Autoplay media attachments")
      |> assert_has("[data-role=generated_settings]", text: "Animal avatars")
      |> assert_has("[data-role=generated_settings]", text: "Typeface")
    end

    test "the Appearance page has the theme picker, wording, language and date format rows" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/appearance")
      |> assert_has("[data-role=generated_settings] #theme-settings-user-follow-button")
      |> assert_has("[data-role=generated_settings] form[data-scope=set_wording_trending_tags]")
      |> assert_has("[data-role=generated_settings]", text: "Preferred language")
      |> assert_has("[data-role=generated_settings]", text: "Other languages I understand")
      |> assert_has("[data-role=generated_settings]", text: "Date format")
    end

    test "Behaviours links to the Appearance page instead of showing the theme, wording, language and date format" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/preferences/behaviours")
      |> assert_has("a[href='/settings/user/appearance']", text: "Appearance settings")
      |> refute_has("#theme-settings-user-follow-button")
      |> refute_has("form[data-scope=set_wording_trending_tags]")
      |> refute_has("form[data-scope=set_language]")
      |> refute_has("form[data-scope=set_date_format]")
    end

    test "a member's date format is stored as the format it names, which their dates use" do
      account = fake_account!()
      alice = fake_user!(account)
      keys = Config.keys_tree([:ui, :date_time_format])
      row = "form[data-scope=#{Bonfire.UI.Common.DeclaredSettingLive.dom_id(keys)}]"

      conn(user: alice, account: account)
      |> visit("/settings/user/appearance")
      |> within(row, &PhoenixTest.select(&1, "Date format", option: "Short"))

      alice = Bonfire.Common.Repo.maybe_preload(alice, :settings, force: true)
      assert Bonfire.UI.Social.Activity.DateAgoLive.date_format(alice) == :short
    end

    test "a member's feed time limit is the window of their feeds, not of others" do
      account = fake_account!()
      alice = fake_user!(account)
      bob = fake_user!(fake_account!())

      conn(user: alice, account: account)
      |> visit("/settings/user/discussions")
      |> within("[data-role=generated_settings]", fn c ->
        PhoenixTest.select(c, "Feed time limit", option: "Week")
      end)

      alice = Bonfire.Common.Repo.maybe_preload(alice, :settings, force: true)
      assert Bonfire.Social.FeedLoader.default_time_limit(current_user: alice) == 7
      assert Bonfire.Social.FeedLoader.default_time_limit(current_user: bob) == 30
    end

    test "a member sets how many reply levels load at a time, at least one" do
      account = fake_account!()
      alice = fake_user!(account)
      keys = Config.keys_tree(:thread_default_max_depth)
      row = "form[data-scope=#{Bonfire.UI.Common.DeclaredSettingLive.dom_id(keys)}]"

      conn(user: alice, account: account)
      |> visit("/settings/user/discussions")
      |> within(row, &fill_in(&1, "Reply levels", with: "5", exact: false))

      alice = Bonfire.Common.Repo.maybe_preload(alice, :settings, force: true)
      assert Bonfire.Common.Settings.get(:thread_default_max_depth, 3, current_user: alice) == 5

      conn(user: alice, account: account)
      |> visit("/settings/user/discussions")
      |> within(row, &fill_in(&1, "Reply levels", with: "0", exact: false))

      alice = Bonfire.Common.Repo.maybe_preload(alice, :settings, force: true)
      assert Bonfire.Common.Settings.get(:thread_default_max_depth, 3, current_user: alice) == 5
    end

    test "an unset Icon style shows that it follows the interface preset" do
      account = fake_account!()
      alice = fake_user!(account)

      keys =
        Bonfire.Common.ConfigSettingsRegistry.in_category(:appearance, :user)
        |> Enum.find_value(fn {keys, _declaration, _access} ->
          if List.last(keys) == :icon_weight, do: keys
        end)

      conn(user: alice, account: account)
      |> visit("/settings/user/appearance")
      |> assert_has(
        "form[data-scope=#{Bonfire.UI.Common.DeclaredSettingLive.dom_id(keys)}] option[selected]",
        text: "Match the interface preset"
      )
    end

    test "picking Match the interface preset restyles icons with the preset's weight" do
      account = fake_account!()
      alice = fake_user!(account)

      Bonfire.Common.Settings.put([:ui, :theme, :ui_preset], "typographic", current_user: alice)

      Bonfire.Common.Settings.put([:ui, :theme, :icon_weight], "duotone",
        current_user: Bonfire.Me.Users.get_current(alice.id)
      )

      keys =
        Bonfire.Common.ConfigSettingsRegistry.in_category(:appearance, :user)
        |> Enum.find_value(fn {keys, _declaration, _access} ->
          if List.last(keys) == :icon_weight, do: keys
        end)

      {:ok, view, _html} =
        live(
          conn(user: Bonfire.Me.Users.get_current(alice.id), account: account),
          "/settings/user/appearance"
        )

      view
      |> element("form[data-scope=#{Bonfire.UI.Common.DeclaredSettingLive.dom_id(keys)}]")
      |> render_change(
        keys
        |> Bonfire.Common.Settings.LiveHandler.input_name()
        |> Enum.join()
        |> Kernel.<>("=")
        |> Plug.Conn.Query.decode()
        |> Map.put("_target", Enum.map(keys, &to_string/1))
      )

      # Typographic pairs with Solid (`ThemeHelper.default_icon_weight_for/1`)
      assert_push_event(view, "set_icon_weight", %{weight: "fill"})
    end

    test "the Animal avatars row takes its name and description from its declaration only" do
      declaration =
        Bonfire.Common.ConfigSettingsRegistry.in_category(:appearance, :user)
        |> Enum.find_value(fn {keys, declaration, _access} ->
          if List.last(keys) == :animal_avatars, do: declaration
        end)

      assert declaration[:name] == "Animal avatars"

      assert declaration[:description] ==
               "Show randomly-generated animal avatars for users without a profile picture?"
    end

    test "the Appearance page saves each autoplay option" do
      account = fake_account!()
      alice = fake_user!(account)
      conn = conn(user: alice, account: account)

      keys =
        Bonfire.Common.ConfigSettingsRegistry.in_category(:appearance, :user)
        |> Enum.find_value(fn {keys, _declaration, _access} ->
          if List.last(keys) == :autoplay, do: keys
        end)

      {:ok, view, _html} = live(conn, "/settings/user/appearance")

      for {value, expected} <- [{"true", true}, {"false", false}] do
        view
        |> element("form[data-scope=#{Bonfire.UI.Common.DeclaredSettingLive.dom_id(keys)}]")
        |> render_change(
          keys
          |> Bonfire.Common.Settings.LiveHandler.input_name()
          |> Enum.join()
          |> Kernel.<>("=" <> value)
          |> Plug.Conn.Query.decode()
        )

        assert Bonfire.Common.Settings.get([Bonfire.UI.Social.Activity.MediaLive, :autoplay], nil,
                 current_user: Bonfire.Me.Users.get_current(alice.id)
               ) == expected
      end
    end

    test "Behaviours links to the Appearance page instead of showing its moved settings" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/user/preferences/behaviours")
      |> assert_has("a[href='/settings/user/appearance']", text: "Appearance settings")
      |> refute_has("form[data-scope=set_ui_preset]")
      |> refute_has("form[data-scope=set_icon_weight]")
      |> refute_has("form[data-scope=set_autoplay_media]")
      |> refute_has("form[data-scope=set_animal_avatar]")
      |> refute_has("form[data-scope=set_font]")
    end

    test "an instance admin gets the Discussions defaults at instance scope" do
      account = fake_account!()
      admin = fake_admin!(account)

      conn(user: admin, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_has("[data-role=generated_settings] form", text: "Default layout")
      |> assert_has("[data-role=generated_settings] form", text: "Reply context in feeds")
    end

    test "a member who isn't an admin is refused the instance defaults page" do
      account = fake_account!()
      alice = fake_user!(account)

      # the page refuses them before it renders (`Bonfire.UI.Me.InstanceSettings`: a category tab opens by its keys' `access:`)
      conn(user: alice, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_path("/error/unauthorized")
      |> refute_has("[data-role=generated_settings]")
    end

    @max_depth [:ui, :thread, :max_visual_depth]
    @thread_mode [Bonfire.UI.Social.ThreadLive, :thread_mode]

    # no product Discussions key declares `access:` yet, so plant it in the registry's cached data, with the page's `category_access` as boot would work it out (as `Bonfire.Common.SettingsDeclaredWriteTest` plants declarations)
    defp plant_discussions_access(access_by_keys, category_access) do
      original = Bonfire.Common.ConfigSettingsRegistry.cached_data()

      planted =
        access_by_keys
        |> Enum.reduce(original, fn {keys, access}, data ->
          keys = Config.keys_tree(keys)

          data
          |> update_in([:settings, keys, :declared], &Keyword.put(&1, :access, access))
          |> update_in([:declared, :exact, keys], &Keyword.put(&1, :access, access))
        end)
        |> Map.update(:category_access, %{}, &Map.put(&1, :discussions, category_access))
        |> Map.update(:search_docs, %{}, &plant_search_verbs(&1, access_by_keys))
        # a new stamp, or the search keeps the index it translated from the unplanted documents
        |> Map.put(:stamp, System.unique_integer([:positive]))

      :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, planted)
      on_exit(fn -> :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, original) end)
    end

    # the search keeps an instance result by the verbs its document got when the registry was built (`edit:` then `read:`), so they're planted too, and the Discussions category's document gets them all
    defp plant_search_verbs(search_docs, access_by_keys) do
      verbs_by_keys =
        Map.new(access_by_keys, fn {keys, access} ->
          {Config.keys_tree(keys), Keyword.values(access)}
        end)

      Map.update(search_docs, :instance, [], fn docs ->
        Enum.map(docs, fn
          %{kind: :setting, keys: keys} = doc when is_map_key(verbs_by_keys, keys) ->
            %{doc | verbs: verbs_by_keys[keys]}

          %{kind: :category, category: :discussions} = doc ->
            %{doc | verbs: Enum.uniq(doc.verbs ++ Enum.concat(Map.values(verbs_by_keys)))}

          doc ->
            doc
        end)
      end)
    end

    defp plant_discussions_mediate_access,
      do:
        plant_discussions_access(%{@max_depth => [edit: :mediate]},
          edit: [:configure, :mediate],
          read: [:configure, :mediate]
        )

    # a save of `value` at instance scope, sent as the row's form would send it, whether or not the page renders a control for it
    defp forge_instance_save(session, keys, value) do
      params =
        keys
        |> Config.keys_tree()
        |> Enum.map(&to_string/1)
        |> List.foldr(value, fn key, acc -> %{key => acc} end)
        |> Map.put("scope", "instance")

      # not wrapped in a `catch`, so a crashed handler fails the test instead of passing as a refusal
      unwrap(session, fn view ->
        Phoenix.LiveViewTest.render_hook(view, "Bonfire.Common.Settings:set", params)
      end)
    end

    defp stored_instance(keys), do: Bonfire.Common.Settings.get(keys, nil, :instance)

    test "a role holding a Discussions key's edit: verb opens the instance Discussions page" do
      plant_discussions_mediate_access()
      account = fake_account!()
      mediator = Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate)

      conn(user: mediator, account: account)
      |> visit("/settings/instance/discussions")
      |> refute_path("/error/unauthorized")
      |> assert_has("[data-role=generated_settings]")
    end

    test "a role holding no Discussions key's verb is refused the instance Discussions page" do
      plant_discussions_mediate_access()
      account = fake_account!()
      blocker = Bonfire.Me.Fake.instance_role!(fake_user!(account), :block)

      conn(user: blocker, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_path("/error/unauthorized")
    end

    test "an admin still opens the instance Discussions page when its keys declare access" do
      plant_discussions_mediate_access()
      account = fake_account!()
      admin = fake_admin!(account)

      conn(user: admin, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_has("[data-role=generated_settings]")
    end

    test "on the instance Discussions page, a role sees only the rows it may read, and saves the one it may edit" do
      account = fake_account!()
      admin = fake_admin!(account)

      # control: an admin sees all four rows
      conn(user: admin, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_has("[data-role=generated_settings] form", text: "Max nesting depth")
      |> assert_has("[data-role=generated_settings] form", text: "Default layout")
      |> assert_has("[data-role=generated_settings] form", text: "Default sort")
      |> assert_has("[data-role=generated_settings] form", text: "Reply context in feeds")

      plant_discussions_mediate_access()
      # an account of their own: the admin flag is on the account
      mediator_account = fake_account!()
      mediator = Bonfire.Me.Fake.instance_role!(fake_user!(mediator_account), :mediate)

      conn(user: mediator, account: mediator_account)
      |> visit("/settings/instance/discussions")
      |> assert_has("[data-role=generated_settings] form select", count: 1)
      |> assert_has("[data-role=generated_settings] form", text: "Max nesting depth")
      |> refute_has("[data-role=generated_settings]", text: "Default layout")
      |> refute_has("[data-role=generated_settings]", text: "Default sort")
      |> refute_has("[data-role=generated_settings]", text: "Reply context in feeds")
      |> PhoenixTest.select("5 levels", from: "Max nesting depth")

      assert 5 == stored_instance(@max_depth)
    end

    test "on the instance Discussions page, a row the role may only read shows its value with no control, and a forged save of it is refused" do
      account = fake_account!()

      plant_discussions_access(
        %{@max_depth => [edit: :mediate], @thread_mode => [edit: :configure, read: :mediate]},
        edit: [:configure, :mediate],
        read: [:configure, :mediate]
      )

      mediator = Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate)
      before = stored_instance(@thread_mode)

      conn(user: mediator, account: account)
      |> visit("/settings/instance/discussions")
      |> assert_has("[data-role=generated_settings] form", text: "Default layout")
      |> assert_has("[data-role=generated_settings] form select", count: 1)
      |> forge_instance_save(@thread_mode, if(before == :flat, do: "nested", else: "flat"))
      # the error `Settings.check_declared/2` gives for a key the role may not edit
      |> assert_has("[data-id=flash_error]", text: "needs a permission")

      assert before == stored_instance(@thread_mode)
    end

    test "the Discussions page renders at account scope too" do
      account = fake_account!()
      alice = fake_user!(account)

      conn(user: alice, account: account)
      |> visit("/settings/account/discussions")
      |> assert_has("[data-role=generated_settings] form", text: "Default layout")
      |> assert_has("[data-role=generated_settings] form", text: "Max nesting depth")
    end

    # test "show reaction counts (likes/boosts)" do
    #   Process.put([:bonfire, :feed_live_update_many_preload_mode], :inline)
    #   account = fake_account!()
    #   alice = fake_user!(account)
    #   bob = fake_user!(account)

    #   # Create a post with replies, likes and boosts
    #   attrs = %{
    #     post_content: %{html_body: "alice post"}
    #   }

    #   assert {:ok, post} =
    #            Posts.publish(current_user: alice, post_attrs: attrs, boundary: "public")

    #   attrs = %{
    #     post_content: %{html_body: "reply 2"},
    #     reply_to_id: post.id
    #   }

    #   assert {:ok, p1} = Posts.publish(current_user: bob, post_attrs: attrs, boundary: "public")

    #   # Add likes and boosts
    #   assert {:ok, like} = Likes.like(alice, p1)
    #   assert {:ok, like} = Likes.like(bob, p1)
    #   assert {:ok, boost} = Boosts.boost(alice, p1)
    #   assert {:ok, boost} = Boosts.boost(bob, p1)

    #   conn = conn(user: alice, account: account)

    #   # Show actions
    #   conn = visit(conn, "/settings/user/preferences/behaviours")

    #   conn =
    #     within(conn, "form[data-scope=set_hide_actions_on_feed]", fn c ->
    #       # Uncheck "Hide until hovered" checkbox
    #       c = uncheck(c, "Hide until hovered")
    #       # Submit the form
    #       c = click_button(c, "Save")
    #       c
    #     end)

    #   # Enable reaction counts
    #   conn =
    #     within(conn, "form[data-scope=set_show_reaction_counts]", fn c ->
    #       # Check "Show reaction counts" checkbox
    #       c = check(c, "Show reaction counts")
    #       # Submit the form
    #       c = click_button(c, "Save")
    #       c
    #     end)

    #   # Check reaction counts are visible
    #   conn = visit(conn, "/feed/local")
    #   assert_has(conn, "[data-role=reply_count]")
    # end
  end

  describe "Settings search" do
    @nesting_anchor Bonfire.UI.Common.DeclaredSettingLive.dom_id([
                      :bonfire,
                      :ui,
                      :thread,
                      :max_visual_depth
                    ])

    test "a result is a name and a description linking to its row on its page" do
      account = fake_account!()
      # the results are all on one page, so with the default they would show as rows, not links
      me =
        current_user(
          Bonfire.Common.Settings.put([Bonfire.UI.Me.SettingsSearchLive, :show_forms], :never,
            current_user: fake_user!(account)
          )
        )

      conn(user: me, account: account)
      |> visit("/settings/user/search?q=nesting")
      |> assert_has("#settings_search_results", text: "Max nesting depth")
      |> assert_has(
        "#settings_search_results a[href='/settings/user/discussions?highlight=#{@nesting_anchor}#highlighted']"
      )
      # the category path, root first, is the link's text
      |> assert_has("#settings_search_results a", text: "Discussions")
      |> click_link("Max nesting depth")
      |> assert_path("/settings/user/discussions")
      |> assert_has("##{@nesting_anchor}")
    end

    test "a term nothing matches shows the empty message" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/search?q=zzz_no_such_setting")
      |> assert_has("#settings_search_empty", text: "No settings match")
      |> refute_has("#settings_search_results")
    end

    test "a term only a keyword holds finds the setting" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/search?q=threaded")
      |> assert_has("#settings_search_results", text: "Default layout")
    end

    test "the results page has no search input of its own, the sidebar's shows the term" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/search?q=nesting")
      # the results' rows have inputs of their own, but no search box
      |> refute_has("#settings_search input[type=search]")
      |> assert_has("#sidebar_settings_search_user input[type=search]", count: 1)
      |> assert_has("#sidebar_settings_search_user_input[value='nesting']")
    end

    test "submitting the sidebar form on a settings page opens the results" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/discussions")
      |> within("#sidebar_settings_search_user", fn session ->
        session
        |> fill_in("Search settings", with: "sort")
        |> submit()
      end)
      |> assert_path("/settings/user/search", query_params: %{q: "sort"})
      |> assert_has("#settings_search_results", text: "Default sort")
    end

    test "submitting the sidebar form as an admin at instance scope opens the instance results" do
      account = fake_account!()

      conn(user: fake_admin!(account), account: account)
      |> visit("/settings/instance/discussions")
      |> within("#sidebar_settings_search_instance", fn session ->
        session
        |> fill_in("Search settings", with: "sort")
        |> submit()
      end)
      |> assert_path("/settings/instance/search", query_params: %{q: "sort"})
      |> assert_has("#settings_search_results", text: "Default sort")
    end

    test "typing in the sidebar input searches as you type" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/discussions")
      |> within("#sidebar_settings_search_user", &fill_in(&1, "Search settings", with: "sort"))
      |> assert_path("/settings/user/search", query_params: %{q: "sort"})
      |> assert_has("#settings_search_results", text: "Default sort")
      |> within("#sidebar_settings_search_user", &fill_in(&1, "Search settings", with: "nest"))
      |> assert_path("/settings/user/search", query_params: %{q: "nest"})
      |> assert_has("#settings_search_results", text: "Max nesting depth")
      |> refute_has("#settings_search_results", text: "Default sort")
    end

    test "typing an empty term stays on the current page" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/discussions")
      |> within("#sidebar_settings_search_user", &fill_in(&1, "Search settings", with: ""))
      |> assert_path("/settings/user/discussions")
    end

    test "an admin sees the two tabs and the Instance settings one carries the term over" do
      account = fake_account!()

      conn(user: fake_admin!(account), account: account)
      |> visit("/settings/user/search?q=sort")
      |> assert_has("[data-role=settings_search_tabs] a[href='/settings/user/search?q=sort']",
        text: "My settings"
      )
      |> assert_has("[data-role=settings_search_tabs] [aria-selected=true]", text: "My settings")
      |> click_link("[data-role=settings_search_tabs] a", "Instance settings")
      |> assert_path("/settings/instance/search", query_params: %{q: "sort"})
      |> assert_has("#settings_search_results", text: "Default sort")
      |> assert_has("[data-role=settings_search_tabs] [aria-selected=true]",
        text: "Instance settings"
      )
    end

    test "a plain member gets the results and no tabs" do
      account = fake_account!()

      conn(user: fake_user!(account), account: account)
      |> visit("/settings/user/search?q=sort")
      |> assert_has("#settings_search_results", text: "Default sort")
      |> refute_has("[data-role=settings_search_tabs]")
    end
  end

  describe "Settings search, nav and rows" do
    alias Bonfire.Common.ConfigSettingsRegistry
    alias Bonfire.UI.Common.DeclaredSettingLive

    @layout_keys [Bonfire.UI.Social.ThreadLive, :thread_mode]

    # a term the search finds today in at least two categories that have a page of their own
    setup do
      term =
        Enum.find(
          ~w(default show size limit max media image layout feed post thread display order),
          fn term ->
            ConfigSettingsRegistry.search(term, :user)
            |> Enum.filter(&Bonfire.UI.Me.SettingsViewLive.category?(&1.category))
            |> Enum.map(& &1.category)
            |> Enum.uniq()
            |> length() > 1
          end
        )

      assert term, "no candidate term is found in two categories today"

      categories =
        ConfigSettingsRegistry.search(term, :user)
        |> Enum.filter(&Bonfire.UI.Me.SettingsViewLive.category?(&1.category))
        |> Enum.map(& &1.category)
        |> Enum.uniq()

      account = fake_account!()
      me = fake_user!(account)

      {:ok,
       term: term,
       categories: categories,
       me: me,
       account: account,
       conn: conn(user: me, account: account)}
    end

    test "the filter keeps the results of that category only", %{
      term: term,
      categories: [first, second | _]
    } do
      all = ConfigSettingsRegistry.search(term, :user)
      assert Enum.any?(all, &(&1.category == second)), "control: both categories are found"
      assert Enum.any?(all, &(&1.category == first))

      narrowed = ConfigSettingsRegistry.within_category(all, first)
      assert narrowed != []
      assert Enum.all?(narrowed, &(first in Enum.map(&1.category_path, fn {slug, _} -> slug end)))
      refute Enum.any?(narrowed, &(&1.category == second))
    end

    test "the nav is filtered by the results, and a page link narrows them", %{
      conn: conn,
      term: term,
      categories: [first, second | _]
    } do
      conn
      |> visit("/settings/user/search?q=#{term}")
      |> assert_has("[data-role=settings_pages] button[data-in=#{first}]")
      |> assert_has("[data-role=settings_pages] button[data-in=#{second}]")
      |> refute_has("a[href='/settings/user/profile']")
      |> refute_has("a[href='/settings/user/notifications']")
      |> assert_has("[data-role=settings_search_other_pages]",
        text: "Other settings pages aren't searched yet"
      )
      |> refute_has("[data-role=settings_search_show_all]")
      |> assert_has("#settings_search_results a[href^='/settings/user/#{second}']")
      |> click_button("[data-role=settings_pages] button[data-in=#{first}]", "")
      # narrowing happens in the results, with no change of URL
      |> assert_path("/settings/user/search", query_params: %{q: term})
      |> assert_has("#settings_search [data-role=settings_search_show_all]")
      |> refute_has("[data-role=settings_pages] [data-role=settings_search_show_all]")
      # the nav is the same whatever is narrowed to
      |> assert_has("[data-role=settings_pages] button[data-in=#{first}]")
      |> assert_has("[data-role=settings_pages] button[data-in=#{second}]")
      # what remains is the narrowed page's, as links or, being narrowed, as its rows
      |> assert_has(
        "#settings_search_results a[href^='/settings/user/#{first}'], [data-role=settings_search_group]"
      )
      |> refute_has("#settings_search_results a[href^='/settings/user/#{second}']")
      |> click_button("#settings_search [data-role=settings_search_show_all]", "Show all")
      |> assert_path("/settings/user/search", query_params: %{q: term})
      |> refute_has("[data-role=settings_search_show_all]")
      |> assert_has("#settings_search_results a[href^='/settings/user/#{second}']")
    end

    test "the nav is the full one when nothing is searched", %{conn: conn} do
      conn
      |> visit("/settings/user/discussions")
      |> assert_has("a[href='/settings/user/profile']")
      |> refute_has("[data-role=settings_search_other_pages]")
    end

    test "narrowed to one page, the row renders and saves from the results page", %{
      conn: conn,
      me: me
    } do
      row =
        "form[data-scope='#{DeclaredSettingLive.dom_id(Bonfire.Common.Config.keys_tree(@layout_keys))}']"

      # every result of this term is on the discussions page, so the results are narrowed to it without a click (a two-page term, which isn't, is the control in the nav test above)
      session =
        conn
        |> visit("/settings/user/search?q=threaded")
        |> assert_has("#settings_search_results", text: "Default layout")
        |> assert_has(row)

      session
      |> within(row, &PhoenixTest.select(&1, "Default layout", option: "Flat"))

      # read with the user as stored, not the struct made before the save
      assert Bonfire.Common.Settings.get(@layout_keys, nil,
               current_user: Bonfire.Me.Users.get_current(me.id)
             ) == :flat
    end

    test "`:always` shows rows without `in`, grouped under the category names", %{
      me: me,
      account: account,
      term: term
    } do
      me =
        current_user(
          Bonfire.Common.Settings.put([Bonfire.UI.Me.SettingsSearchLive, :show_forms], :always,
            current_user: me
          )
        )

      # a term found on two pages, which isn't narrowed on its own, so only `:always` shows its rows
      conn(user: me, account: account)
      |> visit("/settings/user/search?q=#{term}")
      |> assert_has("[data-role=settings_search_group]")
      |> refute_has("[data-role=settings_search_show_all]")
    end

    test "`:never` shows no row even narrowed", %{me: me, account: account} do
      me =
        current_user(
          Bonfire.Common.Settings.put([Bonfire.UI.Me.SettingsSearchLive, :show_forms], :never,
            current_user: me
          )
        )

      row =
        "form[data-scope='#{DeclaredSettingLive.dom_id(Bonfire.Common.Config.keys_tree(@layout_keys))}']"

      conn(user: me, account: account)
      |> visit("/settings/user/search?q=threaded")
      |> click_button("[data-role=settings_pages] button[data-in=discussions]", "")
      |> assert_has("#settings_search_results", text: "Default layout")
      |> refute_has(row)
    end

    test "at instance scope, a role finds a setting whose `read:` verb it holds", %{
      account: account
    } do
      mediator = Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate)

      # control: with no `access:` the layout needs `:configure`, so the role doesn't find it
      conn(user: mediator, account: account)
      |> visit("/settings/instance/search?q=threaded")
      |> refute_has("#settings_search_results", text: "Default layout")

      plant_discussions_access(%{@layout_keys => [edit: :configure, read: :mediate]},
        edit: [:configure],
        read: [:configure, :mediate]
      )

      conn(user: mediator, account: account)
      |> visit("/settings/instance/search?q=threaded")
      |> assert_has("#settings_search_results", text: "Default layout")
    end

    test "at instance scope, a row the role may only read renders with no control", %{
      account: account
    } do
      plant_discussions_access(
        %{@max_depth => [edit: :mediate], @layout_keys => [edit: :configure, read: :mediate]},
        edit: [:configure, :mediate],
        read: [:configure, :mediate]
      )

      mediator = Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate)

      row =
        "form[data-scope='#{DeclaredSettingLive.dom_id(Bonfire.Common.Config.keys_tree(@layout_keys))}']"

      # every result of this term is on the discussions page, so the rows show without a click
      conn(user: mediator, account: account)
      |> visit("/settings/instance/search?q=threaded")
      |> assert_has(row, text: "Default layout")
      |> refute_has("#{row} select")
    end
  end
end
