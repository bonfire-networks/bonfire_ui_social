defmodule Bonfire.UI.Social.Feeds.OriginControlTest do
  @moduledoc "The origin section of the feed's advanced filters tells whether the open feed's preset fixes the origin: the Local and Remote feeds do, the Public feed does not."
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)

    {:ok, conn: conn(user: me, account: account)}
  end

  defp open_filters(session) do
    session
    |> wait_async()
    |> click_button("[data-role=open_modal]", "More filters")
  end

  test "the Local feed shows its origin as fixed to this instance", %{conn: conn} do
    conn
    |> visit("/feed/local")
    |> open_filters()
    |> assert_has("p", text: "This feed always shows content from this instance.")
  end

  test "the Remote feed shows its origin as fixed to other instances", %{conn: conn} do
    conn
    |> visit("/feed/remote")
    |> open_filters()
    |> assert_has("p", text: "This feed always shows content from other instances.")
  end

  test "the Public feed leaves its origin open", %{conn: conn} do
    conn
    |> visit("/feed/public")
    |> open_filters()
    |> assert_has("button[role=radio]", text: "This instance")
    |> refute_has("p", text: "This feed always shows content from")
  end
end
