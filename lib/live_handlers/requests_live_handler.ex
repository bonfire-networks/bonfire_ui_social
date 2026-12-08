defmodule Bonfire.Social.Requests.LiveHandler do
  use Bonfire.UI.Common.Web, :live_handler
  import Untangle

  @doc "Approves or declines a request, whatever it asked for: `Bonfire.Social.Requests` sends the decision to what decides that kind of request."
  def handle_event(
        "review",
        %{"request_id" => request_id, "decision" => decision},
        socket
      )
      when decision in ["approve", "decline"] do
    current_user = current_user_required!(socket)

    {decide, status} =
      if decision == "approve",
        do: {&Bonfire.Social.Requests.accept/2, :approved},
        else: {&Bonfire.Social.Requests.ignore/2, :declined}

    case decide.(request_id, current_user: current_user) do
      {:ok, _} ->
        socket = assign(socket, request_status: status, request_error: nil)

        # a list around the buttons that shows more than the request (eg. counts) asks to be told, through the `on_decided` it passed: `{component_module, component_id}`
        with {module, component_id} <- e(assigns(socket), :on_decided, nil) do
          Phoenix.LiveView.send_update(module,
            id: component_id,
            request_decided: %{request_id: request_id, status: status}
          )
        end

        {:noreply,
         if(status == :approved,
           do: assign_flash(socket, :info, l("Request approved")),
           else: socket
         )}

      reason ->
        error(reason, "Could not review request")

        # a request decided, withdrawn or replaced elsewhere can't be retried, so show where it stands now
        case current_request_status(request_id, current_user) do
          status when status == socket.assigns.request_status ->
            {:noreply,
             assign(socket, request_error: l("Could not update this request. Please try again."))}

          status ->
            {:noreply, assign(socket, request_status: status, request_error: nil)}
        end
    end
  end

  defp current_request_status(request_id, current_user) do
    Bonfire.Social.Requests.list_by_ids([request_id], current_user: current_user)
    |> List.first()
    |> Bonfire.Social.Requests.review_status() || :unavailable
  end
end
