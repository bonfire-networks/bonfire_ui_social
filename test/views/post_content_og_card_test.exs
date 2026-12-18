if Code.ensure_loaded?(Image) do
  defmodule Bonfire.UI.Social.PostContentOgCardTest do
    @moduledoc """
    Which posts get a generated link-preview card (`og:image`), built from the post as a logged-out visitor's page reads it.
    """
    use Bonfire.UI.Social.ConnCase, async: false
    @moduletag :ui

    import Bonfire.Posts.Fake, only: [fake_post!: 3]
    import ExUnit.CaptureLog

    alias Bonfire.Social.Objects.LiveHandler, as: ObjectsLiveHandler

    setup do
      account = fake_account!()
      me = fake_user!(account)
      on_exit(fn -> File.rm_rf(Path.join(["data/uploads", id(me), "og_previews"])) end)
      {:ok, me: me}
    end

    test "a local post gets a card", %{me: me} do
      post = fake_post!(me, "public", %{post_content: %{html_body: "<p>a local post</p>"}})

      assert og_image(post) =~ "og_previews/#{id(post)}.png"
    end

    test "a remote post gets no card", %{me: me} do
      post = fake_post!(me, "public", %{post_content: %{html_body: "<p>a remote post</p>"}})

      {:ok, _} =
        Bonfire.Federate.ActivityPub.Peered.save_canonical_uri(
          post,
          "https://mocked.local/objects/#{id(post)}"
        )

      refute og_image(post) =~ "og_previews"
      refute File.exists?(Path.join(["data/uploads", id(me), "og_previews", "#{id(post)}.png"]))
    end

    # with no media, nothing is to be placed on the card, so it is rendered once, not attempted with an overlay first
    test "a post with no media renders its card without trying an overlay", %{me: me} do
      post = fake_post!(me, "public", %{post_content: %{html_body: "<p>no media here</p>"}})

      log = capture_log([level: :warning], fn -> assert og_image(post) =~ "og_previews" end)

      refute log =~ "falling back to no overlay"
    end

    # the post as a logged-out visitor's page reads it and hands it to SEO (`ObjectsLiveHandler.load_object_assigns/2`, `maybe_seo_assign/3`)
    defp og_image(post) do
      {:ok, object} =
        Bonfire.Posts.read(id(post),
          current_user: nil,
          preload: ObjectsLiveHandler.default_preloads()
        )

      {activity, object} = Map.pop(object, :activity)
      object = Bonfire.Common.Repo.maybe_preload(object, :peered)

      post_content =
        object.post_content
        |> Map.put(:pointer, Map.drop(object, [:post_content]))
        |> Map.put(:activity, activity)

      case SEO.OpenGraph.Build.build(post_content, nil) do
        %{image: %{url: url}} -> url
        %{image: url} -> url || ""
      end
    end
  end
end
