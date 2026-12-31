defmodule Bonfire.UI.Social.DiscussionLive do
  use Bonfire.UI.Common.Web, :surface_live_view

  on_mount {Bonfire.UI.Common.LivePlugs.RequireUidParams, ["reply_id"]}
  on_mount {LivePlugs, [Bonfire.UI.Me.LivePlugs.LoadCurrentUser]}

  def mount(params, session, socket) do
    # is_guest? = is_nil(current_user_id(socket))

    {:ok,
     socket
     |> assign(
       page_title: l("Discussion"),
       thread_title: "Discussion",
       conversation?: false,
       page: "discussion",
       showing_within: :thread,
       # search_placeholder: l("Search this discussion"),
       #  to_circles: [],
       no_mobile_header: true,
       participants: nil,
       #  smart_input_opts: %{prompt: l("Reply to this discussion")},
       activity: nil,
       post: nil,
       object: nil,
       object_not_permitted: nil,
       object_boundary: nil,
       invitation: nil,
       remote_interaction_url: nil,
       object_id: nil,
       post_id: nil,
       reply_id: nil,
       thread_id: nil,
       back: true,
       #  reply_id: nil,
       page_info: nil,
       replies: nil,
       threaded_replies: nil,
       include_path_ids: nil,
       include_descendants_of: nil,
       thread_mode:
         (maybe_to_atom(e(params, "mode", nil)) ||
            Settings.get(
              [Bonfire.UI.Social.ThreadLive, :thread_mode],
              nil,
              assigns(socket)[:__context__]
            ))
         |> debug("thread mode"),
       #  url: nil,
       search_placeholder: nil,
       #  to_boundaries: nil,
       loading: false,
       accepts_markdown?: http_accepts?(session, "text/markdown"),
       opened_links: session["opened_links"]
     )}
  end

  def handle_params(%{"id" => "comment_" <> comment_id} = _params, _url, socket)
      when is_binary(comment_id) do
    debug(comment_id, "comment_id that needs redirection")

    # Try to find the thread_id for this comment (optimized query)
    current_user = current_user(socket)

    with thread_id when is_binary(thread_id) <-
           Bonfire.Social.Threads.fetch_thread_id(comment_id, current_user: current_user) do
      redirect_to_thread_comment(socket, thread_id, comment_id)
    else
      error ->
        debug(error, "Could not find thread for comment")

        {:noreply,
         assign_error(socket, l("Comment not found or you don't have permission to view it"))}
    end
  end

  def handle_params(%{"id" => id} = params, _url, socket) when is_binary(id) do
    debug(id, "object_id")

    reply_id = e(params, "reply_id", nil)

    # a `.md` suffix on the URL, or an `Accept: text/markdown` request, serves the markdown download of this object instead of the HTML view (same as `Bonfire.UI.Posts.PostLive`)
    maybe_md_id = String.replace_suffix(reply_id || id, ".md", "")

    if (maybe_md_id != id and maybe_md_id != reply_id) or assigns(socket)[:accepts_markdown?] do
      {:noreply, redirect_to(socket, "/discussion/markdown/#{maybe_md_id}")}
    else
      do_handle_params(params, id, reply_id, socket)
    end
  end

  defp do_handle_params(params, id, reply_id, socket) do
    socket =
      socket
      |> assign(
        params: params,
        object_id: id,
        thread_id: id,
        reply_id: reply_id,
        #  url: url
        include_descendants_of:
          Bonfire.Social.Threads.LiveHandler.maybe_include_descendants_of(
            reply_id,
            e(params, "level", nil),
            e(assigns(socket), :__context__, nil) || assigns(socket)
          ),
        include_path_ids:
          Bonfire.Social.Threads.LiveHandler.maybe_include_path_ids(
            reply_id,
            e(params, "level", nil),
            e(assigns(socket), :__context__, nil) || assigns(socket)
          )
      )

    with %Phoenix.LiveView.Socket{} = socket <-
           Bonfire.Social.Objects.LiveHandler.load_object_assigns(socket) do
      case Bonfire.Social.Objects.LiveHandler.reply_in_thread(socket, reply_id) do
        nil ->
          mark_conversation_seen(socket)

          {:noreply,
           socket
           |> Bonfire.Social.Objects.LiveHandler.assign_thread_bell()
           |> Bonfire.Social.Objects.LiveHandler.maybe_assign_invitation(params)}

        in_thread ->
          {:noreply, redirect_to(socket, in_thread)}
      end
    else
      {:error, e} ->
        {:noreply, assign_error(socket, e)}

      other ->
        error(other)
        {:noreply, socket}
    end
  end

  # opening a direct message's page reads the conversation, eg. from a push notification. Only once connected, so it isn't done twice per visit
  defp mark_conversation_seen(%{assigns: %{conversation?: true} = assigns} = socket) do
    if socket_connected?(socket) && current_user_id(socket) do
      thread_id = e(assigns[:activity], :replied, :thread_id, nil) || assigns[:thread_id]

      maybe_apply(Bonfire.Messages, :mark_thread_seen, [thread_id, socket], fallback_return: nil)
    end
  end

  defp mark_conversation_seen(_socket), do: nil

  defp redirect_to_thread_comment(socket, thread_id, comment_id) do
    debug(thread_id, "redirecting to thread")

    redirect_path = "/discussion/#{thread_id}/reply/#{comment_id}"

    {:noreply,
     socket
     |> redirect_to(redirect_path)}
  end
end
