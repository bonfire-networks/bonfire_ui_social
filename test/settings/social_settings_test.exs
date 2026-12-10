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

      :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, planted)
      on_exit(fn -> :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, original) end)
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
end
