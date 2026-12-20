defmodule Bonfire.UI.Social.Activity.MediaCreatorVerificationTest do
  @moduledoc """
  A page's `fediverse:creator` is shown only when the creator's actor allows the page's domain. A remote actor may publish `attributionDomains` as a single string instead of a list, which must not crash.
  """
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui

  alias Bonfire.UI.Social.Activity.MediaLive

  import Tesla.Mock

  setup do
    Process.put(:federating, true)
    :ok
  end

  defp creator(username, attribution_domains) do
    id = "https://mocked.local/users/#{username}"

    json =
      Bonfire.Federate.ActivityPub.Simulate.actor_json(id, username, %{
        "attributionDomains" => attribution_domains
      })

    mock_global(fn
      %{method: :get, url: ^id} -> json(json)
      %{method: :get} -> %Tesla.Env{status: 404, body: ""}
    end)

    {:ok, _user} = Bonfire.Federate.ActivityPub.Adapter.maybe_create_remote_actor(json)

    %Bonfire.Files.Media{
      id: "01K36J7G8R4PN6X4F9WQ2ZTCE",
      path: "https://blog.example.com/article",
      media_type: "link",
      metadata: %{"other" => %{"fediverse:creator" => "@#{username}@mocked.local"}}
    }
  end

  test "a creator whose attributionDomains is a list that has the page's domain is shown (control)" do
    media = creator("listed", ["blog.example.com"])

    assert [%{username: _}] =
             MediaLive.fediverse_creator_names(media, "https://blog.example.com/article")
  end

  test "a creator whose attributionDomains is one string with the page's domain is shown" do
    media = creator("stringy", "blog.example.com")

    assert [%{username: _}] =
             MediaLive.fediverse_creator_names(media, "https://blog.example.com/article")
  end

  test "a creator whose attributionDomains is one string for another domain is left out" do
    media = creator("stringy_other", "other.example.org")

    assert [] = MediaLive.fediverse_creator_names(media, "https://blog.example.com/article")
  end
end
