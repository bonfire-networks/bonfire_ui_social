defmodule Bonfire.UI.Social.BulkDeleteLive do
  @moduledoc """
  "Delete some of my data": pick what to delete with the feed's filters, see how many items that selects and the feed of them, then confirm after a sudo check. The deletion runs as a background job (see `Bonfire.Social.BulkDelete`) that can be followed and cancelled on the federation status page.

  Props: `scope` (`:own`, the default and only scope: the current user's own activities).

  The count, the preview and the job all take their filters from this component's assigns through `Bonfire.Social.BulkDelete.selection_filters/3`, never from the request, so the preview shows exactly what the job selects. The confirm link carries the applied filters to `Bonfire.Me.SensitiveActions.DeleteData`, which checks them again.

  Limitations: only `:own` is supported, and only posts, replies and events (what `Bonfire.Social.BulkDelete` can delete). Nothing is selected until the filters have been applied once. To delete a whole profile instead, use the "Delete profile" page next to it under "Your data" in the settings.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  alias Bonfire.Social.BulkDelete
  alias Bonfire.UI.Social.FeedFiltersModalContentLive, as: Editor

  prop scope, :atom, default: :own

  data filters, :any
  data applied?, :boolean, default: false
  data count, :integer, default: nil
  data selection, :any, default: nil
  data error, :string, default: nil
  data federate, :boolean, default: true

  @status_path "/settings/user/federation_status"

  @doc "The rows of the filters editor that the scope offers: the ones that select what an item is or when it was made. `Nearby` is there when the geolocation extension declares it."
  def sections(:own) do
    [
      :object_types,
      :time_range,
      :time_before,
      :visibility,
      :exclude_interacted,
      :exclude_threads,
      :happening,
      :media_types,
      :hashtags
    ] ++
      Enum.filter([:nearby], &(&1 in Editor.sections()))
  end

  # the keep rows start on `BulkDelete.remote_defaults/0`, which `selection_filters/3` applies when they are left out; the visibility row is locked to public (see `visibility_locked/1`), as `selection_filters/3` forces it. The origin row only picks remote instances (see `origin_choices/1`)
  def sections(:remote) do
    [
      :origin,
      :object_types,
      :time_range,
      :time_before,
      :visibility,
      :exclude_interacted,
      :exclude_threads,
      :exclude_followed_by,
      :happening,
      :media_types,
      :hashtags
    ] ++
      Enum.filter([:nearby], &(&1 in Editor.sections()))
  end

  @doc "The filters the editor starts with: for `:remote` the defaults of its keep rules, the public visibility and the age (`BulkDelete.remote_older_than_days/0`) that `BulkDelete.selection_filters/3` applies, so the rows show what is in effect, and for `:own` none (\"Any time\"). Limitations: an age that is not one of the row's choices shows none selected."
  def initial_filters(:remote),
    do:
      BulkDelete.remote_defaults()
      |> Map.put(:visibility, [:public])
      |> Map.put(:time_limit_before, BulkDelete.remote_older_than_days())

  def initial_filters(_scope), do: %{}

  @doc "The choices of the visibility row the scope fixes: public only for `:remote`, none for `:own`."
  def visibility_locked(:remote), do: [:public]
  def visibility_locked(_scope), do: nil

  @doc "The props of the filters editor that lock the visibility row: only for `:remote`, as the editor takes no `nil` for them."
  def visibility_lock_props(:remote),
    do: [
      visibility_locked: visibility_locked(:remote),
      visibility_locked_reason:
        l("Only public posts can be pruned for now: you can't see the others.")
    ]

  def visibility_lock_props(_scope), do: []

  @doc "The choices of the origin row the scope offers: all of them for `:own`, and for `:remote` not `:local`, which `BulkDelete.selection_filters/3` refuses."
  def origin_choices(:remote), do: [:all, :remote]
  def origin_choices(_scope), do: [:all, :local, :remote]

  def update(%{apply_filters: filters}, socket) do
    {:ok, socket |> select(filters)}
  end

  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:scope, fn -> :own end)
     |> then(&assign(&1, :filters, &1.assigns[:filters] || initial_filters(&1.assigns.scope)))
     |> assign_new(:applied?, fn -> false end)
     |> assign_new(:count, fn -> nil end)
     |> assign_new(:selection, fn -> nil end)
     |> assign_new(:error, fn -> nil end)
     |> assign_new(:federate, fn -> true end)}
  end

  def handle_event("set_federate", params, socket) do
    {:noreply, assign(socket, :federate, params["federate"] == "true")}
  end

  # the filters from the editor are checked here, so that a refused set shows an error rather than a count
  defp select(socket, filters) do
    me = current_user(socket)
    scope = socket.assigns[:scope] || :own

    with {:ok, selection} <- BulkDelete.selection_filters(scope, me, filters),
         count when is_integer(count) <- BulkDelete.count(scope, me, filters) do
      assign(socket,
        filters: filters,
        applied?: true,
        count: count,
        selection: selection,
        error: nil
      )
    else
      other ->
        error(other, "Could not select what to delete")

        assign(socket,
          filters: filters,
          applied?: true,
          count: nil,
          selection: nil,
          error: l("These filters cannot be used to delete things.")
        )
    end
  end

  @doc "The page of the sudo check that confirms deleting what `filters` select of the user's data, which returns to the federation status page where the job can be followed."
  def confirm_path(user, filters, federate?, scope \\ :own) do
    Bonfire.Common.URIs.path(:sudo_confirm) <>
      "?" <>
      URI.encode_query(
        action: "Bonfire.Me.SensitiveActions.DeleteData",
        target:
          Bonfire.Common.Utils.maybe_apply(
            Bonfire.Me.SensitiveActions.DeleteData,
            :target,
            [user, filters, [federate: federate?, scope: scope]],
            fallback_return: ""
          ),
        go: @status_path
      )
  end

  @doc "The text for the number of items selected."
  def count_text(1), do: l("1 item will be deleted")
  def count_text(count), do: l("%{count} items will be deleted", count: count)

  @doc "The filters the preview feed is given: the selection, with all time as its window when none was chosen. A feed component goes back only a default number of days (30, unless the person's settings say otherwise) when no window is set, which would leave out the oldest items, the ones this is most used to delete. The count and the job have no such default."
  def preview_filters(%{time_limit: nil} = selection), do: %{selection | time_limit: 0}
  def preview_filters(selection), do: selection

  @doc "An id for the preview that changes with what is selected, so each selection mounts its own feed."
  def preview_id(filters), do: "bulk-delete-feed-#{:erlang.phash2(filters)}"
end
