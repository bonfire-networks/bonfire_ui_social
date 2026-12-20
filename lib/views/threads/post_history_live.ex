defmodule Bonfire.UI.Social.PostHistoryLive do
  use Bonfire.UI.Common.Web, :surface_live_view

  on_mount {Bonfire.UI.Common.LivePlugs.RequireUidParams, ["id"]}
  on_mount {LivePlugs, [Bonfire.UI.Me.LivePlugs.LoadCurrentUser]}

  def mount(_params, _session, socket) do
    # is_guest? = is_nil(current_user_id(socket))

    {:ok,
     socket
     |> assign(
       page_title: l("Version history"),
       page: "history",
       activity: nil,
       post: nil,
       object: nil,
       object_id: nil,
       object_not_permitted: nil,
       remote_interaction_url: nil,
       post_id: nil,
       back: true
     )}
  end

  def handle_params(%{"id" => id} = _params, _url, socket) when is_binary(id) do
    debug(id, "object_id")

    socket =
      socket
      |> assign(
        # params: params,
        object_id: id
        # thread_id: id
      )

    with %Phoenix.LiveView.Socket{} = socket <-
           Bonfire.Social.Objects.LiveHandler.load_object_assigns(socket) do
      {:noreply, socket}
    else
      {:error, e} ->
        {:noreply, assign_error(socket, e)}

      other ->
        error(other)
        {:noreply, socket}
    end
  end
end
