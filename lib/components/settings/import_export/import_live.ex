defmodule Bonfire.UI.Social.ImportLive do
  use Bonfire.UI.Common.Web, :stateful_component

  Bonfire.Common.Settings.declare_settings_category(:data_import,
    name: l("Import"),
    parent: :your_data,
    link: "/settings/user/import",
    scopes: [:user],
    order: 2
  )

  Bonfire.Common.Settings.declare_settings_category(:privacy_blocks_import,
    name: l("Import block lists"),
    parent: :privacy_safety,
    link: "/settings/user/blocks_import",
    scopes: [:user],
    order: 7
  )

  Bonfire.Common.Settings.declare_settings_category(:privacy_instance_blocks_import,
    name: l("Import block lists"),
    parent: :privacy_safety,
    link: "/settings/instance/blocks_import",
    scopes: [:instance],
    order: 7,
    access: [edit: :block, read: :mediate]
  )

  Settings.declare_instance_tab(:blocks_import, access: [edit: :block, read: :mediate])

  prop selected_tab, :any
  prop scope, :atom, default: nil
  prop type, :atom, default: nil

  @instance_wide_types ~w(blocks ghosts silences)

  def update(assigns, socket) do
    {:ok,
     socket
     |> assign(assigns)
     |> assign(
       trigger_submit: false,
       uploaded_files: [],
       page_title: "Blocks Import"
     )
     |> assign_new(:staged, fn -> nil end)
     |> assign_new(:staging, fn -> false end)
     # set when a link pasted with no type is read by none of the sources
     |> assign_new(:nothing_found, fn -> false end)
     # the label of the picked type when it found nothing at the link and the sources detected for it are listed instead
     |> assign_new(:fallback_from, fn -> nil end)
     # the fediverse object a pasted link points at: `:looking` while it is looked up, then `%{kind: :account | :post, object: _}`
     |> assign_new(:fediverse, fn -> nil end)
     # set once an import of a staged file is queued, to say it started and where to follow it
     |> assign_new(:import_started, fn -> false end)
     # the type picked in the dropdown, as the form sent it, so an upload is staged by the source that type names
     |> assign_new(:import_type, fn -> nil end)
     # the link a suggested blocklist's button filled in
     |> assign_new(:prefill_link, fn -> nil end)
     |> assign(:subscriptions, kept_links(Map.merge(assigns(socket), assigns)))
     |> allow_upload(:file,
       accept: ~w(.csv .json .zip .xml .ics),
       # an archive with media is much bigger than a list
       max_file_size:
         Bonfire.Common.Config.get([Bonfire.UI.Social.ImportLive, :max_upload_size], 500_000_000),
       max_entries: 1,
       auto_upload: true,
       progress: &handle_progress/3
     )}
  end

  # a whole file (an account archive, a WordPress export…) is staged as soon as its upload finishes, so the person can pick from what it holds before importing anything
  def handle_progress(:file, %{done?: true, client_name: client_name} = entry, socket) do
    type = staging_type(e(assigns(socket), :import_type, nil), client_name)

    # only someone signed in has a file to stage, and only a block list is imported instance-wide
    if not is_nil(current_user(socket)) and
         not is_nil(Bonfire.Common.Import.archive_source(type)) and
         stages_in_scope?(socket, type) do
      # LiveView deletes its copy of the upload once this callback returns, so it's copied for the staging that runs after
      copy =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          copy =
            Path.join(
              System.tmp_dir!(),
              "upload-#{Needle.UID.generate()}#{String.downcase(Path.extname(client_name))}"
            )

          File.cp!(path, copy)
          {:ok, copy}
        end)

      # read in the background, so the page says it's being read rather than freezing until it's done
      {:noreply,
       socket
       |> assign(staging: true, staged: nil, import_started: false)
       |> start_async(:stage_archive, fn ->
         try do
           Bonfire.Common.Import.stage_archive(type, copy)
         after
           File.rm(copy)
         end
       end)}
    else
      {:noreply, socket}
    end
  end

  def handle_progress(_name, _entry, socket), do: {:noreply, socket}

  # the dropdown's pick, or the account archive for a zip uploaded before picking anything
  defp staging_type(type, client_name) when type in [nil, ""],
    do: if(String.ends_with?(String.downcase(client_name), ".zip"), do: "archive")

  defp staging_type(type, _client_name), do: type

  # a person's own import stages any type; an instance-wide one only a block list, and only for someone who may block for the instance (checked again when the import is queued and when it runs)
  defp stages_in_scope?(socket, type) do
    e(assigns(socket), :scope, nil) != :instance_wide or
      (to_string(type) in @instance_wide_types and
         Bonfire.Boundaries.can?(socket, :block, :instance) == true)
  end

  # a link pasted with no type: what the sources that read it staged, and the fediverse object it points at (`%{link:, kind:}`), if any. With neither, there is nothing to import. Nothing is created for the object until the person follows or opens it
  def handle_async(
        :stage_archive,
        {:ok, {:ok, %{staged: staged, fediverse: fediverse} = result}},
        socket
      ) do
    {:noreply,
     assign(socket,
       staging: false,
       staged: if(staged != [], do: staged),
       fediverse: fediverse,
       fallback_from: result[:picked],
       nothing_found: staged == [] and is_nil(fediverse)
     )}
  end

  # one staged import, or a list of them (one per source that read a pasted link, best first)
  def handle_async(:stage_archive, {:ok, {:ok, staged}}, socket),
    do: {:noreply, assign(socket, staging: false, staged: List.wrap(staged))}

  def handle_async(:stage_archive, {:ok, e}, socket),
    do:
      {:noreply,
       socket
       |> assign(staging: false)
       |> assign_error(error_text(e) || l("Could not read this archive"))}

  def handle_async(:stage_archive, {:exit, reason}, socket) do
    error(reason, "Staging an uploaded archive failed")

    {:noreply,
     socket
     |> assign(staging: false)
     |> assign_error(l("Could not read this archive"))}
  end

  # a booking site that isn't a web address is refused here, with the picker and what was typed left as they are, before anything is queued
  def handle_event(
        "import_archive",
        params,
        %{assigns: %{staged: [_ | _] = staged_list}} = socket
      ) do
    case booking_site_error(staged_list, booking_sites(params["booking_site"])) do
      nil -> import_picked(params, staged_list, socket)
      message -> {:noreply, assign_error(socket, message)}
    end
  end

  def handle_event("import_archive", _params, socket),
    do: {:noreply, assign_error(socket, l("Please upload an archive first"))}

  # the first message of a source that refuses its picker's booking site (see `Bonfire.Gatherings.Import.Spektrix.booking_site/1`), or nil
  defp booking_site_error(staged_list, fields) do
    Enum.find_value(Enum.with_index(staged_list), fn {%{source: source} = staged, n} ->
      with true <- booking_site?(staged),
           value when is_binary(value) <- get_in(fields, [n, "booking_site"]),
           {:error, message} <- source.booking_site(value) do
        message
      else
        _ -> nil
      end
    end)
  end

  defp import_picked(params, staged_list, socket) do
    current_user = current_user_required!(socket)
    ticked = by_staged(params["keys"])
    options = by_staged(params["options"])
    # the picker's fields, one set for each staged source (`name[n]`)
    fields = picker_fields(params)

    # a ticked box's value is matched against the items each source offered, never turned into an atom. Each source with something ticked is imported on its own
    queued =
      for {staged, n} <- Enum.with_index(staged_list),
          keys =
            for(
              %{importable?: true, key: key} <- Bonfire.Common.Import.staged_items(staged),
              to_string(key) in Map.get(ticked, n, []),
              do: key
            ),
          keys != [] do
        # the import is prepared and done in the background, so a big import never holds up the page: what it will do was shown before the click, and its progress is on the import status page. The ticked options are matched against what was offered there, never turned into atoms
        Bonfire.Common.Import.queue_import(
          current_user,
          staged,
          keys,
          Map.get(options, n, []),
          Map.get(fields, n, %{}),
          scope: e(assigns(socket), :scope, nil)
        )
      end

    # with nothing ticked in any, the first one's own error says so
    case if(queued == [],
           do: [Bonfire.Common.Import.queue_import(current_user, hd(staged_list), [], [])],
           else: queued
         )
         |> Enum.find(&(not match?({:ok, _}, &1))) do
      nil ->
        {:noreply, assign(socket, staged: nil, import_started: true)}

      e ->
        {:noreply, assign_error(socket, error_text(e) || l("Nothing was imported"))}
    end
  end

  # a pasted link that is a fediverse account: it is fetched and created here only now
  def handle_event("fediverse_follow", _params, socket) do
    user = current_user_required!(socket)

    with %{kind: :account, link: link} <- e(assigns(socket), :fediverse, nil),
         {:ok, object} <- fetch_fediverse(link),
         {:ok, _} <- Bonfire.Social.Graph.Follows.follow(user, object) do
      {:noreply, assign_flash(socket, :info, l("Followed"))}
    else
      e -> {:noreply, assign_error(socket, error_text(e) || l("Could not follow this account"))}
    end
  end

  # a pasted link that is a fediverse post: fetched and created here only now, then opened
  def handle_event("fediverse_open", _params, socket) do
    with %{link: link} <- e(assigns(socket), :fediverse, nil),
         {:ok, object} <- fetch_fediverse(link) do
      {:noreply, push_navigate(socket, to: Bonfire.Common.URIs.path(object))}
    else
      e -> {:noreply, assign_error(socket, error_text(e) || l("Could not open this link"))}
    end
  end

  defp fetch_fediverse(link) do
    case Bonfire.Common.Utils.maybe_apply(
           Bonfire.Federate.ActivityPub.AdapterUtils,
           :get_by_url_ap_id_or_username,
           [link]
         ) do
      {:ok, %{} = object} -> {:ok, object}
      other -> {:error, other}
    end
  end

  # reads the link and, when it is a fediverse object we already know of, says so (a read of what is cached, which creates nothing)
  defp detect_and_stage(link) do
    with {:ok, %{fediverse: %{link: ap_link} = fediverse} = result} <-
           Bonfire.Common.Import.stage_detected(link) do
      known? =
        match?(
          {:ok, _},
          Bonfire.Common.Utils.maybe_apply(ActivityPub.Actor, :get_cached, [[ap_id: ap_link]])
        )

      {:ok, %{result | fediverse: if(known?, do: %{fediverse | kind: :account}, else: fediverse)}}
    end
  end

  # drops what was staged and brings the upload form back; each dir is only deleted once it's confirmed to be one staging made
  def handle_event("cancel_staged", _params, socket) do
    for staged <- List.wrap(e(assigns(socket), :staged, nil)),
        dir when is_binary(dir) <- [Bonfire.Common.Import.staged_dir(staged)],
        Bonfire.Common.Import.staged_dir?(dir) do
      File.rm_rf(dir)
    end

    {:noreply, assign(socket, staged: nil)}
  end

  def handle_event("validate", params, socket) do
    {:noreply, assign(socket, import_type: params["type"])}
  end

  # a suggested blocklist's button: its link is filled in, as a block list, for the person to import from (the button also picks the type and the Link tab in the browser)
  def handle_event("use_blocklist", %{"link" => link}, socket) do
    if Enum.any?(suggested_blocklists(), &(&1[:csv] == link)),
      do: {:noreply, assign(socket, import_type: "blocks", prefill_link: link)},
      else: {:noreply, socket}
  end

  # how often a kept link is fetched again, picked in its row
  def handle_event("set_interval", %{"id" => id, "interval" => minutes}, socket) do
    with {minutes, ""} when minutes > 0 <- Integer.parse(minutes),
         %{} = subscription <- own_subscription(socket, id) do
      Bonfire.Social.Import.Subscriptions.set_interval(subscription, minutes)
    end

    {:noreply, assign(socket, :subscriptions, kept_links(assigns(socket)))}
  end

  # makes a kept link due now: the tick queues its sync in the background, so nothing is fetched in this process
  def handle_event("sync_now", %{"id" => id}, socket) do
    case own_subscription(socket, id) do
      %{} = subscription ->
        case Bonfire.Social.Import.Subscriptions.sync_now(subscription) do
          {:ok, _} ->
            {:noreply, assign_flash(socket, :info, l("Sync started"))}

          other ->
            {:noreply, assign_error(socket, error_text(other) || l("Could not start the sync"))}
        end

      _ ->
        {:noreply, socket}
    end
  end

  # stops keeping a link in sync; what came in from it stays
  def handle_event("stop_syncing", %{"id" => id}, socket) do
    with %{} = subscription <- own_subscription(socket, id) do
      Bonfire.Social.Import.Subscriptions.stop(subscription)
    end

    {:noreply, assign(socket, :subscriptions, kept_links(assigns(socket)))}
  end

  # only the person's own can be changed or stopped, or on the instance page the instance's, by someone who may block for the instance
  defp own_subscription(socket, id) do
    socket
    |> assigns()
    |> subscriptions()
    |> Enum.find(&(&1.id == id))
  end

  defp subscriptions(assigns) do
    context = e(assigns, :__context__, nil)

    cond do
      is_nil(current_user_id(context)) ->
        []

      e(assigns, :scope, nil) == :instance_wide ->
        if Bonfire.Boundaries.can?(context, :block, :instance) == true,
          do: Bonfire.Social.Import.Subscriptions.list_instance_wide(),
          else: []

      true ->
        Bonfire.Social.Import.Subscriptions.list(current_user_id(context))
    end
  end

  # the links kept in sync, as the page lists them: what to show in a row
  defp kept_links(assigns) do
    case subscriptions(assigns) do
      [] ->
        []

      subscriptions ->
        for subscription <- subscriptions do
          info = Bonfire.Social.Import.Subscriptions.data(subscription)

          %{
            id: subscription.id,
            link: info["link"],
            name: info["name"],
            interval: info["interval"],
            last_fetched: info["last_fetched"],
            count: Bonfire.Social.Import.Subscriptions.imported_count(subscription)
          }
        end
    end
  end

  @intervals [15, 60, 360, 720, 1440, 10080]

  @doc "The choices of how often a kept link is fetched, `{minutes, label}`: 15 minutes, 1 hour, 6 hours, 12 hours, daily, weekly, and the interval it has now as \"Feed's own\" when that isn't one of them (the feed said how often it changes). Limitation: an interval below the instance's minimum is listed but raised to the minimum when the next fetch is set."
  def interval_options(current) do
    options =
      Enum.map(@intervals, fn
        15 -> {15, l("15 minutes")}
        60 -> {60, l("1 hour")}
        360 -> {360, l("6 hours")}
        720 -> {720, l("12 hours")}
        1440 -> {1440, l("Daily")}
        10080 -> {10080, l("Weekly")}
      end)

    if current in @intervals or not is_integer(current),
      do: options,
      else: [{current, feed_own_label(current)} | options]
  end

  defp feed_own_label(minutes) when rem(minutes, 60) == 0 do
    hours = div(minutes, 60)

    lp("Feed's own (every %{count} hour)", "Feed's own (every %{count} hours)", hours,
      count: hours
    )
  end

  defp feed_own_label(minutes),
    do:
      lp("Feed's own (every %{count} minute)", "Feed's own (every %{count} minutes)", minutes,
        count: minutes
      )

  @doc "When a kept link was last fetched, for its row: the time, or that it wasn't yet."
  def last_fetched_text(nil), do: l("Not fetched yet")

  def last_fetched_text(iso) when is_binary(iso) do
    case DateTime.from_iso8601(iso) do
      {:ok, at, _} -> l("Last fetched %{time}", time: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC"))
      _ -> l("Not fetched yet")
    end
  end

  @doc "The value of a staged item's (or option's) checkbox: its key, and when several imports are staged (a link several sources can read) which of them it is of first (`n`, from 0, then a colon)."
  def checkbox_value(staged_list, n, key),
    do: if(length(staged_list) > 1, do: "#{n}:#{key}", else: to_string(key))

  # the ticked values of the picker as `%{n => [key]}`, `n` being which staged import (see `checkbox_value/2`); a value with no `n` is of the first
  defp by_staged(values) do
    values
    |> List.wrap()
    |> Enum.map(fn value ->
      with [n, key] <- String.split(to_string(value), ":", parts: 2),
           {n, ""} <- Integer.parse(n) do
        {n, key}
      else
        _ -> {0, to_string(value)}
      end
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # the booking site fields of the picker, sent as `booking_site[n]`, as `%{n => %{"booking_site" => value}}`
  defp booking_sites(values), do: per_staged(values, "booking_site")

  # a picker field named `name[n]`, as `%{n => %{name => value}}`
  defp per_staged(values, name) when is_map(values) do
    for {n, value} <- values,
        {n, ""} <- [Integer.parse(to_string(n))],
        is_binary(value),
        into: %{},
        do: {n, %{name => value}}
  end

  defp per_staged(_values, _name), do: %{}

  # the picker's text fields and how often to check a kept link, one set for each staged source
  defp picker_fields(params),
    do:
      Map.merge(
        booking_sites(params["booking_site"]),
        per_staged(params["interval"], "interval"),
        fn _n, a, b -> Map.merge(a, b) end
      )

  @doc "Whether a staged item starts ticked: when it can be imported, and its source is the best match of a detected link (or the link wasn't detected from, so there is only one)."
  def ticked?(staged, item), do: item.importable? and staged[:detected][:best?] != false

  # a link pasted with no type: the sources that can read it are found and each staged, for the person to pick among
  def handle_event("import", %{"type" => type, "link" => link}, socket)
      when type in [nil, ""] and is_binary(link) and link != "" do
    current_user_required!(socket)

    if e(assigns(socket), :scope, nil) != :instance_wide do
      {:noreply,
       socket
       |> assign(
         staging: true,
         staged: nil,
         import_started: false,
         nothing_found: false,
         fediverse: nil,
         fallback_from: nil
       )
       |> start_async(:stage_archive, fn -> detect_and_stage(link) end)}
    else
      {:noreply, assign_error(socket, l("This kind of import isn't available"))}
    end
  end

  # a link instead of a file: staged as an upload is, for the sources that stage
  def handle_event("import", %{"type" => type, "link" => link} = params, socket)
      when is_binary(link) and link != "" do
    current_user_required!(socket)

    if not is_nil(Bonfire.Common.Import.archive_source(type)) and stages_in_scope?(socket, type) do
      {:noreply,
       socket
       |> assign(
         staging: true,
         staged: nil,
         import_started: false,
         nothing_found: false,
         fallback_from: nil
       )
       |> start_async(:stage_archive, fn ->
         Bonfire.Common.Import.stage_link_or_detect(link, type)
       end)}
    else
      {:noreply, assign_error(socket, l("This kind of import isn't available"))}
    end
  end

  def handle_event("import", %{"type" => type} = params, socket) do
    current_user = current_user_required!(socket)
    scope = e(assigns(socket), :scope, nil) || id(current_user)

    # instance-wide imports are only the block lists (`options_list(:instance_wide, ...)`), and need `:block` on the instance, whoever could open the page
    if scope == :instance_wide and
         (type not in @instance_wide_types or
            Bonfire.Boundaries.can?(socket, :block, :instance) != true) do
      {:noreply, assign_error(socket, l("You may not import blocks for the whole instance."))}
    else
      do_import(type, params, scope, socket)
    end
  end

  defp do_import(type, params, scope, socket) do
    case uploaded_entries(socket, :file) |> debug() do
      {[_ | _] = entries, []} ->
        # no `:ok` when nothing was queued (eg. an outbox holding only boosts, which weren't asked for), which still has something to report
        with [%{} = result] <-
               (for entry <- entries do
                  maybe_consume_uploaded_entry(socket, entry, fn %{path: path} ->
                    debug(path)
                    # debug(entry)
                    # with %{ok: num} <-
                    # do
                    case maybe_to_atom(type) do
                      # an ActivityPub outbox, read by the federation extension
                      :outbox ->
                        Bonfire.Common.Utils.maybe_apply(
                          Bonfire.Federate.ActivityPub.Import.OutboxOps,
                          :import_from_json_file,
                          [
                            :outbox,
                            scope,
                            path,
                            [include_boosts: params["include_boosts"] == "true"]
                          ]
                        )

                      type ->
                        Bonfire.Common.Import.import_from_csv_file(type, scope, path)
                    end

                    #   {:ok, "#{num}"}
                    # end
                  end)
                end) do
          {
            :noreply,
            socket
            # what came in differently (eg. a post visible only to the person) or was left out is said too, as the archive import's checklist does
            |> assign_flash(
              :info,
              Enum.join(
                [
                  "#{Map.get(result, :ok, 0)} items queued for import :-)"
                  | for(
                      %{key: key, reason: reason} <-
                        List.wrap(result[:notes]) ++ List.wrap(result[:skipped]),
                      do: "#{key}: #{reason}"
                    )
                ],
                "\n"
              )
            )
            # |> update(:uploaded_files, &(&1 ++ uploaded_files))
          }
        else
          e ->
            error(e)

            {
              :noreply,
              socket
              |> assign_error("No items queued for import")
            }
        end

      _ ->
        {:noreply, socket}
    end
  end

  # whether the picked type is a source that stages, so it can take a link instead of an upload; with no type picked, a link is read to find the type
  # instance-wide, only a block list is imported, and a pasted link isn't read to find its type
  def link_tab?(type, scope) when is_binary(type) and type != "",
    do:
      (scope != :instance_wide or type in @instance_wide_types) and
        not is_nil(Bonfire.Common.Import.archive_source(type))

  def link_tab?(type, scope) when type in [nil, ""], do: scope != :instance_wide

  def link_tab?(_type, _scope), do: false

  @doc "Whether the picked type is a source that can only be staged from a link (see `Bonfire.Common.Import.link_only?/1`), so the page shows its link field alone, with no upload. Limitation: an instance-wide import is only a block list, which can be uploaded too, so it is never link-only here."
  def link_only?(type, scope),
    do: scope != :instance_wide and Bonfire.Common.Import.link_only?(type)

  @doc "Whether no type is picked (so a pasted link is read to find which sources can import it)."
  def no_type?(type), do: type in [nil, ""]

  @doc "Whether the staged import of this source (a staged map, or its key) has the optional booking site field in the picker: a Spektrix venue's showings link to its ticket site. Limitation: it is named by the source's key, so another source can't add a field of its own without a change here."
  def booking_site?(%{source: source}) do
    Code.ensure_loaded?(source) and function_exported?(source, :import_source, 0) and
      booking_site?(source.import_source())
  end

  def booking_site?(type), do: to_string(type) == "spektrix"

  defp error_text({:error, msg}) when is_binary(msg), do: msg
  defp error_text(_), do: nil

  # def handle_progress(
  #       type,
  #       entry,
  #       socket
  #     ),
  #     do:
  #       Bonfire.UI.Common.LiveHandlers.handle_progress(
  #         type,
  #         entry,
  #         socket,
  #         __MODULE__,
  #         Bonfire.Files.LiveHandler
  #       )

  @suggested_blocklists [
    %{
      name: "DNI",
      link: "https://about.iftas.org/library/iftas-dni-list/",
      by: "IFTAS",
      by_link: "https://iftas.org/",
      csv: "https://about.iftas.org/wp-content/uploads/2025/10/iftas-dni-latest.csv"
    },
    %{
      name: "Garden Fence",
      link: "https://github.com/gardenfence/blocklist",
      by: "sunny.garden",
      by_link: "https://sunny.garden/@gardenfence",
      csv: "https://raw.githubusercontent.com/gardenfence/blocklist/main/gardenfence-mastodon.csv"
    },
    %{
      name: "FediNuke",
      link: "https://seirdy.one/posts/2023/05/02/fediverse-blocklists/",
      by: "Seirdy",
      by_link: "https://seirdy.one/",
      csv: "https://seirdy.one/pb/FediNuke.txt"
    },
    %{
      name: "Unified list (includes Seirdy, Garden Fence, IFTAS DNI...)",
      link: "https://codeberg.org/oliphant/blocklists",
      by: "Oliphant",
      by_link: "https://oliphant.social/",
      csv:
        "https://codeberg.org/oliphant/blocklists/raw/branch/main/blocklists/mastodon/_unified_tier0_blocklist.csv"
    },
    %{
      name: "The Bad Space (90% agreement)",
      link: "https://tweaking.thebad.space/exports/",
      by: "The Bad Space",
      by_link: "https://tweaking.thebad.space/about",
      csv: "https://tweaking.thebad.space/exports/mastodon/90"
    },
    %{name: "Fediseer", link: "https://fediseer.com/"}
  ]

  @doc """
  The published blocklists the block list import suggests, each `%{name:, link:}` (the list's page), with `by:` and `by_link:` (who publishes it) when known, and `csv:`, the link of its file, when it has one the import can read (a Mastodon blocklist or a list of domains). One with `csv:` gets a button that fills in that link. Set by `[Bonfire.UI.Social.ImportLive, :suggested_blocklists]`, an empty list for none.

  Limitation: the links are not checked here, so a list that moves its file needs its `csv:` updated.
  """
  def suggested_blocklists,
    do: Bonfire.Common.Config.get([__MODULE__, :suggested_blocklists], @suggested_blocklists)

  def options_list(:instance_wide, :blocks, _),
    do: %{
      l("List of profiles/instances to ghost instance-wide (CSV)") => :ghosts,
      l("List of profiles/instances to silence instance-wide (CSV)") => :silences,
      l("List of profiles/instances to block instance-wide (CSV)") => :blocks
    }

  def options_list(_, type, federating?) when type == :blocks or federating? == false,
    do: %{
      l("List of profiles/instances to ghost (CSV)") => :ghosts,
      l("List of profiles/instances to silence (CSV)") => :silences,
      l("List of profiles/instances to block (CSV)") => :blocks
    }

  def options_list(_, _, _),
    do:
      Map.merge(
        archive_source_options(),
        %{
          l("List of profiles to follow (CSV)") => :following,
          l("Posts/creations in outbox (JSON)") => :outbox,
          l("List of bookmarks (CSV)") => :bookmarks,
          l("List of likes (CSV)") => :likes,
          l("List of boosts (CSV)") => :boosts,
          l("List of lists/circles and their members (CSV))") => :circles,
          l("List of profiles/instances to ghost (CSV)") => :ghosts,
          l("List of profiles/instances to silence (CSV)") => :silences,
          l("List of profiles/instances to block (CSV)") => :blocks
        }
      )

  # one option per source a whole file can be staged from (the account archive, and any an extension registers), named by the source
  defp archive_source_options do
    for {key, source} <- Bonfire.Common.Import.archive_sources(), into: %{} do
      label =
        if Code.ensure_loaded?(source) and function_exported?(source, :import_source_label, 0),
          do: source.import_source_label(),
          else: to_string(key)

      {label, key}
    end
  end
end
