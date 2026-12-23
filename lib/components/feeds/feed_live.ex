defmodule Bonfire.UI.Social.FeedLive do
  use Bonfire.UI.Common.Web, :stateful_component

  # a row of the Safety page; the feed reads it in `feed_live.sface`
  Bonfire.Common.Settings.declare_key([:ui, :infinite_scroll],
    category: :safety_wellbeing,
    order: 4,
    name: l("Infinite scrolling"),
    description: l("How more activities load at the end of a feed."),
    scopes: [:user, :instance],
    type: {:enum, [:preload, true, false]},
    widget: :radios,
    default: :preload,
    labels: %{
      preload: l("Pre-load extra activities, but require clicking on 'Show more' to see them"),
      true: l("Enable doom scrolling"),
      false: l("Disable")
    },
    badge: [value: true, label: l("Dark Pattern")]
  )

  # view state of the feed only
  @guest_allowed_events ~w(refresh show_fresh jump_to_top load_newer set_feed_order set_filter_overrides)
  use_if_enabled(Bonfire.UI.Common.Web.Native, :stateful_component)
  import Untangle

  alias Bonfire.Social.FeedFilters
  alias Bonfire.UI.Social.ActivityLive
  alias Bonfire.Social.Feeds.LiveHandler
  alias Bonfire.UI.Common.LoadMoreLive

  prop feed_name, :any, default: nil
  prop feed_id, :any, default: nil
  prop feed_ids, :any, default: nil
  prop feed, :any, default: nil
  prop subject_user, :any, default: nil
  prop notify_filter_changes, :boolean, default: false

  prop page_info, :any, default: nil
  prop previous_page_info, :any, default: nil
  prop hide_guest_fallback, :boolean, default: false

  prop loading, :boolean, default: true
  prop reloading, :boolean, default: false

  prop cache_strategy, :any, default: nil
  prop hide_activities, :any, default: nil
  prop hide_actions, :any, default: false

  prop feedback_title, :string, default: nil
  prop feedback_message, :string, default: nil

  prop showing_within, :atom, default: nil

  prop hide_load_more, :boolean, default: false
  prop enable_marker, :boolean, default: false

  # opts out of reading positions even when the preset enables them (presets re-apply `enable_marker` on each load)
  prop disable_marker, :boolean, default: false

  prop verb_default, :string, default: nil

  prop page_title, :string, default: nil
  prop feed_title, :string, default: nil

  @doc "What LiveHandler and/or event name to send the patch event to for tabs navigation (if any)"
  # "select_tab"
  prop event_handler, :string, default: nil
  # FIXME: should optimise by LinkPatchLive but currently not working
  prop tab_link_component, :atom, default: LinkLive

  prop current_url, :any, default: nil
  prop tab_path_prefix, :string, default: "?tab="
  prop tab_path_suffix, :string, default: nil
  prop hide_filters, :boolean, default: false
  prop selected_tab, :any, default: nil
  prop top_page, :any, default: nil
  prop show_back_button, :boolean, default: false

  prop tabs_class, :css_class, default: nil

  prop tab_class, :css_class,
    default:
      "flex flex-1 pt-4 px-2 text-base capitalize hover:bg-fill-strong place-content-center lined_tab"

  prop item_class, :css_class,
    default: "text-muted text-sm pb-4 border-b-4 border-transparent font-medium"

  prop tab_primary_class, :css_class, default: nil

  prop activity_class, :string, default: nil
  # the classes of the list of entries, in place of the default column (eg. a grid of tiles)
  prop list_class, :css_class, default: nil

  @doc "Actions the page adds to each entry, given the entry as `object` (eg. the composer's media picker: Insert and Attach under each tile). Passed into the `custom_preview`'s default slot; nothing when not given."
  slot activity_extra_actions, arg: %{object: :any}
  prop feed_filters, :any, default: nil

  @doc "Filters the page worked out for its reader (eg. the outboxes of the groups they joined): they scope the query, through the socket's assigns (`to_options/1`) on every load, but stay out of `feed_filters`, so saving the feed can't keep them"
  prop runtime_filters, :any, default: nil

  # keep flags in the feed (they're left out by default), for a page only moderators reach, eg. a group's moderation page. Reaches the loader as an option through the socket's assigns (`to_options/1`), on every page load; never a feed filter, which a request could set
  prop include_flags, :any, default: nil

  # likewise for requests (to join, follow, quote) about someone other than the viewer, which are left out otherwise (`Activities.maybe_filter/3`, `:exclude_verb_ids`), eg. a group's join requests on its moderation page
  prop include_requests, :boolean, default: nil
  # prop time_limit, :any, default: nil
  # prop sort_order, :any, default: false
  prop activity_preloads, :tuple, default: {nil, nil}

  prop fresh_ids, :any, default: nil
  prop fresh_subjects, :any, default: nil
  prop feed_count, :any, default: nil
  prop resumed_from_marker, :any, default: nil
  prop newer_page_info, :any, default: nil
  prop deferred_join_multiply_limit, :any, default: nil
  prop cute_gif, :any, default: nil
  prop custom_preview, :any, default: nil
  prop custom_actions, :any, default: nil
  @doc "Passed on to each `ActivityLive`, eg. by a widget showing a cached feed"
  # what each card checks for the viewer: passed to `ActivityLive` as given, guests included, except `{:signed_in, verbs}`, which checks only signed-in viewers (for a feed served from a list cached per circle, whose guest list already holds only what guests may see)
  prop check_object_boundary, :any, default: false

  # the time window is part of the feed (eg. a preset served from a cached list, which may also end at its page cap): the end of the list shows no "Last N days" and no way to widen the window
  prop time_limit_fixed, :boolean, default: false
  prop show_restricted, :boolean, default: true

  @doc "Starts the DOM and component ids, for a feed that can share a page with another showing the same posts (eg. a widget). Fixed after the first render."
  prop id_prefix, :string, default: nil

  slot bottom_or_empty_feed

  def mount(%Phoenix.LiveView.Socket{} = socket) do
    # FIXME: assigns not available in mount
    # feed_id = e(assigns(socket), :feed_name, nil) || e(assigns(socket), :feed_id, nil) || e(assigns(socket), :id, nil)
    {
      :ok,
      socket
      |> assign(cute_gif: maybe_cute_gif())

      #  temporary_assigns: [
      #    feed: []
      #  ]
    }
  end

  # TEMP for LVN
  def mount(socket_or_assigns) do
    {
      :ok,
      socket_or_assigns
      |> assign(cute_gif: maybe_cute_gif())
    }
  end

  # not in `mount/1`, which doesn't get the props
  defp init_stream(socket, id_prefix) do
    socket
    |> stream_configure(:feed, dom_id: &stream_id("#{id_prefix}fa", &1))
    |> stream(:feed, [])
  end

  # so `LiveHandler.remove_activity/1` finds the prefixed copy
  defp activity_component_id(entry, entry_id, id_prefix) do
    activity_id = entry_id(entry)
    component_id = ActivityLive.component_id(activity_id, "s_activity_#{entry_id}", id_prefix)

    if id_prefix && activity_id,
      do: ComponentID.register_alias(ActivityLive, activity_id, component_id)

    component_id
  end

  defp entry_id(entry) do
    id(entry) || e(entry, :activity, :id, nil) || e(entry, :object, :id, nil) ||
      e(entry, :edge, :id, nil)
  end

  defp stream_id(feed_id, entry) do
    entry_id = entry_id(entry)

    # Ensure we always have a deterministic ID, fallback to hash of entry content if no ID
    final_id =
      if entry_id,
        do: entry_id,
        else: :erlang.phash2(entry, 1_000_000)

    "#{feed_id}_#{final_id}"
  end

  # consolidate different kinds of lists/feeds into Activity
  defp get_activity(%{__struct__: Bonfire.Data.Social.Activity} = activity),
    do: activity

  defp get_activity(%{activity: %{id: _} = activity, edge: %{id: _} = edge}),
    do: merge_structs_as_map(activity, edge)

  defp get_activity(%{edge: %{id: _, activity: %{id: _} = activity} = edge}),
    do: merge_structs_as_map(activity, edge)

  defp get_activity(%{activity: %{id: _} = activity}), do: activity
  defp get_activity(%{edge: %{id: _} = activity}), do: activity
  defp get_activity(activity), do: activity

  defp show_fresh_entries(component_id), do: JS.show(to: fresh_entries_selector(component_id))

  @doc """
  Only this feed's hidden entries, as another on the page has its own button. By a quoted attribute, as the id can hold a saved feed's name, which `#` can't match.

      iex> Bonfire.UI.Social.FeedLive.fresh_entries_selector(~s(my "best"))
      ~S([id="my \\"best\\"_stream"] .fresh_hidden)
  """
  def fresh_entries_selector(component_id),
    do: "[id=#{Jason.encode!("#{component_id}_stream")}] .fresh_hidden"

  @doc "How many activities arrived via PubSub since the feed was last rendered from the top"
  def fresh_count(nil), do: 0
  def fresh_count(fresh_ids), do: MapSet.size(fresh_ids)

  @doc """
  Resolves the deferred-join multiplier from component state or namespaced URL parameters.

  The URL fallback matters during disconnected pagination renders, where the feed query receives the multiplier before the stateful component has retained it.

  ## Examples

      iex> Bonfire.UI.Social.FeedLive.resolve_pagination_multiply_limit(nil, %{
      ...>   current_params: %{
      ...>     "Elixir.Bonfire.Social.Feeds" => %{"multiply_limit" => "4"}
      ...>   }
      ...> })
      4

      iex> Bonfire.UI.Social.FeedLive.resolve_pagination_multiply_limit(8, %{current_params: %{}})
      8
  """
  def resolve_pagination_multiply_limit(multiply_limit, context) do
    params = e(context, :current_params, %{})

    Types.maybe_to_integer(multiply_limit, nil) ||
      Types.maybe_to_integer(
        e(params, "#{Bonfire.Social.Feeds}", "multiply_limit", nil),
        nil
      ) ||
      Types.maybe_to_integer(e(params, "multiply_limit", nil), nil)
  end

  @doc "Check if a feed entry is in the fresh_ids set (newly arrived via PubSub)"
  def fresh_entry?(nil, _entry), do: false

  def fresh_entry?(fresh_ids, entry) do
    entry_id =
      id(entry) || e(entry, :activity, :id, nil) ||
        e(entry, :object, :id, nil) || e(entry, :edge, :id, nil)

    entry_id && MapSet.member?(fresh_ids, entry_id)
  end

  def tabs(_page, context) do
    # disabled hiding of remote tab because it is also useful to find remote activities that were looked up manually
    # case Bonfire.Social.federating?(current_user(context)) do
    #   true ->
    # if current_user_id(context) do
    if module_enabled?(Bonfire.Social.Pins, context) and
         Bonfire.Common.Settings.get(
           [Bonfire.UI.Social.FeedsLive, :curated],
           false,
           context: context,
           name: l("Show Curated Tab"),
           description: l("Show a curated feed tab on the feed page.")
         ) do
      [
        my: l("Following"),
        curated: l("Curated"),
        local: l("Local"),
        fediverse: l("Remote")
      ]
    else
      [
        my: l("Following"),
        explore: l("All"),
        local: l("Local"),
        fediverse: l("Remote")
      ]
    end

    # else

    #   [curated: l("Curated"), local: l("Local"), fediverse: l("Remote")]
    # end
  end

  def update(assigns, %{assigns: current} = socket) when not is_map_key(current, :streams),
    do: update(assigns, init_stream(socket, assigns[:id_prefix]))

  # the filters modal applies its pending state via send_update (see
  # FeedFiltersModalContentLive.handle_event("apply", ...)), replacing lists wholesale
  # switch this component to another feed preset, applying the preset's own filters, opts and gate (unlike `apply_filters`, which can only narrow the feed this component already has). Must come before the `apply_filters` clause, as a caller can send both at once
  def update(%{apply_preset: preset_name} = assigns, socket) do
    case LiveHandler.feed_preset_and_default_assigns(preset_name, to_options(socket)) do
      {:ok, preset, preset_assigns} ->
        socket =
          socket
          |> assign(preset_assigns)
          # so `reload/3` and the loader resolve this preset (and its `opts`) rather than the old feed
          |> assign(feed_name: preset_name)

        filters =
          Enums.merge_as_map(e(preset, :filters, %{}), e(assigns, :apply_filters, nil) || %{})

        {:noreply, socket} = reload(filters, socket, true)
        {:ok, socket}

      other ->
        warn(other, "Could not apply feed preset")
        {:ok, socket}
    end
  end

  def update(%{apply_filters: filters}, socket) when is_map(filters) do
    case set_filters(filters, socket, true) do
      {:noreply, socket} -> {:ok, socket}
      # TODO: `set_filters/3` only returns what `reload/3` returns (`{:noreply, socket}`) or the result of `error/1` when validation fails, never `{:ok, socket}`
      # {:ok, socket} -> {:ok, socket}
      _ -> {:ok, socket}
    end
  end

  def update(%{reset_preferences: true}, socket) do
    filters = LiveHandler.preset_canonical_filters(feed_name(assigns(socket)), assigns(socket))
    socket = reload_without_notifying(filters, socket, true)

    # if it loads later, `update/2` announces them
    if announce_filters?(%{loading: true}, assigns(socket)),
      do: notify_filter_changes(assigns(socket))

    {:ok, socket}
  end

  # Replaced @decorate time() with time_section for profiler dashboard integration
  def update(assigns, socket) do
    import Bonfire.UI.Common.Timing

    time_section :lv_feed_component do
      {:ok, updated_socket} = do_update(assigns, socket)

      if announce_filters?(assigns(socket), assigns(updated_socket)) do
        notify_filter_changes(assigns(updated_socket))
      end

      {:ok, updated_socket}
    end
  end

  defp do_update(%{insert_stream: %{feed: _}, feed_load_ref: incoming_ref} = assigns, socket)
       when is_integer(incoming_ref) do
    current_ref = assigns(socket)[:feed_load_ref]

    # refs are monotonic integers: only drop results STRICTLY OLDER than the latest known
    # load (a newer load was started while this one ran, e.g. rapid filter changes racing
    # the slower initial load — applying it would clobber the newer load's results).
    # Results from the latest-or-newer load always apply, so the feed can never get stuck
    # waiting on a result that was dropped by mistake.
    if is_nil(current_ref) or incoming_ref >= current_ref do
      do_insert_stream(assigns, socket)
    else
      debug(incoming_ref, "dropping stale async feed result, current ref: #{current_ref}")
      {:ok, socket}
    end
  end

  defp do_update(%{insert_stream: %{feed: _}} = assigns, socket) do
    do_insert_stream(assigns, socket)
  end

  # adding new feed item
  defp do_update(%{new_activity: new_activity} = _assigns, socket) when is_map(new_activity) do
    if LiveHandler.live_activity_matches_filters?(
         new_activity,
         e(assigns(socket), :feed_filters, nil),
         assigns(socket)
       ) do
      do_insert_new_activity(new_activity, socket)
    else
      debug("live activity doesn't match the current feed filters, skipping insert")
      {:ok, socket}
    end
  end

  defp do_update(_assigns, %{assigns: %{loading: loading?, feed: feed}} = socket)
       when loading? == false and feed != :loading do
    debug("skip replacing feed unless it was loading")
    ok_socket(socket)
  end

  defp do_update(_assigns, %{assigns: %{feed: existing_feed}} = socket)
       when is_list(existing_feed) and length(existing_feed) > 0 do
    # FIXME: doesn't work because of temporary assigns?
    debug("skip replacing already loaded feed")
    ok_socket(socket)
  end

  defp do_update(%{feed: feed, page_info: page_info} = assigns, socket) when is_list(feed) do
    debug("an initial feed was provided via assigns, auto-converting to stream")

    socket =
      socket
      |> assign(Map.drop(assigns, [:feed]))
      |> assign(page_info: page_info)
      |> stream(:feed, feed, reset: true)

    maybe_subscribe(socket)
    |> ok_socket()
  end

  # While a load we started is still in flight (load ref set + loading), a content-less
  # update for the SAME feed is just the parent re-rendering (e.g. after filter data changes): its props carry the parent's STALE feed_filters, so
  # assigning them would overwrite the in-flight filters, and falling through to the
  # fetch clauses below would restart the load with those stale filters — whose (newer)
  # result would then clobber the correctly-filtered one ("preset filters don't work").
  defp do_update(%{feed: feed} = assigns, socket) when feed in [nil, :loading] do
    incoming_feed_name = e(assigns, :feed_name, nil)

    same_feed? =
      is_nil(incoming_feed_name) or incoming_feed_name == assigns(socket)[:feed_name]

    if same_feed? and assigns(socket)[:feed_load_ref] != nil and
         assigns(socket)[:loading] == true do
      debug("skipping content-less update for the same feed while a load is in flight")
      ok_socket(socket)
    else
      do_update_awaiting_feed(assigns, socket)
    end
  end

  defp do_update(%{loading: true} = assigns, socket) do
    debug("a feed is being loaded async")

    ok_socket(assign(socket, assigns))
  end

  defp do_update(_assigns, socket) do
    warn("No feed loaded")
    ok_socket(socket)
  end

  defp do_insert_stream(%{insert_stream: %{feed: entries}} = assigns, socket) do
    debug("feed stream is being poured into")

    markers_enabled =
      assigns(socket)[:disable_marker] != true and
        Map.get(assigns, :enable_marker, assigns(socket)[:enable_marker]) == true

    socket =
      socket
      |> assign(Map.drop(assigns, [:insert_stream]))
      |> assign(enable_marker: markers_enabled)
      |> assign(
        resumed_from_marker: if(markers_enabled, do: assigns[:resumed_from_marker]),
        newer_page_info: if(markers_enabled, do: assigns[:newer_page_info])
      )
      |> LiveHandler.insert_feed(entries, reset: assigns[:reset_stream])

    socket =
      case assigns[:invalid_reading_position] do
        feed_name when is_binary(feed_name) ->
          push_event(socket, "clear_reading_position", %{feed_name: feed_name})

        _ ->
          socket
      end

    ok_socket(socket)
  end

  defp do_insert_new_activity(new_activity, socket) do
    debug("new_activity, add to top of feed")

    activity_id =
      id(new_activity) || e(new_activity, :activity, :id, nil) ||
        e(new_activity, :object, :id, nil) || e(new_activity, :edge, :id, nil)

    # Show own activities immediately without requiring a "Show fresh" click
    subject_id =
      e(new_activity, :subject, :id, nil) ||
        e(new_activity, :activity, :subject, :id, nil)

    current_user_id = current_user_id(socket)

    is_own_activity? =
      current_user_id != nil and current_user_id == subject_id

    current_fresh_ids = e(assigns(socket), :fresh_ids, nil) || MapSet.new()

    updated_fresh_ids =
      if is_own_activity?,
        do: current_fresh_ids,
        else:
          if(activity_id,
            do: MapSet.put(current_fresh_ids, activity_id),
            else: current_fresh_ids
          )

    fresh_subjects =
      if is_own_activity? or is_nil(activity_id),
        do: e(assigns(socket), :fresh_subjects, nil),
        else:
          add_fresh_subject(
            e(assigns(socket), :fresh_subjects, nil),
            e(new_activity, :subject, nil) || e(new_activity, :activity, :subject, nil)
          )

    socket =
      if is_own_activity?,
        do: socket,
        else:
          push_event(socket, "js-exec-attr-event", %{
            to: "##{assigns(socket)[:id_prefix]}show_fresh",
            attr: "phx-show"
          })

    {
      :ok,
      socket
      |> assign(fresh_ids: updated_fresh_ids, fresh_subjects: fresh_subjects)
      |> LiveHandler.insert_feed(new_activity, at: 0, reset: false)
    }
  end

  @doc """
  Keeps up to three distinct authors of fresh activities, newest first, as the small maps the new-activities pill renders. An author already in the list keeps their place.

      iex> Bonfire.UI.Social.FeedLive.add_fresh_subject(nil, nil)
      nil
      iex> Bonfire.UI.Social.FeedLive.add_fresh_subject([%{id: "a"}], %{id: "a"})
      [%{id: "a"}]
  """
  def add_fresh_subject(fresh_subjects, %{id: subject_id} = subject) when is_binary(subject_id) do
    if Enum.any?(fresh_subjects || [], &(&1.id == subject_id)) do
      fresh_subjects
    else
      Enum.take(
        [
          %{
            id: subject_id,
            src: Media.avatar_url(subject),
            name: e(subject, :profile, :name, nil) || e(subject, :character, :username, nil)
          }
          | fresh_subjects || []
        ],
        3
      )
    end
  end

  def add_fresh_subject(fresh_subjects, _subject), do: fresh_subjects

  # def update(%{__context__: %{new_activity: new_activity}} = assigns, socket) when is_map(new_activity) do
  #   debug("FeedLive: add new activity from component context")
  #   update(Map.merge(assigns, %{new_activity: new_activity}), socket)
  # end

  # def update(%{feed_id: "profile_timeline_"} = assigns, socket) do
  #   debug("a user feed was NOT provided, fetching one now")

  #   socket = assign(socket, assigns)
  #   socket = assign(socket, :feed_component_id, assigns(socket).id)

  #   socket =
  #     socket
  #     |> LiveHandler.feed_assigns_maybe_async(
  #       assigns(socket)[:feed_name] || assigns(socket)[:feed_id] || assigns(socket)[:id] ||
  #         :default,
  #       ...
  #     )
  #     |> LiveHandler.insert_feed(socket, ...)

  #   ok_socket(maybe_subscribe(socket))
  # end

  defp do_update_awaiting_feed(
         %{feed: nil, feed_count: feed_count} = _assigns,
         %{assigns: %{feed_count: feed_count}} = socket
       )
       when not is_nil(feed_count) do
    debug("a feed was NOT provided, but we have a feed_count")

    ok_socket(socket)
  end

  defp do_update_awaiting_feed(%{feed: nil, feed_count: feed_count} = _assigns, socket)
       when not is_nil(feed_count) do
    debug("a feed was NOT provided, but feed_count was passed")

    ok_socket(socket)
  end

  defp do_update_awaiting_feed(%{feed: nil, feed_filters: empty_feed_filters} = assigns, socket)
       when empty_feed_filters == %{} or empty_feed_filters == [] or empty_feed_filters == nil do
    socket = assign(socket, assigns)
    socket = assign(socket, :feed_component_id, assigns(socket).id)

    if user_socket_connected?(socket) || !current_user_id(socket) ||
         LiveHandler.force_static?(socket) do
      # if LiveHandler.maybe_load_async?(socket) do

      debug("a feed was NOT provided, fetching one now (without filters)")

      socket =
        socket
        |> assign(:feed_count, 0)
        |> LiveHandler.feed_assigns_maybe_async(
          assigns(socket)[:feed_name] || assigns(socket)[:feed_id] || assigns(socket)[:id] ||
            :default,
          ...
        )
        |> LiveHandler.insert_feed(socket, ...)

      maybe_subscribe(socket)
      |> ok_socket()
    else
      debug(
        "a feed was NOT provided, but we don't have a user socket connected, so we just pass assigns and wait for the socket to connect"
      )

      ok_socket(socket)
    end
  end

  defp do_update_awaiting_feed(%{feed: nil} = assigns, socket) do
    socket = assign(socket, assigns)
    socket = assign(socket, :feed_component_id, assigns(socket).id)

    if user_socket_connected?(socket) || !current_user_id(socket) ||
         LiveHandler.force_static?(socket) do
      # if LiveHandler.maybe_load_async?(socket) do
      debug("a feed was NOT provided, fetching one now (with filters)")

      socket =
        socket
        |> assign(:feed_count, 0)
        |> LiveHandler.feed_assigns_maybe_async(
          {assigns(socket)[:feed_name] || assigns(socket)[:feed_id],
           assigns(socket)[:feed_filters]},
          ...
        )
        |> LiveHandler.insert_feed(socket, ...)

      maybe_subscribe(socket)
      |> ok_socket()
    else
      debug(
        "a feed was NOT provided, but we don't have a user socket connected, so we just pass assigns and wait for the socket to connect"
      )

      ok_socket(socket)
    end
  end

  defp do_update_awaiting_feed(%{feed: :loading} = assigns, socket) do
    debug("a feed is being loaded async")

    ok_socket(assign(socket, assigns))
  end

  defp ok_socket(socket) do
    # debug(assigns(socket)[:__context__][:current_params], "fsa")

    {:ok,
     socket
     |> assign(
       feed_component_id: assigns(socket)[:id],
       hide_actions:
         assigns(socket)[:hide_actions] ||
           (Settings.get(
              [
                Bonfire.UI.Social.Activity.ActionsLive,
                :feed,
                :hide_until_hovered
              ],
              nil,
              current_user: current_user(socket),
              name: l("Hide Activity Actions"),
              description:
                l("Hide actions (such a like or boost) in feeds until users hover over them.")
            ) && "until_hovered"),
       hide_activities:
         assigns(socket)[:hide_activities] ||
           assigns(socket)[:__context__][:current_params]["hide_activities"]
     )}
  end

  def maybe_subscribe(socket) do
    feed_name =
      e(assigns(socket), :feed_name, nil) || e(assigns(socket), :feed_filters, :feed_name, nil)

    if feed_name in [:local, :remote, :public, :custom_boundaries, :explore] do
      # A concept feed (:local/:remote/:public/…) must subscribe to its bucket LIST — the SAME ids the
      # query reads (`Feeds.named_feed_ids`) — so addressed activities, broadcast to their origin×boundary
      # buckets, reach the page. assigns[:feed_id] holds only the legacy SINGULAR id, which misses them.
      do_maybe_subscribe(
        socket,
        Bonfire.Social.Feeds.named_feed_ids(feed_name, current_user: current_user(socket))
      )
    else
      case e(assigns(socket), :feed_ids, nil) |> Enums.filter_empty(nil) ||
             e(assigns(socket), :runtime_filters, :feed_ids, nil) |> Enums.filter_empty(nil) ||
             e(assigns(socket), :feed_filters, :feed_ids, nil) |> Enums.filter_empty(nil) ||
             e(assigns(socket), :feed_id, nil) do
        nil ->
          debug("no feed_id known, not subscribing to live updates")
          socket

        :user_activities ->
          do_maybe_subscribe(
            socket,
            Bonfire.Social.Feeds.feed_id(:outbox, e(assigns(socket), :subject_user, nil))
          )

        feed when is_atom(feed) ->
          debug(feed, "lookup feed")

          do_maybe_subscribe(
            socket,
            Bonfire.Social.Feeds.user_named_or_feed_id(
              feed,
              e(assigns(socket), :subject_user, nil) || current_user(socket)
            )
          )

        feed_or_feeds ->
          do_maybe_subscribe(socket, feed_or_feeds)
      end
    end
  end

  defp do_maybe_subscribe(socket, feed_id) when is_binary(feed_id) or is_list(feed_id) do
    already_pubsub_subscribed = e(assigns(socket), :feed_pubsub_subscribed, nil)

    if already_pubsub_subscribed == feed_id do
      socket
    else
      # a feed id, or a list of them
      PubSub.subscribe_once(feed_id, socket)

      socket
      |> assign(feed_pubsub_subscribed: feed_id)
    end
  end

  defp do_maybe_subscribe(socket, feed_id) do
    debug(feed_id, "feed_id(s) not recognised, NOT subscribing")
    socket
  end

  # def handle_info({:new_activity, data}, socket) do
  #   debug(feed_live_pubsub_received: data)

  #   # maybe_send_update(Bonfire.UI.Social.FeedLive, "feed", new_activity: data)

  #   {:noreply, socket}
  # end

  # def handle_event("select_tab", attrs, socket) do
  #   tab = maybe_to_atom(e(attrs, "name", nil))

  #   debug(attrs, tab)

  #   {:noreply,
  #    socket
  #    |> assign(selected_tab: tab)
  #    |> LiveHandler.insert_feed(LiveHandler.feed_assigns_maybe_async(tab, socket))}
  # end

  @doc """
  Whether the page should hear about this feed's filters after an update: when they changed or have just finished loading. Not while they load, without the preset's own filters: the feed preferences take the first filters they hear of as the feed's defaults.

      iex> Bonfire.UI.Social.FeedLive.announce_filters?(%{}, %{loading: true, feed_filters: %{feed_name: :local}})
      false

      iex> Bonfire.UI.Social.FeedLive.announce_filters?(%{loading: true, feed_filters: %{feed_name: :local}}, %{loading: false, feed_filters: %{feed_name: :local, origin: :local}})
      true

      iex> Bonfire.UI.Social.FeedLive.announce_filters?(%{loading: true, feed_filters: %{}}, %{loading: false, feed_filters: %{}})
      true

      iex> Bonfire.UI.Social.FeedLive.announce_filters?(%{loading: false, feed_filters: %{}}, %{loading: false, feed_filters: %{}})
      false
  """
  def announce_filters?(before, now) do
    now[:loading] != true and
      (before[:loading] == true or now[:feed_filters] != before[:feed_filters])
  end

  defp notify_filter_changes(%{notify_filter_changes: true} = assigns) do
    send(self(), {:feed_filters_changed, assigns.id, assigns.feed_name, assigns.feed_filters})
  end

  defp notify_filter_changes(_assigns), do: :ok

  @doc """
  Whether the feed lists one entry per thread (`dedup_by_thread`): as its filters say when they set it (eg. `false` from the "Latest updates" tab), else as its preset does. The loader merges a named preset's filters on its own (`Map.merge(preset_filters, filters)`), so `feed_filters` here may hold only what the page or the user set: on a group page, `%{time_limit: 7}` after a load more.
  """
  def thread_grouped?(feed_filters, feed_name, context) do
    case e(feed_filters, :dedup_by_thread, nil) do
      nil ->
        is_atom(feed_name) and not is_nil(feed_name) and
          match?(
            {:ok, %{dedup_by_thread: true}},
            Bonfire.Social.FeedLoader.preset_feed_filters(feed_name,
              current_user: current_user(context)
            )
          )

      grouped? ->
        grouped? == true
    end
  end

  def feed_name(assigns),
    do:
      assigns[:feed_name] || assigns[:feed_id] || assigns[:id] ||
        :default

  def handle_event(
        "set_filter",
        %{"Elixir.Bonfire.UI.Social.FeedLive" => attrs},
        socket
      ) do
    handle_event(
      "set_filter",
      attrs,
      socket
    )
  end

  def handle_event(
        "set_filter",
        %{"Bonfire.UI.Social.FeedLive" => attrs},
        socket
      ) do
    handle_event(
      "set_filter",
      attrs,
      socket
    )
  end

  def handle_event(
        "set_filter",
        %{"time_limit" => time_limit} = attrs,
        socket
      ) do
    # Use set_filters for consistency with other filter handling
    set_filters(
      %{time_limit: time_limit}
      |> Map.merge(
        # Handle multiply_limit if present
        case e(attrs, "multiply_limit", nil) |> Types.maybe_to_integer(nil) do
          nil -> %{}
          multiply_limit -> %{deferred_join_multiply_limit: multiply_limit}
        end
      ),
      socket
    )
  end

  def handle_event(
        "set_filter",
        %{"time_limit_idx" => time_limit_idx},
        socket
      ) do
    # special handling for range input control
    selected_value =
      Bonfire.UI.Social.TimeControlLive.find_value_by_index(time_limit_idx)
      |> debug("selected value at index #{time_limit_idx}")

    set_filters(%{time_limit: selected_value}, socket)
  end

  def handle_event(
        "set_filter",
        %{"toggle" => field, "toggle_type" => type} = params,
        socket
      ) do
    # Check if we're NOT using the lite controls AND this is a tab mode click
    if params["tab_mode"] == "true" do
      # Tab behavior for tab filter buttons
      if params["toggle_value"] == "true" do
        # Set this tab as the only active filter
        set_filters(
          %{
            # Clear all possible filter types, then set only the clicked one
            object_types: if(field == "object_types", do: [maybe_to_atom(type)], else: []),
            media_types: if(field == "media_types", do: [maybe_to_atom(type)], else: []),
            activity_types: if(field == "activity_types", do: [maybe_to_atom(type)], else: []),
            # Also clear all exclude lists
            exclude_object_types: [],
            exclude_media_types: [],
            exclude_activity_types: []
          },
          socket,
          true
        )
      else
        # toggle_value is nil or "false" - clicking active tab, so show all
        set_filters(
          %{
            # Clear all filters to show everything
            object_types: [],
            media_types: [],
            activity_types: [],
            exclude_object_types: [],
            exclude_media_types: [],
            exclude_activity_types: []
          },
          socket,
          true
        )
      end
    else
      # Regular behavior for standard controls
      set_type(
        maybe_to_atom(field),
        maybe_to_atom("exclude_#{field}"),
        type,
        params["toggle_value"],
        socket
      )
    end
  end

  def handle_event(
        "mobile_filter_change",
        %{} = params,
        socket
      ) do
    value = params["filter_select"] || ""

    case value do
      "" ->
        # Empty value selected, delegate to set_filter to show all
        handle_event(
          "set_filter",
          %{
            "toggle" => "object_types",
            "toggle_type" => "post",
            "toggle_value" => nil,
            "tab_mode" => "true"
          },
          socket
        )

      _ ->
        case String.split(value, ":") do
          [field, type] when field != "" and type != "" ->
            # Delegate to existing set_filter handler with tab_mode
            handle_event(
              "set_filter",
              %{
                "toggle" => field,
                "toggle_type" => type,
                "toggle_value" => "true",
                "tab_mode" => "true"
              },
              socket
            )

          _ ->
            # Invalid format, ignore
            {:noreply, socket}
        end
    end
  end

  def handle_event(
        "set_filter",
        %{"include" => types},
        socket
      ) do
    # warn(types, "WIP: set_types_filter")

    {_include_map, exclude_map} = Map.split_with(types, fn {_, v} -> v == "true" end)

    set_filters(
      %{
        # activity_types: Map.keys(include_map) # TODO?
        exclude_activity_types: Map.keys(exclude_map)
      },
      socket
    )
  end

  def handle_event(
        "set_filter",
        %{"subject_circles" => circle_id} = _params,
        socket
      )
      when not is_nil(circle_id) do
    current_circles = e(assigns(socket), :feed_filters, :subject_circles, [])

    updated_circles =
      if circle_id in current_circles do
        List.delete(current_circles, circle_id)
      else
        [circle_id | current_circles]
      end
      |> Enum.uniq()

    set_filters(
      %{
        subject_circles: updated_circles
      },
      socket
    )
  end

  def handle_event(
        "set_filter",
        attrs,
        socket
      ) do
    set_filters(
      attrs,
      socket
    )
  end

  def handle_event(
        "apply_filters",
        %{"filters" => filters_json},
        socket
      ) do
    with {:ok, filters} <- Jason.decode(filters_json) do
      # Close the modal
      Bonfire.UI.Common.OpenModalLive.close()

      set_filters(filters, socket, true)
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_event("set_feed_order", %{"feed_order" => order}, socket) do
    case Bonfire.UI.Social.WidgetCustomizeFeedLive.order_filters(
           order,
           assigns(socket)[:feed_filters]
         ) do
      nil -> {:noreply, socket}
      filters -> set_filters(filters, socket, true)
    end
  end

  def handle_event("set_filter_overrides", %{"key" => key, "on" => on}, socket)
      when on in ["true", "false"] do
    attrs =
      Bonfire.Social.Feeds.LiveHandler.override_filters(
        key,
        on == "true",
        assigns(socket)[:feed_filters] || %{}
      )

    if attrs == %{} do
      {:noreply, socket}
    else
      set_filters(attrs, socket, true)
    end
  end

  # Pull-to-refresh: unlike "set" this also discards the fresh set and reading position
  def handle_event("refresh", _attrs, socket) do
    reset_to_newest(socket)
  end

  # def handle_event(
  #       "live_select_change",
  #       %{"text" => text, "id" => live_select_id, "field" => field},
  #       socket
  #     ) do
  #   options =
  #     case field do
  #       "subject_circles" ->
  #         Bonfire.UI.Boundaries.SetBoundariesLive.circles_for_multiselect(
  #           assigns(socket)[:__context__],
  #           :subject_circles,
  #           text
  #         )

  #       _ ->
  #         []
  #     end

  #   send_update(LiveSelect.Component, id: live_select_id, options: options)
  #   {:noreply, socket}
  # end

  def handle_event("toggle_circle_filter", %{"circle_id" => circle_id}, socket) do
    current_circles = e(socket.assigns, :feed_filters, :subject_circles, [])

    updated_circles =
      if circle_id in current_circles do
        List.delete(current_circles, circle_id)
      else
        [circle_id | current_circles] |> Enum.uniq()
      end

    set_filters(
      %{
        "Elixir.Bonfire.UI.Social.FeedLive" => %{
          subject_circles: updated_circles
        }
      },
      socket
    )
  end

  def handle_event("multi_select", %{data: selected}, socket) when is_list(selected) do
    filters =
      Enum.group_by(selected, fn %{} = data -> data["field"] end)
      |> debug()
      |> Enum.reduce(%{}, fn {field, data}, acc ->
        Map.merge(acc, %{
          field =>
            data
            |> Enum.map(&id/1)
            |> Enum.uniq()
        })
      end)
      |> debug()

    set_filters(
      filters,
      socket
    )
  end

  def handle_event("show_fresh", _attrs, socket) do
    {:noreply, assign(socket, fresh_ids: nil, fresh_subjects: nil)}
  end

  def handle_event("jump_to_top", _attrs, socket) do
    # only an unloaded gap above a resumed reading position needs the feed re-queried from the
    # top — activities that arrived live are already sitting at the top of the stream (the
    # client revealed them on click), so revealing them is the whole job
    if is_nil(newer_cursor(assigns(socket))) do
      {:noreply,
       socket
       |> assign(fresh_ids: nil, fresh_subjects: nil)
       |> forget_reading_position()}
    else
      reset_to_newest(socket)
    end
  end

  def handle_event("load_newer", _attrs, socket) do
    case newer_cursor(assigns(socket)) do
      nil -> {:noreply, socket}
      cursor -> LiveHandler.paginate_newer_feed(feed_name(assigns(socket)), cursor, socket)
    end
  end

  def set_filters(
        attrs,
        socket,
        replace_lists \\ false
      ) do
    # debug(attrs, "set_filter")

    # Handle special case: origin: :all should clear the origin filter
    {attrs, should_clear_origin} =
      case attrs do
        %{"origin" => "all"} -> {Map.delete(attrs, "origin"), true}
        %{origin: :all} -> {Map.delete(attrs, :origin), true}
        _ -> {attrs, false}
      end

    # Similarly, sort_by: false means "reset to default ordering" — a nil wouldn't
    # survive the merge below (merge_as_map drops empty fields), so we remove the key
    # from the existing filters instead (used when applying explicit filter replacements)
    {attrs, should_clear_sort} =
      case attrs do
        %{"sort_by" => "false"} -> {Map.delete(attrs, "sort_by"), true}
        %{sort_by: false} -> {Map.delete(attrs, :sort_by), true}
        _ -> {attrs, false}
      end

    case FeedFilters.validate(attrs) do
      {:ok, filters} ->
        existing_filters = assigns(socket)[:feed_filters] || %{}

        # `validate` returns a whole FeedFilters struct, so every field this event didn't send comes back at its default (eg. `dedup_by_thread: false`, `show_objects_only_once: true`, `sort_order: :desc`) and would overwrite the feed's own: keep only the fields it sent
        filters = Map.take(filters, sent_filter_keys(attrs))

        # # Validation fills in :desc even for content-only changes; keep the chosen direction.
        # filters =
        #   if Map.has_key?(attrs, :sort_order) or Map.has_key?(attrs, "sort_order"),
        #     do: filters,
        #     else: Map.put(filters, :sort_order, e(existing_filters, :sort_order, :desc))

        explicit_filter_replacements =
          if replace_lists do
            explicit_filter_replacements(attrs, filters)
          else
            %{}
          end

        # If we need to clear origin, remove it from existing filters
        existing_filters =
          if should_clear_origin do
            Map.delete(existing_filters, :origin)
          else
            existing_filters
          end

        existing_filters =
          if should_clear_sort do
            Map.delete(existing_filters, :sort_by)
          else
            existing_filters
          end

        reload(
          # Enums.merge_to_struct(
          #   FeedFilters,
          Enums.merge_as_map(
            debug(existing_filters, "existing filters"),
            filters
            |> debug("validated")
          )
          |> Map.merge(explicit_filter_replacements)
          |> debug("merged"),
          socket,
          # reload in place (`reset` false: old entries stay visible under the slim "reloading" indicator) except in tests, where feeds load synchronously and `reload` inserts the new edges with `reset: reset`, so `false` would append them to the old entries. The browser's async load always resets the stream. So tests don't run this in-place path (eg. a sticky `hide_activities` only showed in the browser)
          Config.env() == :test
        )

      e ->
        error(e)
    end
  end

  defp sent_filter_keys(attrs) do
    Enum.filter(FeedFilters.supported_filters(), fn key ->
      Map.has_key?(attrs, key) or Map.has_key?(attrs, to_string(key))
    end)
  end

  defp explicit_filter_replacements(attrs, filters) do
    Enum.reduce(FeedFilters.supported_filters(), %{}, fn key, replacements ->
      raw_value =
        if Map.has_key?(attrs, key),
          do: Map.get(attrs, key),
          else: Map.get(attrs, to_string(key), :not_set)

      value = Map.get(filters, key)

      cond do
        raw_value == [] -> Map.put(replacements, key, [])
        raw_value != :not_set and is_list(value) -> Map.put(replacements, key, value)
        raw_value != :not_set and value in [false, 0] -> Map.put(replacements, key, value)
        true -> replacements
      end
    end)
  end

  # `reset` does two things: it picks the display (true: the big loading spinner with no entries, false: the slim "reloading" indicator over the old entries) and, when the feed loads synchronously (tests), whether the new edges replace the stream or are appended to it. An async load (the browser) always replaces the stream (`feed_assigns_maybe_async/4`'s `reset_stream` below)
  def reload(
        feed_filters \\ nil,
        socket,
        reset \\ true
      ) do
    socket = reload_without_notifying(feed_filters, socket, reset)
    notify_filter_changes(assigns(socket))
    {:noreply, socket}
  end

  defp reload_without_notifying(feed_filters, socket, reset) do
    # need to reload feed so streams are updated

    assigns = assigns(socket)

    feed_filters = feed_filters || e(assigns, :feed_filters, %{})

    feed_name = feed_name(assigns)

    socket =
      socket
      |> assign(
        # an async load addresses its result at `assigns[:feed_component_id]` but a LiveComponent's socket carries its id as `assigns[:id]`, so without this a reload started from inside this component dispatches to a recomputed id and the result never arrives (invisible in `:test`, where feeds load synchronously)
        feed_component_id: e(assigns, :feed_component_id, nil) || e(assigns, :id, nil),
        loading: reset,
        reloading: !reset,
        page_info: nil,
        previous_page_info: nil,
        newer_page_info: nil,
        resumed_from_marker: nil,
        # a stale count from the previous filters makes an empty result render the end-of-feed
        # message instead of the empty state
        feed_count: nil,
        # the `preload_more` event sets this to "infinite_scroll" and it STICKS in assigns, so after any scroll-triggered preload every later stream render marks its entries `hidden`, waiting on scroll JS to reveal them. A reload is a fresh first page whether or not it resets the stream (`set_filters` reloads in place outside tests), so it has to be visible or the feed looks empty while holding rows
        # hide_activities: if(reset, do: nil, else: e(assigns, :hide_activities, nil)),
        hide_activities: nil,
        feed_filters: feed_filters
      )

    # |> assign(:page_header_aside, LiveHandler.page_header_asides(...))

    feed_assigns =
      LiveHandler.feed_assigns_maybe_async(
        {feed_name, feed_filters},
        socket,
        true,
        true
      )
      |> debug("reload with feed_assigns")

    LiveHandler.insert_feed(socket, feed_assigns, reset: reset)
  end

  defp set_type(include_field, exclude_field, type, value, socket) do
    do_set_type(
      List.wrap(ed(assigns(socket), :feed_filters, include_field, [])),
      List.wrap(ed(assigns(socket), :feed_filters, exclude_field, [])),
      include_field,
      exclude_field,
      Types.maybe_to_atom(type),
      value,
      socket
    )
  end

  defp do_set_type(
         already_selected,
         already_excluded,
         include_field,
         exclude_field,
         type,
         "true",
         socket
       ) do
    set_filters(
      %{
        include_field => already_selected ++ [type],
        exclude_field => already_excluded |> Enum.reject(&(&1 == type))
      }
      |> debug(),
      socket,
      true
    )
  end

  defp do_set_type(
         already_selected,
         already_excluded,
         include_field,
         exclude_field,
         type,
         "false",
         socket
       ) do
    set_filters(
      %{
        include_field => already_selected |> Enum.reject(&(&1 == type)),
        exclude_field => already_excluded ++ [type]
      }
      |> debug(),
      socket,
      true
    )
  end

  defp do_set_type(
         already_selected,
         already_excluded,
         include_field,
         exclude_field,
         type,
         _value,
         socket
       ) do
    set_filters(
      %{
        include_field => already_selected |> Enum.reject(&(&1 == type)),
        exclude_field => already_excluded |> Enum.reject(&(&1 == type))
      }
      |> debug(),
      socket,
      true
    )
  end

  # The cursor of the not-yet-loaded page above a resumed reading position, or nil once
  # exhausted (the fork sets start_cursor nil on the first page — see FeedLoader.feed_filtered/3).
  defp newer_cursor(assigns) do
    case LoadMoreLive.start_cursor(assigns[:newer_page_info]) do
      cursor when is_binary(cursor) and cursor != "" -> cursor
      _ -> nil
    end
  end

  # Shared "show newest" reset: drop the fresh set and reading position, re-query from the top.
  defp reset_to_newest(socket) do
    reload(
      nil,
      socket |> assign(fresh_ids: nil, fresh_subjects: nil) |> forget_reading_position(),
      true
    )
  end

  # Jumping to the top is an explicit "take me back to the newest", so the saved position is no
  # longer where the reader wants to resume. The server side is shared with the browser-driven
  # clear; the client also needs telling, or its localStorage copy would resume from it on the
  # next mount.
  defp forget_reading_position(socket) do
    feed_name = assigns(socket)[:feed_name]

    if assigns(socket)[:enable_marker] == true and is_atom(feed_name) and not is_nil(feed_name) do
      socket
      |> LiveHandler.clear_reading_position(feed_name)
      |> push_event("clear_reading_position", %{feed_name: to_string(feed_name)})
    else
      socket
    end
  end

  @doc """
  Whether "Show older activities" fires on scroll: only with infinite scroll on auto, and not on an empty feed, where it is in view at once and would undo the time range the reader just chose. An empty page after others (it has a previous cursor) isn't an empty feed.

      iex> Bonfire.UI.Social.FeedLive.autoload_older?(true, 3, nil)
      true

      iex> Bonfire.UI.Social.FeedLive.autoload_older?(true, 0, nil)
      false

      iex> Bonfire.UI.Social.FeedLive.autoload_older?(true, 0, "cursor")
      true

      iex> Bonfire.UI.Social.FeedLive.autoload_older?(:preload, 3, nil)
      false
  """
  def autoload_older?(infinite_scroll, feed_count, previous_cursor),
    do: infinite_scroll == true and (feed_count not in [nil, 0] or not is_nil(previous_cursor))

  # a popularity sort can't go past the max window (asking for none gets it), so once there, "Show older" would only reload the same window
  defp can_widen_window?(filters, time_limit) do
    e(filters, :sort_by, nil) not in [:popularity_score, "popularity_score"] or
      time_limit < Bonfire.Social.FeedLoader.max_sort_window_days()
  end

  # see the `check_object_boundary` prop: only the explicit `{:signed_in, verbs}` skips guests
  defp check_object_boundary?({:signed_in, verbs}, context),
    do: (current_user_id(context) && verbs) || false

  defp check_object_boundary?(check, _context), do: check
end
