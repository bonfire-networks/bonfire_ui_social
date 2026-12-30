defmodule Bonfire.UI.Social.DiscussionPreviewActionsTest do
  use ExUnit.Case, async: true

  # bucket this into the ui CI leg: bare `ExUnit.Case` skips the tag the extension case templates apply, so without it this also runs in the federation job catch-all
  @moduletag :ui

  alias Bonfire.UI.Social.Activity.DiscussionPreviewActionsLive

  describe "update_many/1" do
    setup do
      test_pid = self()

      Repatch.patch(Bonfire.Social.Threads, :attach_last_replies, fn cards, _user ->
        send(test_pid, {:last_replies_loaded, length(cards)})

        # "quiet" has no replies
        Enum.map(cards, fn card ->
          Map.merge(card, %{
            last_reply: if(card.id != "quiet", do: %{id: "a reply"}),
            thread_reply_count: if(card.id != "quiet", do: 3, else: 0)
          })
        end)
      end)

      :ok
    end

    defp card(id, socket_assigns \\ %{}),
      do:
        {%{id: id, activity: %{id: "activity_#{id}"}},
         %Phoenix.LiveView.Socket{assigns: Map.merge(%{__changed__: %{}}, socket_assigns)}}

    test "the page's cards get their last replies in one batch" do
      assert [
               %{assigns: %{last_reply: %{id: "a reply"}, thread_reply_count: 3}},
               %{assigns: %{last_reply: nil, thread_reply_count: 0}}
             ] =
               DiscussionPreviewActionsLive.update_many([card("a"), card("quiet")])

      assert_received {:last_replies_loaded, 2}
    end

    test "a card that already loaded it keeps it, without querying again" do
      loaded = %{last_reply: %{id: "earlier"}, last_reply_loaded: true}

      assert [%{assigns: %{last_reply: %{id: "earlier"}}}] =
               DiscussionPreviewActionsLive.update_many([card("a", loaded)])

      refute_received {:last_replies_loaded, _}
    end

    test "a card without replies isn't queried again either" do
      [socket] = DiscussionPreviewActionsLive.update_many([card("quiet")])
      assert_received {:last_replies_loaded, 1}

      DiscussionPreviewActionsLive.update_many([card("quiet", socket.assigns)])
      refute_received {:last_replies_loaded, _}
    end
  end
end
