defmodule Bonfire.UI.Social.Activity.DiscussionPreviewActionsLive do
  @moduledoc """
  Compact actions footer for discussion previews: who replied last and when, and how many replies the thread has, in place of `ActionsLive` (so the like/boost buttons and their preloads are skipped entirely). It loads both itself, one batch for the page's cards in `update_many/1`, so the lists it shows in, and their caches, hold none to go stale.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  prop activity, :any, default: nil
  prop object, :any, default: nil
  prop permalink, :string, default: nil
  prop reply_count, :any, default: 0
  prop activity_component_id, :string, default: nil
  prop showing_within, :atom, default: nil

  data last_reply, :any, default: nil
  data thread_reply_count, :integer, default: nil
  # `last_reply` can't tell: it stays nil for a thread without one
  data last_reply_loaded, :boolean, default: false

  def update_many(assigns_sockets) do
    [{first_assigns, first_socket} | _] = assigns_sockets
    current_user = current_user(first_assigns) || current_user(first_socket)

    # a signed-in page renders twice (static, then connected) while a guest's never connects: load once, on the render that stays
    load? = is_nil(current_user) or socket_connected?(first_socket)

    # only cards not loaded yet: a parent re-render brings fresh props, and must neither re-query nor blank the last reply
    loaded =
      for(
        {assigns, socket} <- assigns_sockets,
        load? and !socket.assigns[:last_reply_loaded],
        do: %{id: assigns.id, activity: assigns[:activity]}
      )
      |> case do
        [] ->
          %{}

        cards ->
          cards
          |> Bonfire.Social.Threads.attach_last_replies(current_user)
          |> Map.new(
            &{&1.id,
             %{
               last_reply: &1.last_reply,
               thread_reply_count: &1.thread_reply_count,
               last_reply_loaded: true
             }}
          )
      end

    Enum.map(assigns_sockets, fn {assigns, socket} ->
      socket
      |> assign(assigns)
      |> assign(Map.get(loaded, assigns.id, %{}))
    end)
  end
end
