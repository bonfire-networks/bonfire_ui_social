defmodule Bonfire.UI.Social.BackgroundProcessingStatusLive do
  use Bonfire.UI.Common.Web, :stateful_component

  Bonfire.Common.Settings.declare_settings_category(:data_import_status,
    name: l("Import status"),
    parent: :your_data,
    link: "/settings/user/import_status",
    scopes: [:user],
    order: 4
  )

  Bonfire.Common.Settings.declare_settings_category(:advanced_import_status,
    name: l("Import status"),
    parent: :advanced,
    link: "/settings/instance/import_status",
    scopes: [:instance],
    order: 2
  )

  Bonfire.Common.Settings.declare_settings_category(:advanced_federation_status,
    name: l("Federation status"),
    parent: :advanced,
    link: "/settings/user/federation_status",
    scopes: [:user],
    order: 1,
    if: {Bonfire.UI.Me.SettingsNavConditions, :federating_user?}
  )

  Bonfire.Common.Settings.declare_settings_category(:federation_status_instance,
    name: l("Federation status"),
    parent: :federation,
    link: "/settings/instance/federation_status",
    scopes: [:instance],
    order: 1,
    if: {Bonfire.UI.Me.SettingsNavConditions, :federating?}
  )

  prop selected_tab, :string, default: nil
  prop filters, :map, default: %{}
  prop per_page, :integer, default: 20
  prop page_title, :string, default: "Background Processing Status"
  prop page, :string, default: "background_processing_status_live"
  # current_user by default
  prop scope, :atom, default: nil

  @impl true
  def update(assigns, socket) do
    current_user = current_user(assigns) || current_user(socket)

    {:ok,
     socket
     |> assign(assigns)
     |> then(&assign(&1, :scope, allowed_scope(&1.assigns[:scope], &1)))
     |> assign(:filters, normalize_filters(assigns.filters, assigns.selected_tab))
     |> assign_new(:current_page, fn -> 1 end)
     #  |> assign(:back, true)
     #  |> assign(:page_header_aside, [
     #    {Bonfire.UI.Social.ImportRefreshLive, [feed_id: :import_history]}
     #  ])
     |> load_jobs_and_maybe_stats(current_user)}
  end

  @impl true
  def handle_event("refresh", _attrs, socket) do
    {:noreply, load_jobs_and_maybe_stats(socket)}
  end

  @impl true
  def handle_event("filter", %{"type" => type}, socket) do
    filters = Map.put(socket.assigns.filters || %{}, :type, if(type == "", do: nil, else: type))
    socket = assign(socket, filters: filters, current_page: 1)
    {:noreply, assign_jobs(socket)}
  end

  @impl true
  def handle_event("filter", %{"status" => status}, socket) do
    filters =
      Map.put(socket.assigns.filters || %{}, :status, if(status == "", do: nil, else: status))

    socket = assign(socket, filters: filters, current_page: 1)
    {:noreply, assign_jobs(socket)}
  end

  @impl true
  def handle_event("clear_filters", _params, socket) do
    {:noreply,
     socket
     |> assign(
       filters:
         normalize_filters(
           Map.merge(socket.assigns.filters || %{}, %{type: nil, status: nil}),
           socket.assigns.selected_tab
         ),
       current_page: 1
     )
     |> load_jobs_and_maybe_stats()}
  end

  @impl true
  def handle_event("next_page", _params, socket) do
    socket = assign(socket, current_page: socket.assigns.current_page + 1)
    {:noreply, assign_jobs(socket)}
  end

  @impl true
  def handle_event("prev_page", _params, socket) do
    socket = assign(socket, current_page: max(1, socket.assigns.current_page - 1))
    {:noreply, assign_jobs(socket)}
  end

  @impl true
  def handle_event("cancel_jobs_by_type", %{"type" => type}, socket) do
    current_user = current_user(socket)
    user_id = id(current_user)
    username = e(current_user, :character, :username, nil)

    {count, _} =
      Bonfire.Common.ObanHelpers.cancel_jobs_by_type_for_user(repo(), user_id, username, type)

    {:noreply,
     load_jobs_and_maybe_stats(socket)
     |> assign_flash(:info, l("Cancelled %{count} jobs", count: count))}
  rescue
    error ->
      debug(error, "Error cancelling jobs")
      {:noreply, assign_error(socket, l("Failed to cancel jobs"))}
  end

  # everyone's jobs only for those who may configure the instance; anyone else, e.g. a role that may only look at the instance settings tab, sees their own
  defp allowed_scope(:instance_wide, socket) do
    if Bonfire.Common.Settings.can_configure_instance?(socket) == true,
      do: :instance_wide,
      else: nil
  end

  defp allowed_scope(scope, _socket), do: scope

  defp load_jobs(socket, current_user) do
    current_user = current_user || current_user(socket)
    filters = socket.assigns.filters
    page = socket.assigns.current_page || 1
    per_page = socket.assigns.per_page || 20
    scope = socket.assigns.scope

    # Guard: if not instance_wide and current_user is nil, return empty jobs
    if scope != :instance_wide and is_nil(current_user) do
      %{jobs: [], has_more: false}
    else
      {user_id, username} =
        if scope == :instance_wide do
          {nil, nil}
        else
          {id(current_user), e(current_user, :character, :username, nil)}
        end

      jobs =
        Bonfire.Common.ObanHelpers.list_jobs(
          repo(),
          user_id,
          username,
          limit: per_page + 1,
          offset: (page - 1) * per_page,
          filters: filters
        )

      has_more = length(jobs) == per_page + 1

      %{jobs: Enum.take(jobs, per_page), has_more: has_more}
    end
  end

  defp assign_jobs(socket, current_user \\ nil) do
    %{jobs: jobs, has_more: has_more} = load_jobs(socket, current_user)
    assign(socket, jobs: jobs |> format_jobs(), has_more: has_more)
  end

  defp load_jobs_and_maybe_stats(socket, current_user \\ nil) do
    current_user = current_user || current_user(socket)
    %{jobs: jobs, has_more: has_more} = load_jobs(socket, current_user)
    scope = socket.assigns.scope

    if jobs != [] do
      stats =
        if has_more or (socket.assigns.current_page || 1) != 1 do
          fetch_import_stats(current_user, e(socket.assigns, :selected_tab, nil), nil, scope)
        else
          fetch_import_stats(current_user, e(socket.assigns, :selected_tab, nil), jobs, scope)
        end
        |> debug("computed_stats")

      assign(socket, stats: stats, jobs: jobs |> format_jobs(), has_more: has_more)
    else
      assign(socket, stats: %{}, jobs: jobs |> format_jobs(), has_more: has_more)
    end
  end

  defp normalize_filters(filters, nil), do: filters

  defp normalize_filters(filters, type_group) do
    filters
    # |> Map.put(:type, type_group_op_codes(type_group))
    |> Map.put(:queue, type_group_queues(type_group))
  end

  defp identifier(%{"identifier" => identifier}), do: identifier
  defp identifier(%{"id" => identifier}), do: identifier
  defp identifier(%{"activity_id" => identifier}), do: identifier
  defp identifier(%{"activity" => %{"id" => identifier}}), do: identifier
  defp identifier(%{"params" => %{"id" => identifier}}), do: identifier
  defp identifier(_), do: nil

  defp fetch_users_by_identifiers(identifiers) when identifiers != [] do
    # Try to fetch users by username first, but only for string identifiers
    string_identifiers = Enum.filter(identifiers, &is_binary/1)

    users_by_username =
      if string_identifiers != [] do
        Bonfire.Me.Characters.by_usernames(string_identifiers)
        |> debug("lsited")
        |> Map.new(fn user -> {e(user, :username, nil), user} end)
        |> debug("maopped")
      else
        %{}
      end

    # # For remaining identifiers, try fetching by AP ID or other methods
    # remaining_identifiers = identifiers -- Map.keys(users_by_username)

    # users_by_ap_id =
    #   if remaining_identifiers != [] do
    #     remaining_identifiers
    #     |> Enum.map(fn identifier ->
    #       case Bonfire.Federate.ActivityPub.AdapterUtils.get_by_url_ap_id_or_username(identifier) do
    #         {:ok, user} -> {identifier, user}
    #         _ -> nil
    #       end
    #     end)
    #     |> Enum.reject(&is_nil/1)
    #     |> Map.new()
    #   else
    #     %{}
    #   end

    users_by_username
    # |> Map.merge(users_by_ap_id)
  end

  defp fetch_users_by_identifiers([]), do: %{}

  defp fetch_import_stats(current_user, selected_tab, jobs, scope) do
    # Guard: if not instance_wide and current_user is nil, return empty stats
    if scope != :instance_wide and is_nil(current_user) do
      %{}
    else
      {user_id, username} =
        if scope == :instance_wide do
          {nil, nil}
        else
          {id(current_user), e(current_user, :character, :username, nil)}
        end

      # types = selected_tab && type_group_op_codes(selected_tab)
      queues = selected_tab && type_group_queues(selected_tab)

      # Only apply type group filter if selected_tab is set and not a single type filter
      jobs =
        cond do
          is_list(jobs) ->
            jobs

          is_list(queues) ->
            Bonfire.Common.ObanHelpers.list_jobs(
              repo(),
              user_id,
              username,
              limit: 10000,
              filters: %{queue: queues}
            )

          # is_list(types) ->
          #   Bonfire.Common.ObanHelpers.list_jobs(
          #     repo(),
          #     user_id,
          #     username,
          #     limit: 10000,
          #     filters: %{type: types}
          #   )

          true ->
            Bonfire.Common.ObanHelpers.list_jobs(
              repo(),
              user_id,
              username,
              limit: 10000
            )
        end

      basic_stats =
        Bonfire.Common.ObanHelpers.job_stats(
          repo(),
          user_id,
          username,
          %{
            # type: types || nil,
            queue: queues || nil
          }
        )
        |> debug("actual_job_states_in_db")

      # Debug: show actual states that exist
      _actual_states = jobs |> Enum.map(& &1.state) |> Enum.uniq() |> debug("unique_states_found")

      # Compute enhanced statistics
      compute_enhanced_stats(basic_stats, jobs)
      # rescue
      #   error ->
      #     error(error, "Error fetching import stats")
      #     %{}
    end
  end

  defp compute_enhanced_stats(basic_stats, jobs) do
    total_jobs = Enum.sum(Map.values(basic_stats))

    # Calculate meaningful metrics
    completed = Map.get(basic_stats, "completed", 0)
    pre_existing = count_pre_existing_jobs(jobs)
    successful = completed + pre_existing

    active_jobs =
      Map.get(basic_stats, "executing", 0) +
        Map.get(basic_stats, "available", 0) +
        Map.get(basic_stats, "scheduled", 0) +
        Map.get(basic_stats, "retryable", 0)

    failed_jobs =
      Map.get(basic_stats, "discarded", 0) +
        Map.get(basic_stats, "cancelled", 0) - pre_existing

    # the rate only counts jobs that have finished, so queued or running ones don't lower it, and there is no rate until something has finished
    finished_jobs = successful + failed_jobs

    success_rate =
      if finished_jobs > 0, do: Float.round(successful / finished_jobs * 100, 1), else: nil

    # Count by operation type

    %{
      # Enhanced metrics
      total: total_jobs,
      successful: successful,
      active: active_jobs,
      failed: failed_jobs,
      success_rate: success_rate,
      by_operation: count_by_operation_type(jobs),

      # Original basic stats for backward compatibility
      raw_stats: basic_stats
    }
  end

  defp count_pre_existing_jobs(jobs) do
    jobs
    |> Enum.count(fn job ->
      format_errors(job.errors) in pre_existing_data_errors()
    end)
  end

  defp count_by_operation_type(jobs) do
    # Start with all operation types set to 0
    # all_operations = all_operation_types()

    # Count actual jobs by operation type
    _actual_counts =
      jobs
      |> Enum.group_by(fn job -> get_in(job.args, ["op"]) end)
      |> Enum.map(fn {op_code, job_list} ->
        # a group that holds any remote prune is named for what it is, not as one's own data
        scope = if Enum.any?(job_list, &(&1.args["scope"] == "remote")), do: "remote"
        {op_code, format_operation_type(op_code, scope), length(job_list)}
      end)

    # |> Enum.into(%{})

    # Merge actual counts with all types (actual counts override 0 defaults)
    # Map.merge(all_operations, actual_counts)
  end

  # defp all_operation_types do
  #   %{
  #     l("Follow") => 0,
  #     l("Block") => 0
  #     # l("Silence") => 0,
  #     # l("Ghost") => 0,
  #     # l("Bookmark") => 0,
  #     # l("Like") => 0,
  #     # l("Boost") => 0,
  #     # l("Circle") => 0
  #   }
  # end

  defp pre_existing_data_errors,
    do: [
      "Subject id: has already been taken",
      "You already boosted this."
    ]

  defp format_jobs(jobs) do
    # Extract all identifiers for batch user lookup
    identifiers =
      jobs
      |> Enum.map(&identifier/1)
      |> debug("idds")
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()

    # Batch fetch users to avoid N+1
    users_by_identifier = fetch_users_by_identifiers(identifiers)

    media_urls = media_urls(jobs)

    jobs
    |> Enum.map(&format_job(&1, users_by_identifier, media_urls))

    # rescue
    #   error ->
    #     error(error, "Error fetching job identifers")
    #     []
  end

  # where each remote media job's file comes from, in one query (a job for a row that is gone has no entry)
  defp media_urls(jobs) do
    ids =
      for %{args: %{"media_id" => id}} <- jobs, is_binary(id), uniq: true, do: id

    with [_ | _] <- ids,
         {:ok, rows} <- Bonfire.Common.Utils.maybe_apply(Bonfire.Files.Media, :many, [[id: ids]]) do
      Map.new(rows, &{&1.id, media_source(&1)})
    else
      _ -> %{}
    end
  end

  # the origin once the row has been filled (its `path` is then our own storage), as `Bonfire.Files.InlineMedia` reads the urls a row was fetched from
  defp media_source(%{metadata: %{} = metadata, path: path}) do
    case List.wrap(Map.get(metadata, "urls") || Map.get(metadata, :urls)) do
      [origin | _] when is_binary(origin) and origin != "" -> origin
      _ -> path
    end
  end

  defp media_source(%{path: path}), do: path

  # a remote media job has no op in its args: its queue says what it does
  defp job_op(%{queue: "remote_media"}), do: "remote_media"
  defp job_op(job), do: get_in(job.args, ["op"])

  defp format_job(job, users_by_identifier, media_urls) do
    op_code = job_op(job)
    op_type = format_operation_type(op_code, job.args["scope"])
    identifier = identifier(job.args) || Map.get(media_urls, job.args["media_id"])
    target_user = if identifier, do: Map.get(users_by_identifier, identifier)

    # Extract error for special handling
    extracted_error =
      job.errors
      |> format_errors()
      |> case do
        nil -> nil
        err -> String.trim(err)
      end

    # Special case: circles_import + "Subject id: has already been taken"
    is_pre_existing = extracted_error in pre_existing_data_errors()

    %{
      id: job.id,
      op_code: op_code,
      operation: op_type,
      scope: job.args["scope"],
      identifier: identifier,
      context: e(job.args, "params", "inbox", nil) || e(job.args, "context", nil),
      target_user: target_user,
      state: if(is_pre_existing, do: "pre_existing", else: job.state),
      inserted_at: job.inserted_at,
      completed_at: job.completed_at,
      attempted_at: job.attempted_at,
      error: if(!is_pre_existing, do: extracted_error),
      # what the job noted as worth a look though it went on (e.g. an incoming activity's signatures, see `ActivityPub.Federator.Worker.note/3`)
      notes: e(job.meta, "notes", nil),
      attempt: job.attempt,
      max_attempts: job.max_attempts
    }
  end

  # defp type_group_op_codes("import"),
  #   do: [
  #     "follows_import",
  #     "blocks_import",
  #     "silences_import",
  #     "ghosts_import",
  #     "bookmarks_import",
  #     "circles_import",
  #     "outbox_import",
  #     "outbox_creations_import",
  #     "likes_import",
  #     "boosts_import"
  #   ]

  # defp type_group_op_codes("federation"),
  #   do: [
  #     "fetch_remote",
  #     "publish",
  #     "publish_one",
  #     "incoming_ap_doc",
  #     "incoming_unverified_ap_doc"
  #   ]

  # defp type_group_op_codes(_), do: []

  # The Oban queue names of a type group (a tab), from the groups configured next to the queues (nil for an unknown tab).
  defp type_group_queues("federation"),
    do: Enum.map(Bonfire.Common.ObanPresets.federation_queues(), &to_string/1)

  defp type_group_queues("import") do
    case Bonfire.Common.ObanPresets.queue_group("import") do
      nil -> nil
      queues -> Enum.map(queues, &to_string/1)
    end
  end

  defp type_group_queues(_), do: nil

  # a bulk delete is the person's own data unless its job says it is an instance admin's prune of remote posts
  defp format_operation_type("bulk_delete", "remote"), do: l("Delete some data")
  defp format_operation_type(op_code, _scope), do: format_operation_type(op_code)

  defp format_operation_type("fetch_remote"), do: l("Fetch content")
  defp format_operation_type("publish"), do: l("Prep for federation")
  defp format_operation_type("publish_one"), do: l("Outgoing federation")
  defp format_operation_type("incoming_ap_doc"), do: l("Incoming federation")
  defp format_operation_type("remote_media"), do: l("Fetching remote file")
  defp format_operation_type("bulk_delete"), do: l("Delete some of my data")

  defp format_operation_type("incoming_unverified_ap_doc"),
    do: l("Incoming federation (unverified)")

  # an import op is named by the extension that handles it (see `Bonfire.Common.ImportModule`), so a new kind of import needs nothing here
  defp format_operation_type(other), do: Bonfire.Common.Import.op_label(other) || other

  defp format_state("pre_existing"), do: {l("Pre-existing"), "text-info/70"}
  defp format_state("completed"), do: {l("Completed"), "text-success"}
  defp format_state("failed"), do: {l("Failed (will attempt again)"), "text-error"}
  defp format_state("executing"), do: {l("Running"), "text-warning"}
  defp format_state("available"), do: {l("Queued"), "text-info"}
  defp format_state("scheduled"), do: {l("Scheduled"), "text-info"}
  defp format_state("retryable"), do: {l("Retrying"), "text-warning"}
  defp format_state("cancelled"), do: {l("Cancelled"), "text-muted"}
  defp format_state("discarded"), do: {l("Failed"), "text-error"}
  defp format_state(other), do: {other, "text-base-content"}

  # Icon for each state (iconify format)
  def state_icon("pre_existing"), do: "heroicons:information-circle"
  def state_icon("completed"), do: "heroicons:check-circle"
  def state_icon("failed"), do: "heroicons:exclamation-circle"
  def state_icon("executing"), do: "heroicons:arrow-path"
  def state_icon("available"), do: "heroicons:clock"
  def state_icon("scheduled"), do: "heroicons:calendar"
  def state_icon("retryable"), do: "heroicons:arrow-path"
  def state_icon("cancelled"), do: "heroicons:x-circle"
  def state_icon("discarded"), do: "heroicons:x-circle"
  def state_icon(_), do: "heroicons:question-mark-circle"

  # Left border color class for each state
  def state_border_class("pre_existing"), do: "border-l-4 border-l-info/50"
  def state_border_class("completed"), do: "border-l-4 border-l-success"
  def state_border_class("failed"), do: "border-l-4 border-l-error"
  def state_border_class("executing"), do: "border-l-4 border-l-warning"
  def state_border_class("available"), do: "border-l-4 border-l-info"
  def state_border_class("scheduled"), do: "border-l-4 border-l-info"
  def state_border_class("retryable"), do: "border-l-4 border-l-warning"
  def state_border_class("cancelled"), do: "border-l-4 border-l-base-content/30"
  def state_border_class("discarded"), do: "border-l-4 border-l-error"
  def state_border_class(_), do: "border-l-4 border-l-base-content/20"

  # Extract domain from URL for friendlier display
  def extract_domain(url) when is_binary(url) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _ -> url
    end
  end

  def extract_domain(other), do: other

  # What a job is doing, picked by its op code (never by matching its label, which is translated), with optional context
  def friendly_operation(op_code, context \\ nil)

  # Fetch content with specific context - provide detailed info for admins
  def friendly_operation("fetch_remote", "fix_in_reply_to"), do: l("Fetching parent post")
  def friendly_operation("fetch_remote", "fix_replies"), do: l("Fetching replies")
  def friendly_operation("fetch_remote", "fix_context"), do: l("Fetching thread context")
  def friendly_operation("fetch_remote", "Object.normalize"), do: l("Normalizing object")

  def friendly_operation("fetch_remote", "fetch_fresh_object_from_id"),
    do: l("Fetching fresh object")

  def friendly_operation("fetch_remote", "handle_incoming"), do: l("Processing incoming")

  def friendly_operation("fetch_remote", detail) when is_binary(detail),
    do: l("Fetching content") <> " (#{detail})"

  def friendly_operation("fetch_remote", _), do: l("Fetching content")

  # Other federation operations
  def friendly_operation("incoming_ap_doc", _), do: l("Receiving activity")
  def friendly_operation("incoming_unverified_ap_doc", _), do: l("Receiving activity")
  def friendly_operation("publish_one", _), do: l("Sending activity")
  def friendly_operation("publish", _), do: l("Preparing to send")
  def friendly_operation("remote_media", _), do: l("Fetching remote file")
  def friendly_operation("bulk_delete", _), do: l("Deleting some of your data")

  # an import op says what its jobs do through the extension that handles it, else its label, else its code
  def friendly_operation(op_code, detail) do
    name = Bonfire.Common.Import.op_phrase(op_code) || format_operation_type(op_code)

    if is_binary(detail), do: "#{name} (#{detail})", else: name
  end

  @doc "As `friendly_operation/2`, for a job whose `\"scope\"` arg is `scope`: a bulk delete of scope `\"remote\"` is not one's own data."
  def friendly_operation("bulk_delete", _context, "remote"), do: l("Deleting some data")
  def friendly_operation(op_code, context, _scope), do: friendly_operation(op_code, context)

  defp format_errors(errors) when is_list(errors) do
    errors
    |> Enum.map_join("\n", fn
      %{"error" => error} -> extract_core_error(error)
      error when is_binary(error) -> extract_core_error(error)
      error -> inspect(error)
    end)
  end

  defp format_errors(errors), do: extract_core_error(errors)

  # Oban stores a job's failure as `"<Worker> failed with <inspected reason>"`: a cancel's code is read back from that text to write it out here
  defp extract_core_error(error) when is_binary(error) do
    case Regex.run(~r/failed with (.+)$/, error) do
      [_, core_error] -> cancel_reason_msg(core_error) || legacy_error_msg(core_error)
      _ -> error
    end
  end

  defp extract_core_error(error), do: inspect(error)

  defp legacy_error_msg(core_error) do
    core_error
    |> String.trim_leading("{")
    |> String.trim_trailing("}")
    |> String.replace(":error, ", "")
    |> String.replace("\"", "")
    |> String.replace("\\n", "\n")
    |> Types.maybe_to_atom()
    |> Bonfire.Common.Errors.error_msg({:error, ...})
  end

  # a cancel's reason as Oban inspects it: a code (`{:cancel, :not_public}`), a code and its detail (`{:cancel, {:not_permitted, "..."}}`, eg. what was looked for, or the refusal's own message), or text written where it was made (`{:cancel, "..."}`)
  defp cancel_reason_regex,
    do:
      ~r/^\{:cancel, (?::(?<code>\w+)|\{:(?<code_of_detail>\w+), "(?<detail>.*)"\}|"(?<text>.*)")\}$/

  # the message for a cancelled job's reason, nil if the reason is not a cancel of one of those shapes
  defp cancel_reason_msg(core_error) do
    case Regex.named_captures(cancel_reason_regex(), core_error) do
      %{"code" => code} when code != "" ->
        cancel_reason(code) || Bonfire.Fail.get_error_msg(code) || code

      %{"code_of_detail" => code, "detail" => detail} when code != "" ->
        case cancel_reason(code) do
          nil -> uninspect(detail)
          msg -> "#{msg} (#{uninspect(detail)})"
        end

      %{"text" => text} when text != "" ->
        uninspect(text)

      _ ->
        nil
    end
  end

  # the escapes `inspect/1` adds to a string's quotes and newlines
  defp uninspect(text), do: text |> String.replace(~S(\"), ~S(")) |> String.replace("\\n", "\n")

  # why a federation job was cancelled, by the code its worker or the adapter cancelled it with. Nil for a code with no message here: a code with a detail then shows the detail alone (the adapter's detail is the `Bonfire.Fail`'s own message), and a code alone shows `Bonfire.Fail`'s message for it, else the code
  defp cancel_reason("skip"), do: l("Skipped")
  defp cancel_reason("ignore"), do: l("Ignored")

  defp cancel_reason("already_exists"),
    do: l("Already received: the activity or object is stored here already")

  defp cancel_reason("not_deleted"),
    do: l("The origin still has the object, so the deletion could not be verified")

  defp cancel_reason("not_found"),
    do:
      l(
        "Not found: something the activity refers to is not held here, and its origin does not serve it"
      )

  defp cancel_reason("wrong_id_host"),
    do: l("The remote document's id is not on the host it was served from, so it was refused")

  defp cancel_reason("not_contained"),
    do: l("The remote object's id is not on its owner's host, so it was refused")

  defp cancel_reason("local_id_claimed"),
    do: l("The remote document claims an id on this instance, so it was refused")

  defp cancel_reason("owner_change_not_allowed"),
    do: l("The update would change the object's owner, which is not allowed")

  defp cancel_reason("not_in_also_known_as"),
    do: l("The move was refused: its target does not list the origin as one of its aliases")

  defp cancel_reason("nothing_to_undo"),
    do: l("There is nothing to undo: the activity it undoes is not held here")

  defp cancel_reason("not_public"), do: l("The boosted post is not public, so it was not boosted")

  defp cancel_reason("not_allowed"),
    do: l("This instance does not federate with the origin, so the activity was refused")

  defp cancel_reason("reserved_address"),
    do:
      l(
        "The remote host resolves to a private or reserved network address, so this instance did not connect to it"
      )

  defp cancel_reason("remote_refused"), do: l("The remote instance refused the request")

  defp cancel_reason("no_federation_module_match"),
    do: l("Nothing on this instance handles this kind of activity")

  defp cancel_reason("not_permitted"), do: l("Refused by the boundaries on this instance")

  defp cancel_reason("rejected"), do: l("Refused by the federation rules of this instance")
  defp cancel_reason(_), do: nil
end
