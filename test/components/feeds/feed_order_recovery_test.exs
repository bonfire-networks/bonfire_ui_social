defmodule Bonfire.UI.Social.FeedOrderRecoveryTest do
  @moduledoc """
  The feed's sort must not be a form LiveView recovers: replaying it after a reconnect reloads the feed even for an unchanged order, throwing the reader away from their post.
  """
  use Bonfire.UI.Social.ConnCase, async: System.get_env("TEST_UI_ASYNC") != "no"
  @moduletag :ui

  test "the sort is buttons, not a form to recover" do
    account = fake_account!()
    me = fake_user!(account)

    conn(user: me, account: account)
    |> visit(Bonfire.UI.Social.FeedNavigation.build_path(:explore))
    |> wait_async()
    |> assert_has("button[data-role=feed_order_option]")
    |> refute_has("form[phx-change=set_feed_order]")
  end
end
