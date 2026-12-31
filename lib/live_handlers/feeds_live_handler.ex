defmodule Bonfire.Social.Feeds.LiveHandler do
  use Bonfire.UI.Common.Web, :live_handler

  # pagination, opening an activity, and replying (a guest is sent to the remote interaction flow by the handler itself)
  @guest_allowed_events ~w(load_more preload_more open_activity reply_to_activity)
  use Untangle
  alias Bonfire.Social.Activities
  alias Bonfire.Data.Social.Activity
  alias Bonfire.UI.Social.ActivityLive
  alias Bonfire.Social.FeedActivities
  alias Bonfire.Social.FeedLoader
  alias Bonfire.Common.PubSub

  @spec handle_params(any(), any(), any()) :: {:noreply, any()}
  def handle_params(
        %{"after" => _cursor_after} = attrs,
        _,
        %{assigns: assigns} = socket
      ) do
    paginate_feed(
      e(assigns, :feed_name, nil) || e(assigns, :feed_id, nil) ||
        e(assigns, :feed_ids, nil) || e(assigns, :id, nil),
      attrs,
      socket,
      hide_activities: false
    )
  end

  def handle_params(_attrs, _, socket) do
    {:noreply, socket}
  end

  def handle_event(
        "reading_position_updated",
        %{"feed_name" => feed_name, "cursor" => cursor},
        socket
      ) do
    if reading_position_update_allowed?(socket, feed_name, cursor) do
      Bonfire.Social.Markers.save_reading_position(current_user(socket), feed_name, cursor)
    end

    {:noreply, socket}
  end

  def handle_event("reading_position_cleared", %{"feed_name" => feed_name}, socket) do
    socket =
      if reading_position_clear_allowed?(socket, feed_name),
        do: clear_reading_position(socket, feed_name),
        else: socket

    {:noreply, socket}
  end

  def handle_event("load_more", %{"context" => feed_id} = attrs, socket)
      when is_binary(feed_id) do
    paginate_feed(feed_id, attrs, socket, hide_activities: false)
  end

  def handle_event("load_more", attrs, %{assigns: assigns} = socket) do
    paginate_feed(
      e(assigns, :feed_name, nil) || e(assigns, :feed_id, nil) ||
        e(assigns, :feed_ids, nil) || e(assigns, :id, nil),
      attrs,
      socket,
      hide_activities: false
    )
  end

  def handle_event("preload_more", %{"context" => feed_id} = attrs, %{assigns: _assigns} = socket)
      when is_binary(feed_id) do
    paginate_feed(feed_id, attrs, socket, hide_activities: "infinite_scroll")
  end

  def handle_event("preload_more", attrs, %{assigns: assigns} = socket) do
    paginate_feed(
      e(assigns, :feed_name, nil) || e(assigns, :feed_id, nil) ||
        e(assigns, :feed_ids, nil) || e(assigns, :id, nil),
      attrs,
      socket,
      hide_activities: "infinite_scroll"
    )
  end

  def handle_event("fetch_replies", params, %{assigns: assigns} = socket) do
    fetch_with_ap_id_fallback(
      :fetch_replies,
      params["id"] || assigns[:post] || assigns[:object],
      user_id: current_user_id(assigns),
      # TODO: clean/document these?
      mode: :async,
      fetch_collection: :async,
      fetch_collection_entries: :async,
      triggered_by: "live_handler:fetch_replies"
    )

    {:noreply,
     socket
     |> assign_flash(
       :info,
       l("Syncing with remote server. Content will gradually appear in the thread..")
     )}
  end

  def handle_event("fetch_thread", params, socket) do
    fetch_with_ap_id_fallback(
      :fetch_thread,
      params["id"] || assigns(socket)[:post] || assigns(socket)[:object],
      user_id: current_user_id(socket),
      # TODO: clean/document these?
      mode: :async,
      fetch_collection: :async,
      fetch_collection_entries: true,
      triggered_by: "live_handler:fetch_thread"
    )

    {:noreply,
     socket
     |> assign_flash(
       :info,
       l("Syncing with remote server. Content will gradually appear in the thread..")
     )}
  end

  # Embed Reply button sends the object id as phx-value-id, but the event
  # reaches the LiveView (no phx-target) whose assigns lack object/activity —
  # reuse the Threads "reply" handler which already resolves id-or-assigns.
  def handle_event("reply_to_activity", %{"id" => id} = params, socket)
      when is_binary(id) and id != "" do
    Bonfire.Social.Threads.LiveHandler.handle_event("reply", params, socket)
  end

  def handle_event("reply_to_activity", _params, socket) do
    activity = e(assigns(socket), :activity, %{})
    object_boundary = e(assigns(socket), :object_boundary, nil)

    Bonfire.Social.Threads.LiveHandler.reply(
      e(assigns(socket), :object, nil) ||
        e(activity, :object, nil) ||
        e(assigns(socket), :object_id, nil) ||
        e(activity, :object_id, nil),
      activity,
      object_boundary,
      socket
    )
  end

  def handle_event("delete", %{"id" => id} = _params, socket) do
    with num when is_integer(num) <-
           Bonfire.Social.Activities.delete(id, current_user: current_user_required!(socket)) do
      Bonfire.UI.Common.OpenModalLive.close()

      {:noreply,
       socket
       |> assign_flash(:info, l("Deleted from %{number} feeds!", number: num))}
    end
  end

  # the only feeds a client may publish into are the instance moderators' notifications (escalating something the user can see): anyone else's feeds and notifications are not the client's to choose
  def handle_event("publish", %{"to" => "instance_moderators"} = params, socket) do
    current_user = current_user_required!(socket)
    activity = e(assigns(socket), :activity, nil) || id(params)

    if activity do
      object = e(assigns(socket), :object, nil) || activity

      if Bonfire.Boundaries.can?(current_user, :read, e(activity, :object_id, nil) || object) ==
           true do
        to =
          [notifications: Bonfire.Social.Flags.instance_moderators()]
          |> FeedActivities.get_publish_feed_ids()

        with {:ok, _} <-
               FeedActivities.maybe_feed_publish(current_user, activity, object, to,
                 current_user: current_user
               ) do
          {:noreply,
           socket
           |> assign_flash(:info, l("Done!"))}
        end
      else
        error(object, "No permission to publish this")
        {:error, :not_permitted}
      end
    else
      error("No activity to publish")
    end
  end

  def handle_event("publish", %{"to" => _to}, socket) do
    current_user_required!(socket)
    error("No permission to publish to these feeds")
    {:error, :not_permitted}
  end

  def handle_event("open_activity", %{"ignore" => "true"} = _params, socket) do
    {:noreply, socket}
  end

  # def handle_event("open_activity", %{"permalink" => "/post/" <> _, "id" => id}, socket)
  #     when is_binary(id) and id != "" do
  #   preview_thread(socket, %{post_id: id})
  # end

  # def handle_event("open_activity", %{"id" => id}, socket) when is_binary(id) and id != "" do
  #   preview_thread(socket, %{object_id: id})
  # end

  def handle_event("open_activity", %{"permalink" => permalink} = _params, socket)
      when is_binary(permalink) and permalink != "" do
    debug("open_activity: redirect to the object URI")

    {:noreply,
     socket
     |> redirect_to(permalink)}
  end

  def handle_event("open_activity", _params, socket) do
    debug("open_activity with no valid params")
    {:noreply, socket}
  end

  # def handle_event("mark_seen", _params, %{assigns: %{activity: %{id: activity_id}}} = socket) when is_binary(feed_id) and is_binary(activity_id) do
  #   warn("TODO: mark as read: #{activity_id} in #{feed_id}")

  #   # maybe_send_update(Bonfire.UI.Common.BadgeCounterLive, feed_id, count--)

  #   {:noreply, socket}
  # end

  def handle_event(
        "mark_seen",
        %{"scope" => "all", "feed_id" => feed_id},
        %{assigns: %{count: count}} = socket
      )
      when is_binary(feed_id) do
    current_user = current_user_required!(socket)

    marked =
      if current_user do
        # apply_task(:async, fn -> # TODO? asynchronously simply so the count is updated quicker for the user
        debug(feed_id, "mark_seen: all in feed")
        FeedActivities.mark_all_seen(feed_id, socket)
        # end)
      end

    new_count = count - (marked || 0)

    # Update PersistentLive's cached badge count so it reflects after navigation
    Bonfire.UI.Common.Presence.process_put(
      current_user_id(socket),
      {:badge_count, feed_id},
      new_count
    )

    {:noreply,
     socket
     |> assign(count: new_count)}
  end

  def handle_event(
        "mark_seen",
        %{"activity_id" => activity_id},
        %{assigns: %{count: count}} = socket
      )
      when is_binary(activity_id) and activity_id != "" do
    if _current_user = current_user_required!(socket),
      do:
        apply_task(
          :start_async,
          fn ->
            # asynchronously simply so the count is updated quicker for the user
            debug(activity_id, "mark_seen")
            Bonfire.Social.Seen.mark_seen(socket, activity_id)
          end,
          socket: socket,
          id: "mark_seen"
        )

    new_count = count - 1
    feed_id = e(assigns(socket), :feed_id, nil)

    # Update PersistentLive's cached badge count so it reflects after navigation
    if feed_id,
      do:
        Bonfire.UI.Common.Presence.process_put(
          current_user_id(socket),
          {:badge_count, feed_id},
          new_count
        )

    {:noreply,
     socket
     |> assign(count: new_count)}
  end

  def handle_event("mark_seen", params, socket) do
    # warn(assigns, "mark as read: needed params not found")
    warn(params, "mark_seen: needed params not found")
    {:noreply, socket}
  end

  def handle_event("preset_create", %{"name" => name} = params, socket) do
    debug(params)

    with %{} = filters <- e(assigns(socket), :feed_filters, nil) || error("no filters"),
         user = preset_user(socket),
         :ok <- validate_feed_name_unique(name, user),
         preset_settings <-
           Enums.map_put_in(
             [:bonfire_social, Bonfire.Social.Feeds, :feed_presets, maybe_to_atom(name)],
             %{
               name: name,
               description: params["description"],
               icon: "ph:rss-simple-fill",
               exclude_from_nav: params["show_in_nav"] != "on",
               filters:
                 filters
                 |> Enums.nested_structs_to_maps()
                 |> Map.take(
                   Enum.map(Bonfire.Social.FeedFilters.supported_filters(), &to_string/1) ++
                     Bonfire.Social.FeedFilters.supported_filters()
                 )
             }
           ),
         settings_attrs <-
           if(params["set_as_default"] == "on",
             do: Map.put(preset_settings, Bonfire.UI.Social.FeedLive, %{default_feed: name}),
             else: preset_settings
           ),
         {:ok, settings} <-
           Bonfire.Common.Settings.set(settings_attrs, current_user: user) do
      Bonfire.UI.Common.OpenModalLive.close()

      {
        :noreply,
        socket
        |> maybe_send_context(settings)
        |> assign_flash(:info, l("Feed created successfully"))
      }
    else
      {:error, :duplicate_name} ->
        {
          :noreply,
          socket
          |> assign_flash(
            :error,
            l("A feed with this name already exists. Please choose a different name.")
          )
        }

      error ->
        error(error)

        {
          :noreply,
          socket |> assign_flash(:error, l("Could not create feed preset"))
        }
    end
  end

  # sent to the page, as these events come from components: it draws the tabs, and a component left with old settings would overwrite this save with its next one
  def handle_event("preset_delete", %{"id" => id} = params, socket) do
    debug(params)

    with {:ok, settings} <-
           Bonfire.Common.Settings.delete(
             [:bonfire_social, Bonfire.Social.Feeds, :feed_presets, maybe_to_atom(id)],
             current_user: preset_user(socket)
           ) do
      {
        :noreply,
        socket |> maybe_send_context(settings)
      }
    end
  end

  def handle_event("preset_set_default", %{"id" => id}, socket) do
    user = preset_user(socket)

    preset =
      Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user)
      |> Enum.find(fn {slug, _preset} -> to_string(slug) == id end)

    case preset do
      {slug, _preset} ->
        with {:ok, settings} <-
               Bonfire.Common.Settings.put(
                 [Bonfire.UI.Social.FeedLive, :default_feed],
                 slug,
                 current_user: user
               ) do
          {:noreply, maybe_send_context(socket, settings)}
        end

      nil ->
        {:noreply, socket}
    end
  end

  def handle_event("preset_nav_reorder", %{"target_order" => order}, socket)
      when is_list(order) do
    user = preset_user(socket)

    available_ids =
      Bonfire.UI.Social.FeedNavigation.list_presets(current_user: user)
      |> Enum.map(fn {id, _preset} -> to_string(id) end)

    # only the pinned feeds are dragged, so the others keep their order after them; an unknown or repeated feed is refused
    if order != [] and order -- available_ids == [] do
      with {:ok, settings} <-
             Bonfire.Common.Settings.put(
               [Bonfire.UI.Social.FeedLive, :nav_order],
               order ++ (available_ids -- order),
               current_user: user
             ) do
        {:noreply, maybe_send_context(socket, settings)}
      end
    else
      {:noreply, socket}
    end
  end

  def handle_event("preset_nav_toggle", %{"id" => id, "exclude" => exclude} = _params, socket) do
    debug(exclude, "preset_nav_toggle params")

    with {:ok, settings} <-
           Bonfire.Common.Settings.put(
             [
               :bonfire_social,
               Bonfire.Social.Feeds,
               :feed_presets,
               maybe_to_atom(id),
               :exclude_from_nav
             ],
             exclude,
             current_user: preset_user(socket)
           ) do
      {
        :noreply,
        socket
        |> maybe_send_context(settings)
        # the row moves to the other list, which drops the keyboard focus
        |> push_event("feed_pin_toggled", %{id: id})
      }
    end
  end

  # from the context, as `current_user/1` prefers a component's own copy: saving leaves one there, which is stale once another component saves
  defp preset_user(socket), do: current_user_required!(assigns(socket)[:__context__])

  @doc """
  Used from a LiveView's `mount` / `handle_params` so visiting a page
  (e.g. `/messages`, `/notifications`) clears its badge — same effect
  as clicking the "Mark all as read" button.

  No-op on dead views to avoid double-writing on the initial HTTP
  render. Idempotent within a connection: tracks `:badge_cleared_for_feed`
  in assigns so pagination / tab changes don't re-fire the work.
  """
  def mark_feed_seen_on_visit(feed_id, socket) do
    if socket_connected?(socket) do
      current_user = current_user(socket)
      feed_uid = current_user && Bonfire.Social.Feeds.user_named_or_feed_id(feed_id, socket)
      already_cleared? = e(assigns(socket), :badge_cleared_for_feed, nil) == feed_uid

      if is_binary(feed_uid) and not already_cleared?,
        do: do_mark_feed_seen_on_visit(socket, feed_uid, current_user),
        else: socket
    else
      socket
    end
  end

  defp do_mark_feed_seen_on_visit(socket, feed_uid, _current_user) do
    FeedActivities.mark_all_seen(feed_uid, socket)

    PubSub.broadcast(
      "unseen_count:#{feed_uid}",
      {{Bonfire.Social.Feeds, :count_reset}, %{feed_id: feed_uid}}
    )

    Bonfire.UI.Common.Presence.process_put(
      current_user_id(socket),
      {:badge_count, feed_uid},
      0
    )

    assign(socket, :badge_cleared_for_feed, feed_uid)
  end

  def handle_info({:count_increment, %{feed_id: feed_id}}, socket) do
    debug(feed_id, "count_increment")
    forward_to_badge_counter(socket, feed_id, count_increment: 1)
    {:noreply, socket}
  end

  def handle_info({:count_reset, %{feed_id: feed_id}}, socket) do
    debug(feed_id, "count_reset")
    forward_to_badge_counter(socket, feed_id, count_loaded: true, count: 0, feed_id: feed_id)
    {:noreply, socket}
  end

  def handle_info({:count_set, %{feed_id: feed_id, count: count}}, socket) do
    debug(feed_id, "count_set")
    forward_to_badge_counter(socket, feed_id, count_loaded: true, count: count, feed_id: feed_id)
    {:noreply, socket}
  end

  # `PersistentLive` hosts no `FeedLive`, so there is no feed to update: leave it unhandled (the flag `LiveHandlers` sets when no handler matches) before any query, so the router falls through to the view's own `handle_info` clause
  def handle_info({:new_activity, _data}, %{view: Bonfire.UI.Common.PersistentLive} = socket),
    do: {:noreply, assign(socket, :__no_handle_info_handled__, true)}

  def handle_info({:new_activity, data}, socket) do
    feed_ids = e(data, :feed_ids, nil)

    activity =
      e(data, :activity, nil)
      |> debug("received new_activity")

    # dump(data)
    current_user = current_user(socket)

    # check if blocked by boundaries. A keyword match isn't dropped here: the card shows its placeholder like any other (`put_hide_content/2`)
    # Bonfire.Social.show_activity?(activity, current_user: current_user) and
    permitted? =
      Bonfire.Common.Needles.exists?([id: e(activity, :object, :id, nil) || id(activity)],
        current_user: current_user
      )

    if permitted? && is_list(feed_ids) do
      my_home_feed_ids = Bonfire.Social.Feeds.my_home_feed_ids(current_user)

      feed_ids =
        if my_home_feed_ids != [] &&
             Enum.any?(feed_ids, fn feed_id -> feed_id in my_home_feed_ids end) do
          # if activity targets any feeds we're following and/or meant to see in home feed, then target the home feed as well
          feed_ids ++ [Bonfire.Social.Feeds.my_feed_id(:inbox, current_user)]
        else
          feed_ids
        end

      send_feed_updates(nil, feed_ids, [new_activity: activity], Bonfire.UI.Social.FeedLive)
    else
      # a scheduled post is no longer pushed (`Bonfire.Social.LivePush.emit_live/3`), so this check is not needed
      # if Bonfire.Common.DatesTimes.compare(
      #      e(activity, :object, :id, nil) || id(activity),
      #      Bonfire.Common.DatesTimes.now()
      #    ) == :gt do
      #   debug("not showing an activity scheduled for later")
      # else
      warn("User does not have permission to view this pushed activity, skipping")
      # end
    end

    {:noreply, socket}
  end

  def handle_info({:hide_activity, data}, socket) do
    if socket_connected?(socket), do: remove_activity(data[:activity_id])

    {:noreply, socket}
  end

  def handle_info({:load_feed, key}, socket) do
    {entries, assigns} = feed_assigns(key, socket)

    {:noreply,
     socket
     |> assign_generic(assigns)
     |> insert_feed(entries, to_options(socket))}
  end

  defp forward_to_badge_counter(socket, feed_id, assigns) do
    if socket_connected?(socket),
      do:
        maybe_send_update(Bonfire.UI.Common.BadgeCounterLive, "unseen_count_#{feed_id}", assigns)
  end

  def remove_activity(activity) do
    activity_id = id(activity)
    # its copies in feeds with an `id_prefix`
    prefixed_ids = ComponentID.component_ids(ActivityLive, activity_id)

    maybe_send_update(
      ActivityLive,
      [ActivityLive.component_id(activity_id, nil) | prefixed_ids],
      activity_remove: true
    )
  end

  def reply_to_activity(js \\ %JS{}, target) do
    js
    |> JS.push(
      "Bonfire.Social.Feeds:reply_to_activity",
      target: target
    )
    |> Bonfire.UI.Common.SmartInput.LiveHandler.maximize()

    # NOTE: inline_expand for the embed composer is dispatched server-side
    # after the portal teleports (see threads_live_handler.ex :thread_embed),
    # to avoid expanding the composer before it moves — which would glitch.
  end

  # defp send_feed_updates(pid, feed_ids, assigns, component)

  # defp send_feed_updates(pid, feed_ids, {[], assigns}, component) when is_list(assigns) do
  #   debug("nothing to send") # NOTE: doing this means empty feed stays in loading state
  # end

  defp send_feed_updates(pid, feed_ids, {entries, assigns}, component) when is_list(assigns) do
    send_feed_updates(
      pid,
      feed_ids,
      Keyword.merge(assigns, insert_stream: %{feed: entries}),
      component
    )
  end

  # defp send_feed_updates(
  #        pid,
  #        "Bonfire-UI-Social-FeedLive_" <> _ = feed_id,
  #        assigns,
  #        component
  #      )
  #      when (is_pid(pid) or is_nil(pid)) and (is_list(assigns) or is_map(assigns)) do
  #   debug("#{feed_id}", "Sending feed update to component")
  #   debug(assigns)
  #   maybe_send_update(component, feed_id, assigns, pid)
  # end

  defp send_feed_updates(pid, feed_id, assigns, component)
       when (is_pid(pid) or is_nil(pid)) and (is_list(assigns) or is_map(assigns)) and
              is_binary(feed_id) do
    # Format the feed_id to match the expected component ID pattern
    # TODO: clean this up with more consistent component IDs
    # component_id = "Bonfire-UI-Social-FeedLive__for_#{feed_id}"
    # debug(component_id, "Sending feed update to properly formatted feed component ID")
    # maybe_send_update(component, component_id, assigns, pid)

    ComponentID.send_updates(component, feed_id, assigns, pid)
  end

  defp send_feed_updates(pid, feed_ids, assigns, component)
       when (is_pid(pid) or is_nil(pid)) and (is_list(assigns) or is_map(assigns)) and
              is_list(feed_ids) do
    debug(feed_ids, "Sending feed updates to multiple feeds")

    _component_ids =
      Enum.each(feed_ids, fn feed_id when is_binary(feed_id) ->
        # Format the feed_id to match the expected component ID pattern
        # TODO: clean this up with more consistent component IDs
        #  "Bonfire-UI-Social-FeedLive__for_#{feed_id}"
        # |> debug("Sending feed update to properly formatted feed component ID")
        send_feed_updates(pid, feed_id, assigns, component)
      end)

    # maybe_send_update(component, component_ids, assigns, pid)
  end

  defp send_feed_updates(pid, feed_id, assigns, component)
       when (is_pid(pid) or is_nil(pid)) and (is_list(assigns) or is_map(assigns)) do
    maybe_send_update(component, feed_id, assigns)
  end

  defp send_feed_updates(pid, feed_id, {:error, e}, _component) do
    debug(feed_id, "Returning error instead of feed")
    assign_error(%{}, e, pid)
  end

  def paginate_feed(feed_id, attrs, socket, opts \\ [])

  # def paginate_feed("profile_" <> selected_tab_and_user_id, attrs, socket, _opts) do
  #   debug(selected_tab_and_user_id, "paginate user feed")

  #   {:noreply,
  #    socket
  #    |> insert_feed(load_user_feed_assigns(selected_tab_and_user_id, attrs, socket))}
  # end

  # def paginate_feed(feed, attrs, socket, opts)
  #     when feed in [:likes, :bookmarks, :flags, :curated] do
  #   attrs = input_to_atoms(attrs)

  #   opts = opts ++ Keyword.new(attrs) ++ [paginate?: true, current_user: current_user(socket)]

  #   do_paginate_fetch_assign_feed(feed, opts, socket)
  # end

  def paginate_feed(feed_id, attrs, socket, opts) do
    opts =
      paginate_opts(attrs, socket, opts)

    # if(current_user_id(opts) && feed_id == Bonfire.Social.Feeds.my_feed_id(:inbox, opts)) do
    #   debug(
    #     "Feeds - paginate - the feed_id assigned in the view is current user's inbox, so load that"
    #   )

    #   paginate_fetch_assign_default(
    #     opts,
    #     socket
    #   )
    # else
    (feed_id || :default)
    |> debug("feed_id")
    |> paginate_fetch_assign_feed(
      opts,
      socket
    )

    # end
  end

  @doc """
  Loads the page immediately newer than the current restored feed window.

  The domain query returns reverse-chronological edges. They are reversed before insertion because LiveView inserts a list at position zero one item at a time, which reverses the list in the rendered stream.
  """
  def paginate_newer_feed(feed_id, cursor, socket)
      when is_binary(cursor) and cursor != "" do
    opts = to_options(socket)
    filters = e(opts, :feed_filters, %{})
    preloads = e(opts, :activity_preloads, {[], []})

    # only the page size carries over from the restored window: `before` alone asks for the page just newer than the cursor (`FeedLoader.feed_filtered/3`)
    limit =
      case opts[:paginate] do
        paginate when is_list(paginate) -> paginate[:limit]
        _ -> nil
      end

    case FeedLoader.feed(
           feed_id || :default,
           filters,
           opts
           |> Keyword.put(:preload, elem(preloads, 0))
           |> Keyword.put(:paginate, [before: cursor] ++ if(limit, do: [limit: limit], else: []))
         ) do
      %{edges: edges, page_info: page_info} when is_list(edges) ->
        {:noreply,
         socket
         |> assign_generic(newer_page_info: page_info, hide_activities: false)
         |> insert_feed(Enum.reverse(edges), at: 0)}

      other ->
        error(other, "Could not load newer feed activities")
        {:noreply, socket}
    end
  end

  # def paginate_default_feed(attrs, socket, opts \\ []) do
  #   debug("Feeds - paginate - there's no feed_id, so load the default")

  #   paginate_fetch_assign_default(
  #     paginate_opts(attrs, socket, opts),
  #     socket
  #   )
  # end

  def paginate_opts(attrs, socket, opts) do
    attrs = input_to_atoms(attrs)

    opts =
      to_options(socket)
      |> Keyword.merge(opts)

    _opts =
      opts
      |> Keyword.merge(
        prepare_time_limit(
          opts,
          e(attrs, :time_limit, nil)
        )
      )
      |> Keyword.put(
        :deferred_join_multiply_limit,
        e(attrs, :multiply_limit, nil) |> Types.maybe_to_integer(nil) ||
          e(opts, :deferred_join_multiply_limit, nil) || 1
      )
      |> Keyword.put(
        :paginate,
        Keyword.merge(
          Keyword.new(attrs) |> Keyword.delete(:multiply_limit),
          Activities.order_pagination_opts(
            opts[:sort_by] || e(opts, :feed_filters, :sort_by, nil),
            opts[:sort_order] || e(opts, :feed_filters, :sort_order, nil)
          )
        )
      )
      |> Keyword.put_new_lazy(:activity_preloads, fn ->
        activity_preloads_tuple_from_filters(e(opts, :feed_filters, %{}),
          showing_within: e(opts, :showing_within, nil)
        )
      end)
  end

  def extract_time_limit(opts, time_limit) do
    # Priority: attrs > feed_filters > direct time_limit assign
    # feed_filters is updated when user changes filters, so it takes precedence over preset default
    Types.maybe_to_integer(time_limit, nil) ||
      e(opts, :feed_filters, :time_limit, nil) ||
      e(opts, :time_limit, nil)
  end

  def prepare_time_limit(opts, time_limit) do
    time_limit = extract_time_limit(opts, time_limit)

    [
      time_limit: time_limit,
      feed_filters: Map.put(e(opts, :feed_filters, %{}), :time_limit, time_limit)
    ]
  end

  def paginate_fetch_assign_default(opts, socket) do
    # || current_account(socket)
    current = current_user(opts)

    feed_or_tuple =
      if not is_nil(current) do
        feed_id = Bonfire.Social.Feeds.my_feed_id(:inbox, current)
        feed_ids = Bonfire.Social.Feeds.my_home_feed_ids(current)
        {feed_id, feed_ids}
      else
        # fallback to showing instance feed
        Bonfire.Social.Feeds.named_feed_id(:local)
      end

    # FIXME?
    {entries, assigns} = feed_assigns(feed_or_tuple, opts)

    {:noreply,
     socket
     |> assign_generic(
       hide_activities: opts[:hide_activities],
       time_limit: opts[:time_limit],
       feed_filters: opts[:feed_filters],
       deferred_join_multiply_limit: opts[:deferred_join_multiply_limit],
       previous_page_info: e(opts, :page_info, nil),
       feed_count: e(opts, :page_info, :page_count, nil) || Enum.count(entries || []),
       loading: true
     )
     |> assign_generic(assigns)
     |> insert_feed(entries, opts)}
  end

  defp paginate_fetch_assign_feed(:default, opts, socket),
    do: paginate_fetch_assign_default(opts, socket)

  defp paginate_fetch_assign_feed(feed_id, opts, socket) do
    filters =
      e(opts, :feed_filters, nil) || e(opts, :filters, %{})

    preloads = e(opts, :activity_preloads, {[], []})

    feed =
      FeedLoader.feed(
        feed_id,
        filters,
        opts
        |> Keyword.put(:preload, preloads |> elem(0))
      )

    page_info = e(feed, :page_info, [])

    {:noreply,
     socket
     |> assign_generic(
       hide_activities: opts[:hide_activities],
       feed_count: e(page_info, :page_count, nil) || Enum.count(e(feed, :edges, [])),
       time_limit: opts[:time_limit],
       feed_filters: opts[:feed_filters],
       deferred_join_multiply_limit: opts[:deferred_join_multiply_limit],
       loading: true,
       activity_preloads: preloads,
       previous_page_info: e(opts, :page_info, nil),
       page_info: page_info
     )
     |> insert_feed(e(feed, :edges, []), opts)}
  end

  @spec insert_feed(any(), any(), any()) :: any()
  def insert_feed(socket, feed_edges, opts \\ [])

  def insert_feed(socket, {[], assigns}, opts) do
    if opts[:reset] do
      debug(assigns, "nothing to add, but still should reset")

      socket
      |> insert_feed([], opts)
      |> assign_generic(assigns)
      |> assign_generic(
        previous_page_info: nil,
        page_info: nil,
        loading: false,
        reloading: false,
        feed_count: 0
      )
    else
      debug(assigns, "nothing to add")

      previous_page_info = e(opts, :page_info, nil) || e(assigns(socket), :page_info, nil)

      socket
      |> assign_generic(assigns)
      |> assign_generic(
        previous_page_info: previous_page_info,
        loading: false,
        reloading: false
      )

      # |> assign_generic(assigns)
    end
  end

  def insert_feed(socket, {:error, assigns}, _opts) do
    socket
    |> assign_error(assigns)
  end

  def insert_feed(socket, {feed_edges, assigns}, opts) do
    debug(assigns, "inserting edges and assigns")

    socket
    |> assign_generic(assigns)
    |> insert_feed(feed_edges, opts)
  end

  def insert_feed(socket, %Phoenix.LiveView.Socket{} = socket, _opts) do
    debug("got a socket instead")
    socket
  end

  def insert_feed(socket, feed_edges, opts) do
    # socket
    # |> assign_generic(feed: feed_edges)
    if (feed_edges != [] and Keyword.keyword?(feed_edges)) or
         e(feed_edges, :feed_component_id, nil) do
      debug(
        feed_edges,
        "workaround for when we're not actually getting a feed but just a list of assigns (probably because the feed is being loaded async)"
      )

      socket
      |> assign_generic(feed_edges)
    else
      debug(opts, "insert feed into stream with opts")

      socket
      |> assign_generic(
        loading: false,
        reloading: false,
        feed_count:
          e(assigns(socket), :page_info, :page_count, nil) || Enum.count(feed_edges || [])
      )
      |> maybe_stream_insert(:feed, feed_edges || [], opts)
    end
  end

  # TODO: remove
  def assign_feed(socket, assigns, opts \\ [])

  def assign_feed(socket, {_feed_edges, assigns}, _opts) do
    socket
    |> assign_generic(assigns)
  end

  def assign_feed(socket, assigns, _opts) do
    socket
    |> assign_generic(assigns)
  end

  # defp feed_filter_assigns(%{"object_types" => "discussion" = filter}),
  #   do: [
  #     tab_path_suffix: "/#{filter}",
  #     page_title: l("Discussions"),
  #     page_header_icon: "ri:discuss-line"
  #   ]

  # defp feed_filter_assigns(%{"object_types" => "post" = filter}),
  #   do: [
  #     tab_path_suffix: "/#{filter}",
  #     page_title: l("Posts"),
  #     page: "posts",
  #     page_header_icon: "ri:chat-2-line"
  #   ]

  # defp feed_filter_assigns(%{"object_types" => filter}),
  #   do: [
  #     tab_path_suffix: "/#{filter}",
  #     page_title: filter,
  #     showing_within: Types.maybe_to_atom(filter)
  #   ]

  # defp feed_filter_assigns(_),
  #   do: [tab_path_suffix: nil,
  #   page_title: l("Activities"),
  #   page_header_icon: "ph:house-fill"]

  # @decorate time()

  def feed_assigns_maybe_async(other, socket, show_loader \\ true, reset_stream \\ false)

  def feed_assigns_maybe_async(
        {feed_name, filters_or_custom_query_or_feed_id_or_ids},
        socket,
        show_loader,
        reset_stream
      ) do
    feed_name =
      feed_name
      # |> debug()
      |> FeedLoader.feed_name_or_default(current_user_id(socket))

    # |> debug()

    debug(feed_name, "feed_name")
    debug(filters_or_custom_query_or_feed_id_or_ids, "filters_or_custom_query_or_feed_id_or_ids")

    # ++ feed_filter_assigns(filters_or_custom_query_or_feed_id_or_ids)
    assigns =
      Keyword.merge(feed_default_assigns(feed_name, socket),
        loading: show_loader,
        feed_load_ref: new_feed_load_ref()
      )
      |> debug("start by setting feed_default_assigns + feed_filter_assigns")

    # Feed ids a caller passes, in its filters or as `runtime_filters`, were worked out by the page for its reader: they scope the query through `runtime_filters` only, and are taken out of the feed's own filters, so a saved feed can't keep them
    caller_feed_ids =
      Enum.uniq(
        extract_feed_ids(filters_or_custom_query_or_feed_id_or_ids) ++
          extract_feed_ids(e(assigns(socket), :runtime_filters, nil))
      )

    filters_or_custom_query_or_feed_id_or_ids =
      without_feed_ids(filters_or_custom_query_or_feed_id_or_ids)

    # when custom filters are passed, they are what the query will use — don't let the
    # preset-default feed_filters from feed_default_assigns overwrite them on the component
    # while the async load is in flight (it would make the customize-feed widget flash stale
    # state and corrupt any further filter change merged on top in the meantime)
    assigns =
      case filters_or_custom_query_or_feed_id_or_ids do
        %{} = custom_filters when custom_filters != %{} ->
          Keyword.put(assigns, :feed_filters, custom_filters)

        _ ->
          assigns
      end

    # Preserve caller-provided feed_ids when a preset name is also passed,
    # and alias the component under those feed_ids so `send_feed_updates`
    # (which dispatches off feed_ids broadcast by LivePush) can find it.
    assigns = merge_caller_feed_ids(assigns, caller_feed_ids, socket)
    register_feed_ids_alias(caller_feed_ids, assigns[:feed_component_id])

    feed_assigns_maybe_async_load(
      {feed_name, filters_or_custom_query_or_feed_id_or_ids},
      assigns,
      socket,
      reset_stream
    )
  end

  def feed_assigns_maybe_async(feed_name, socket, show_loader, reset_stream) do
    feed_name =
      feed_name
      # |> debug()
      |> FeedLoader.feed_name_or_default(current_user_id(socket))

    # |> debug()

    assigns =
      Keyword.merge(feed_default_assigns(feed_name, socket),
        loading: show_loader,
        feed_load_ref: new_feed_load_ref()
      )
      |> debug("start by setting feed_default_assigns")

    # a caller's runtime feed ids are also the feed this component shows (eg. a group's outbox, which tells an activity it is already in its group) and the feeds whose live updates it gets, as when they come in the filters
    runtime_feed_ids = extract_feed_ids(e(assigns(socket), :runtime_filters, nil))
    assigns = merge_caller_feed_ids(assigns, runtime_feed_ids, socket)
    register_feed_ids_alias(runtime_feed_ids, assigns[:feed_component_id])

    feed_assigns_maybe_async_load(
      {feed_name, assigns[:feed_ids] || assigns[:feed_id]},
      assigns,
      socket,
      reset_stream
    )
  end

  defp extract_feed_ids(filters) do
    e(filters, :feed_ids, nil)
    |> List.wrap()
    |> Enum.filter(&is_binary/1)
  end

  defp without_feed_ids(%{__struct__: _} = filters), do: Map.put(filters, :feed_ids, nil)
  defp without_feed_ids(%{} = filters), do: Map.drop(filters, [:feed_ids, "feed_ids"])
  defp without_feed_ids(other), do: other

  defp register_feed_ids_alias([_ | _] = feed_ids, component_id) when not is_nil(component_id),
    do: ComponentID.register_alias(Bonfire.UI.Social.FeedLive, feed_ids, component_id)

  defp register_feed_ids_alias(_feed_ids, _component_id), do: nil

  defp merge_caller_feed_ids(assigns, [], _socket), do: assigns

  # defp merge_caller_feed_ids(assigns, caller_feed_ids) do
  #   merged_filters =
  #     (assigns[:feed_filters] || %{})
  #     |> Map.put(:feed_ids, caller_feed_ids)
  #
  #   assigns
  #   |> Keyword.put(:feed_ids, caller_feed_ids)
  #   |> Keyword.put(:feed_id, List.first(caller_feed_ids))
  #   |> Keyword.put(:feed_filters, merged_filters)
  # end
  # replaced: the ids go in `runtime_filters`, not `feed_filters`, so saving a feed can't keep them
  defp merge_caller_feed_ids(assigns, caller_feed_ids, socket) do
    runtime_filters =
      (e(assigns(socket), :runtime_filters, nil) || %{})
      |> Map.new()
      |> Map.put(:feed_ids, caller_feed_ids)

    assigns
    |> Keyword.put(:feed_ids, caller_feed_ids)
    |> Keyword.put(:feed_id, List.first(caller_feed_ids))
    |> Keyword.put(:runtime_filters, runtime_filters)
  end

  # Each feed load gets a monotonically-increasing ref, assigned to the component along with
  # the loading placeholder and echoed back with the async result — so `FeedLive` can drop
  # results from loads that were superseded before they finished (e.g. rapid preset-filter
  # changes racing the slower unfiltered initial load).
  defp new_feed_load_ref, do: System.unique_integer([:monotonic, :positive])

  # def page_header_asides(socket, component_id) do
  #   [
  #     page_header_aside: [
  #       {Bonfire.UI.Social.FeedExtraControlsLive,
  #        [
  #          event_target: component_id,
  #          sort_by: e(assigns(socket), :feed_filters, :sort_by, nil),
  #          time_limit: e(assigns(socket), :feed_filters, :sort_by, 7),
  #          sort_order: e(assigns(socket), :sort_order, false)
  #        ]}
  #     ]
  #   ]
  # end

  def feed_default_assigns(:none, _socket), do: []

  def feed_default_assigns(:my = feed_name, socket) do
    feed_id =
      Bonfire.Social.Feeds.my_feed_id(:inbox, socket)
      |> debug(feed_name)

    feed_ids =
      Bonfire.Social.Feeds.my_home_feed_ids(socket)
      |> debug("feed_ids")

    component_id = component_id([feed_id] ++ feed_ids, assigns(socket))

    Keyword.merge(
      [
        feed_name: feed_name,
        feed_id: feed_id,
        feed_ids: feed_ids,
        feed_component_id: component_id,
        feed_count: nil
      ],
      feed_default_assigns_from_preset(feed_name, socket)
    )
  end

  def feed_default_assigns(feed_name, socket)
      when feed_name in [:local, :remote, :public, :custom_boundaries, :explore] do
    feed_ids = Bonfire.Social.Feeds.named_feed_ids(feed_name)
    # primary singular id for display/back-compat: the concept's own legacy id where it has one
    feed_id = Bonfire.Social.Feeds.named_feed_id(feed_name) || List.first(feed_ids)

    Keyword.merge(
      [
        feed_name: feed_name,
        feed_id: feed_id,
        feed_ids: feed_ids,
        feed_component_id: component_id(feed_ids, assigns(socket)),
        feed_count: nil
      ],
      feed_default_assigns_from_preset(feed_name, socket)
    )
  end

  def feed_default_assigns(feed_name, socket) when is_nil(feed_name) or feed_name == :default do
    FeedLoader.feed_name_or_default(:default, socket)
    |> feed_default_assigns(socket)
  end

  def feed_default_assigns(feed_name, socket) when is_atom(feed_name) and not is_nil(feed_name) do
    feed_id =
      Bonfire.Social.Feeds.user_named_or_feed_id(
        feed_name,
        debug(e(assigns(socket), :subject_user, nil) || current_user(socket), "agent")
      )
      |> debug(inspect(feed_name))

    Keyword.merge(
      [
        feed_name: feed_name,
        feed_id: feed_id,
        selected_tab: feed_name,
        feed_component_id: component_id(feed_id, assigns(socket)),
        feed_count: nil
      ],
      feed_default_assigns_from_preset(feed_name, socket)
    )
  end

  # def feed_default_assigns(feed_name, socket) when is_atom(feed_name) do
  #   Keyword.merge(
  #     [
  #       feed_name: feed_name,
  #       feed_id: feed_name,
  #       selected_tab: feed_name,
  #       feed_component_id: component_id(feed_name, assigns(socket)),
  #       feed_count: nil
  #       # feed: nil,
  #       # page_info: nil
  #     ],
  #     feed_default_assigns_from_preset(feed_name, socket)
  #   )
  # end

  def feed_default_assigns({feed_name, filters_or_custom_query_or_feed_id_or_ids}, socket)
      when is_atom(feed_name) do
    default_assigns = feed_default_assigns(feed_name, socket)

    # Get preset exclusions from default assigns
    preset_filters = Keyword.get(default_assigns, :feed_filters, %{})

    # Merge provided filters with preset filters, preserving preset exclusions
    merged_filters =
      case filters_or_custom_query_or_feed_id_or_ids do
        %{} = filters -> Map.merge(preset_filters, filters)
        _ -> filters_or_custom_query_or_feed_id_or_ids
      end

    assigns =
      default_assigns
      |> Keyword.merge(
        # feed_name: feed_name,
        # feed_id: feed_name,
        selected_tab: feed_name,
        feed_filters: merged_filters
        # feed_component_id: component_id(feed_name, assigns(socket)),
        # feed: nil,
        # page_info: nil
      )

    assigns
    |> Keyword.merge(
      prepare_time_limit(assigns, e(filters_or_custom_query_or_feed_id_or_ids, :time_limit, nil))
    )
  end

  def feed_default_assigns({feed_name, filters_or_custom_query_or_feed_id_or_ids}, socket)
      when is_binary(feed_name) do
    preset_assigns = feed_default_assigns_from_preset(feed_name, socket)

    # Get preset exclusions from preset assigns
    preset_filters = Keyword.get(preset_assigns, :feed_filters, %{})

    # Merge provided filters with preset filters, preserving preset exclusions
    merged_filters =
      case filters_or_custom_query_or_feed_id_or_ids do
        %{} = filters -> Map.merge(preset_filters, filters)
        _ -> filters_or_custom_query_or_feed_id_or_ids
      end

    # Provide fallback page_title if preset doesn't have one
    preset_assigns_with_fallback =
      if Keyword.has_key?(preset_assigns, :page_title) do
        preset_assigns
      else
        Keyword.put(preset_assigns, :page_title, String.capitalize(feed_name))
      end

    assigns =
      Keyword.merge(
        [
          feed_name: feed_name,
          selected_tab: feed_name,
          feed_id: feed_name,
          feed_filters: merged_filters,
          feed_component_id: component_id(feed_name, assigns(socket)),
          feed_count: nil
          # feed: nil,
          # page_info: nil
        ],
        preset_assigns_with_fallback
      )

    assigns
    |> Keyword.merge(
      prepare_time_limit(assigns, e(filters_or_custom_query_or_feed_id_or_ids, :time_limit, nil))
    )
  end

  def feed_default_assigns(other, socket) do
    debug(other)

    [
      feed_component_id: component_id(other, assigns(socket)),
      feed_count: nil
      # feed: nil,
      # page_info: nil
    ]
  end

  def feed_default_assigns_from_preset(feed_name, opts) do
    case feed_preset_and_default_assigns(feed_name, opts) do
      {:ok, _preset, assigns} -> assigns
      _ -> []
    end
  end

  @doc "Like `feed_default_assigns_from_preset/2` but also returns the (permitted) preset itself, for callers that need its filters or opts."
  def feed_preset_and_default_assigns(feed_name, opts) do
    # TODO: optimise by avoiding loading the preset twice (here and in prepare_filters_assigns_preloads_posloads)
    with {:ok, %{filters: filters} = preset} <-
           Bonfire.Social.Feeds.feed_preset_if_permitted(feed_name, opts) do
      assigns = e(preset, :assigns, []) |> List.wrap()

      # Include preset exclusions in feed_filters so child components don't need to re-fetch
      preset_exclusions = %{
        preset_excludes_activity_types: e(filters, :exclude_activity_types, []) |> List.wrap(),
        preset_excludes_object_types: e(filters, :exclude_object_types, []) |> List.wrap(),
        preset_excludes_media_types: e(filters, :exclude_media_types, []) |> List.wrap()
      }

      # Merge preset exclusions into feed_filters
      existing_filters = e(assigns, :feed_filters, %{})
      updated_filters = Map.merge(existing_filters, preset_exclusions)

      {:ok, preset,
       assigns
       |> Keyword.put(:feed_filters, updated_filters)
       |> maybe_put_new(:page_title, e(preset, :name, nil))}
    else
      {:ok, _} ->
        # debug("No preset found with assigns")
        {:ok, nil, []}

      other ->
        warn(other, "Could not find feed preset")
        other
    end
  end

  defp maybe_put_new(list, _key, nil), do: list
  defp maybe_put_new(list, key, value), do: Keyword.put_new(list, key, value)

  defp maybe_surface_enable_marker(opts, assigns) when is_list(assigns) do
    if Keyword.has_key?(assigns, :enable_marker),
      do: Keyword.put(opts, :enable_marker, assigns[:enable_marker]),
      else: opts
  end

  defp maybe_surface_enable_marker(opts, _assigns), do: opts

  defp component_id(_feed_id_or_tuple, %{feed_component_id: feed_component_id} = _assigns)
       when not is_nil(feed_component_id),
       do: feed_component_id

  defp component_id(feed_id_or_tuple, _assigns),
    do:
      ComponentID.new(Bonfire.UI.Social.FeedLive, feed_id_or_tuple |> feed_id_only())
      #  "feed_#{feed_id_or_tuple |> feed_id_only() || "unknown"}"
      |> debug("the_feed_component_id")

  # @decorate time()
  defp feed_assigns_maybe_async_load(
         feed_name_id_or_tuple,
         assigns,
         socket,
         # \\ false
         reset_stream
       )

  # defp feed_assigns_maybe_async_load(feed_name, assigns, %{assigns: %{loading: false}} = socket, reset_stream) do
  #   debug("Skip loading feed...")
  #   []
  # end
  defp feed_assigns_maybe_async_load(
         feed_name_id_or_tuple,
         assigns,
         %Phoenix.LiveView.Socket{} = socket,
         reset_stream
       ) do
    # a feed component opted out of reading positions overrides its preset's `enable_marker`
    assigns =
      if assigns(socket)[:disable_marker] == true,
        do: Keyword.put(assigns, :enable_marker, false),
        else: assigns

    base_opts =
      to_options(socket)
      |> maybe_surface_enable_marker(assigns)
      # the runtime filters this load worked out, which the socket doesn't hold yet
      |> then(fn opts ->
        if assigns[:runtime_filters],
          do: Keyword.put(opts, :runtime_filters, assigns[:runtime_filters]),
          else: opts
      end)

    # |> debug("ooopts")
    user_connected = user_socket_connected?(socket)
    # |> debug("user_connected?")

    # FIXME: should not depend on env
    if (user_connected || (current_user_id(base_opts) && !force_static?(base_opts))) &&
         Config.env() != :test do
      debug("socket connected or logged in (and not in test env)")

      # Check for a reading position cursor before spawning async
      # (must run in the parent process where Process dict is available)
      {opts, saved_cursor} =
        maybe_apply_reading_position(feed_name_id_or_tuple, base_opts, reset_stream)

      # nil unless this mount is a reconnect: then the page is loaded here, into the join
      rejoin_page =
        if user_connected,
          do:
            rejoin_page(
              feed_name_id_or_tuple,
              assigns,
              opts,
              saved_cursor,
              base_opts,
              reset_stream
            )

      if user_connected and is_nil(rejoin_page) do
        debug("load feed async")
        pid = self()

        apply_task(
          :start_async,
          fn ->
            try do
              debug(feed_name_id_or_tuple, "Query activities asynchronously")

              with {entries, new_assigns} when is_list(new_assigns) <-
                     feed_assigns(feed_name_id_or_tuple, opts) do
                {entries, new_assigns} =
                  maybe_restore_reading_position(
                    feed_name_id_or_tuple,
                    entries,
                    new_assigns,
                    saved_cursor,
                    base_opts
                  )

                send_feed_updates(
                  pid,
                  assigns[:feed_component_id] || assigns[:feed_id] || :feeds,
                  {entries,
                   Keyword.merge(new_assigns,
                     loaded_async: true,
                     reset_stream: reset_stream,
                     loading: false,
                     reloading: false,
                     # echo the load ref so FeedLive can drop superseded (stale) results
                     feed_load_ref: assigns[:feed_load_ref]
                   )},
                  Bonfire.UI.Social.FeedLive
                )
              else
                {:error, e} ->
                  err(e, "error returned by feed_assigns")
                  assign_error(socket, Bonfire.Common.Errors.error_msg(e) || e, pid)

                e ->
                  err(
                    e,
                    "There was an error when trying to load the feed. Received invalid response from feed_assigns"
                  )

                  assign_error(
                    socket,
                    "There was an error when trying to load the feed (case 1)",
                    pid
                  )
              end
            rescue
              e in RuntimeError ->
                error(
                  e,
                  "There was an error when trying to load the feed. Runtime error raised by feed_assigns"
                )

                warn(__STACKTRACE__, "Stacktrace")

                assign_error(
                  socket,
                  e(e, :message, nil) ||
                    "There was an error when trying to load the feed (case 2)",
                  pid
                )

              e ->
                error(
                  e,
                  "There was an error when trying to load the feed. Error raised by feed_assigns"
                )

                warn(__STACKTRACE__, "Stacktrace")

                assign_error(
                  socket,
                  "There was an error when trying to load the feed (case 3)",
                  pid
                )
            end
          end,
          socket: socket,
          id: feed_name_id_or_tuple
        )

        # end of async
      else
        debug("no async load: the page was loaded for a rejoin, or the socket is not connected")
      end

      rejoin_page || assigns
    else
      debug("socket not connected or not logged in, load feed synchronously")

      feed_assigns_non_live(
        feed_id_only(feed_name_id_or_tuple),
        assigns,
        Map.merge(
          e(assigns, :feed_filters, nil) || e(assigns(socket), :feed_filters, %{}),
          feed_filters_only(feed_name_id_or_tuple)
        ),
        base_opts
      )
    end
  end

  defp feed_assigns_maybe_async_load(
         feed_name_id_or_tuple,
         assigns,
         socket,
         _reset_stream
       ) do
    # non-Socket connection
    feed_assigns_non_live(
      feed_id_only(feed_name_id_or_tuple),
      assigns,
      Map.merge(
        e(assigns, :feed_filters, nil) || e(assigns(socket), :feed_filters, %{}),
        feed_filters_only(feed_name_id_or_tuple)
      ),
      if(assigns[:runtime_filters],
        do: Keyword.put(to_options(socket), :runtime_filters, assigns[:runtime_filters]),
        else: socket
      )
    )
  end

  # LiveView clears streamed entries on every join, a rejoin included (phoenix_live_view dom_patch.ts), so after a reconnect the feed is loaded synchronously into the join instead of arriving after an empty page. nil: load as usual.
  defp rejoin_page(feed_name_id_or_tuple, assigns, opts, saved_cursor, base_opts, reset_stream) do
    feed_atom = feed_name_atom(feed_name_id_or_tuple)

    if reset_stream != true and is_nil(base_opts[:paginate]) and
         feed_rejoined?(base_opts, feed_atom) do
      debug(saved_cursor, "rejoin: loading the reader's page in the mount")

      case feed_assigns(feed_name_id_or_tuple, opts) do
        {entries, new_assigns} when is_list(entries) and is_list(new_assigns) ->
          {entries, new_assigns} =
            maybe_restore_reading_position(
              feed_name_id_or_tuple,
              entries,
              new_assigns,
              saved_cursor,
              base_opts
            )

          {entries, Keyword.merge(assigns, new_assigns)}

        other ->
          error(other, "Could not load the reader's page on a rejoin, loading the feed async")
          nil
      end
    end
  end

  # Scoped by feed name: the rejoin flags stay in the context for the LiveView's life, and other feeds it loads later must load as usual.
  defp feed_rejoined?(opts, feed_atom) when is_atom(feed_atom) and not is_nil(feed_atom) do
    socket_rejoined?(opts) and
      to_string(feed_atom) in (e(opts, :client_feeds_rejoined, nil) ||
                                 e(opts, :__context__, :client_feeds_rejoined, nil) || [])
  end

  defp feed_rejoined?(_opts, _feed_atom), do: false

  defp socket_rejoined?(opts),
    do: e(opts, :socket_rejoined?, nil) || e(opts, :__context__, :socket_rejoined?, nil) || false

  def feed_assigns_non_live(feed_id, assigns, feed_filters, socket_or_opts) do
    opts = to_options(socket_or_opts)

    case debug(opts ++ [cache: e(opts, :cache_strategy, nil) == :guest_cache])
         |> feed_assigns({feed_id, feed_filters}, ...) do
      {:error, e} ->
        {:error, e}

      {entries, feed_assigns} when is_list(feed_assigns) ->
        {entries, Keyword.merge(assigns, feed_assigns)}

      e ->
        e
    end
  end

  def force_static?(opts) do
    e(opts, :force_static, nil) || e(opts, :__context__, :force_static, nil) ||
      e(opts, :assigns, :__context__, :force_static, nil)
  end

  @doc """
  Checks whether the saved reading-position marker is still present among the restored entries.

  ## Examples

      iex> Bonfire.Social.Feeds.LiveHandler.restored_marker_present?([%{id: "marker"}, %{id: "old"}], "marker")
      true

      iex> Bonfire.Social.Feeds.LiveHandler.restored_marker_present?([%{id: "old"}], "missing")
      false
  """
  @spec restored_marker_present?(list(), String.t()) :: boolean()
  def restored_marker_present?(entries, saved_cursor)
      when is_list(entries) and is_binary(saved_cursor) do
    Enum.any?(entries, &(feed_entry_cursor(&1) == saved_cursor))
  end

  @doc false
  def maybe_restore_reading_position(
        _feed_name_id_or_tuple,
        entries,
        new_assigns,
        nil,
        _base_opts
      ) do
    {entries,
     Keyword.merge(new_assigns,
       resumed_from_marker: nil,
       newer_page_info: nil,
       invalid_reading_position: nil
     )}
  end

  def maybe_restore_reading_position(
        feed_name_id_or_tuple,
        entries,
        new_assigns,
        saved_cursor,
        base_opts
      )
      when is_binary(saved_cursor) do
    if restored_marker_present?(entries, saved_cursor) do
      {entries,
       Keyword.merge(new_assigns,
         resumed_from_marker: saved_cursor,
         # Avoid blocking first paint on a second permission-heavy feed query.
         newer_page_info: %{start_cursor: saved_cursor},
         invalid_reading_position: nil
       )}
    else
      feed_name = feed_name_atom(feed_name_id_or_tuple)
      Bonfire.Social.Markers.clear_reading_position(current_user(base_opts), feed_name)
      load_feed_from_top(feed_name_id_or_tuple, entries, new_assigns, base_opts, feed_name)
    end
  end

  defp load_feed_from_top(
         feed_name_id_or_tuple,
         _resumed_entries,
         resumed_assigns,
         base_opts,
         invalid_feed_name
       ) do
    case feed_assigns(feed_name_id_or_tuple, base_opts) do
      {entries, new_assigns} when is_list(entries) and is_list(new_assigns) ->
        {entries,
         Keyword.merge(new_assigns,
           resumed_from_marker: nil,
           newer_page_info: nil,
           invalid_reading_position: if(invalid_feed_name, do: to_string(invalid_feed_name))
         )}

      other ->
        error(other, "Could not reload an unrestorable feed from the top")

        {[],
         Keyword.merge(resumed_assigns,
           resumed_from_marker: nil,
           newer_page_info: nil,
           invalid_reading_position: if(invalid_feed_name, do: to_string(invalid_feed_name))
         )}
    end
  end

  defp feed_entry_cursor(entry) do
    id(entry) || e(entry, :activity, :id, nil) || e(entry, :object, :id, nil) ||
      e(entry, :edge, :id, nil)
  end

  # Client-pushed cursors are untrusted. Cheap assign checks run before the
  # settings lookup, since this gate fires on every scroll-pause.
  defp reading_position_update_allowed?(socket, feed_name, cursor)
       when is_binary(feed_name) and is_binary(cursor) do
    current_user_id(socket) &&
      assigns(socket)[:enable_marker] == true &&
      to_string(assigns(socket)[:feed_name]) == feed_name &&
      chronological_desc_feed?(assigns(socket)[:feed_filters]) &&
      Bonfire.Common.Types.is_ulid?(cursor)
  end

  defp reading_position_update_allowed?(_socket, _feed_name, _cursor), do: false

  defp reading_position_clear_allowed?(socket, feed_name) when is_binary(feed_name) do
    current_user_id(socket) &&
      assigns(socket)[:enable_marker] == true &&
      to_string(assigns(socket)[:feed_name]) == feed_name &&
      chronological_desc_feed?(assigns(socket)[:feed_filters]) &&
      is_nil(Bonfire.UI.Common.LoadMoreLive.start_cursor(assigns(socket)[:newer_page_info]))
  end

  defp reading_position_clear_allowed?(_socket, _feed_name), do: false

  @doc """
  Forgets a feed's saved reading position: the stored marker, and the assigns that drive
  resuming from it.

  Callers own the policy of *when* that is allowed, because the gates legitimately differ: the
  browser only reports a cleared position once nothing newer remains above it, whereas an
  explicit jump to the top clears precisely because newer activities do remain.
  """
  def clear_reading_position(socket, feed_name) do
    Bonfire.Social.Markers.clear_reading_position(current_user(socket), feed_name)

    assign_generic(socket, resumed_from_marker: nil, newer_page_info: nil)
  end

  defp chronological_desc_feed?(filters) do
    sort_by = e(filters, :sort_by, nil)
    sort_order = e(filters, :sort_order, nil)

    sort_by in [nil, :date_created, "date_created"] and sort_order in [nil, :desc, "desc"]
  end

  # Asks the AP lib to `fetch_fun` (`:fetch_thread` or `:fetch_replies`) for the object's pointer. Only when that fails (eg. the AP lib's row of a remote object was pruned, so it cannot map the pointer to an AP id) is the AP id looked up on Bonfire's side (the `Peered` canonical URI), the object fetched again from it, and that used instead, so a held object costs no extra query. If no AP id is found, the first error is returned.
  defp fetch_with_ap_id_fallback(fetch_fun, object_or_id, opts) do
    case apply(ActivityPub.Federator.Fetcher, fetch_fun, [[pointer: object_or_id], opts]) do
      {:error, _} = first_error ->
        with id when is_binary(id) <- uid(object_or_id),
             ap_id when is_binary(ap_id) <-
               maybe_apply(Bonfire.Federate.ActivityPub.AdapterUtils, :get_object_ap_id, [
                 %{id: id}
               ]),
             {:ok, object} <- ActivityPub.Federator.Fetcher.fetch_object_from_id(ap_id, opts) do
          apply(ActivityPub.Federator.Fetcher, fetch_fun, [object, opts])
        else
          _ -> first_error
        end

      other ->
        other
    end
  end

  @doc """
  Applies a saved reading position to feed options when resuming a chronological feed.

  Client-provided cursors are treated as untrusted and are only used when they
  are valid Bonfire IDs. Server-side markers remain the fallback.
  """
  @spec maybe_apply_reading_position(term(), Keyword.t(), boolean()) ::
          {Keyword.t(), binary() | nil}
  def maybe_apply_reading_position(feed_name_id_or_tuple, opts, reset_stream) do
    feed_atom = feed_name_atom(feed_name_id_or_tuple)

    cond do
      # cheap guards first: pagination/reset events shouldn't pay any settings lookup
      reset_stream == true or opts[:paginate] != nil ->
        {opts, nil}

      # after a reconnect, resume from the post on screen; it comes from this same view, so custom filters don't matter
      is_binary(rejoin_resume_cursor(opts, feed_atom)) and
          resumable_by_id?(
            Map.merge(
              e(opts, :feed_filters, nil) || %{},
              feed_filters_only(feed_name_id_or_tuple)
            ),
            feed_atom,
            opts
          ) ->
        rejoin_cursor = rejoin_resume_cursor(opts, feed_atom)
        debug(rejoin_cursor, "reading_pos: resuming :#{feed_atom} after a reconnect")
        {resume_from_cursor(opts, rejoin_cursor), rejoin_cursor}

      # Only explicitly-enabled presets resume; notifications, profile feeds, and
      # arbitrary component feeds always start at the top.
      opts[:enable_marker] != true ->
        {opts, nil}

      is_atom(feed_atom) and not is_nil(feed_atom) ->
        feed_name = to_string(feed_atom)
        user = current_user(opts)

        # Saved cursors live in the chronological keyset space, so resume is
        # gated on the same chronological-desc check as saving.
        filters =
          Map.merge(
            e(opts, :feed_filters, nil) || %{},
            feed_filters_only(feed_name_id_or_tuple)
          )

        cursor =
          if resumable_by_id?(filters, feed_atom, opts) and
               not custom_filters_active?(filters, feed_atom, opts) do
            client_reading_position(opts, feed_name) ||
              if(user,
                do: Bonfire.Social.Markers.get_resumable_reading_position(user, feed_name)
              )
          end

        if is_binary(cursor) and cursor != "" do
          debug(cursor, "reading_pos: restoring for :#{feed_atom}")

          {resume_from_cursor(opts, cursor), cursor}
        else
          {opts, nil}
        end

      true ->
        {opts, nil}
    end
  end

  # Whether a post's id is a full cursor: feeds ordered by each thread's latest activity also need that activity's id, which the browser doesn't have.
  defp resumable_by_id?(filters, feed_atom, opts) do
    # not `FeedLive.thread_grouped?/3`, which raises for a profile's feed (its `:by` is only in `filters`)
    preset_filters = preset_canonical_filters(feed_atom, opts)

    [sort_by, sort_order, grouped?] =
      Enum.map(
        [:sort_by, :sort_order, :dedup_by_thread],
        &e(filters, &1, e(preset_filters, &1, nil))
      )

    chronological_desc_feed?(%{sort_by: sort_by, sort_order: sort_order}) and
      not (grouped? == true and is_nil(sort_by))
  end

  # one page starting at the cursor itself, whatever its age
  defp resume_from_cursor(opts, cursor) do
    opts
    |> Keyword.put(:paginate, after: cursor, cursor_inclusive: true)
    |> Keyword.put(:time_limit, 0)
  end

  # the post on screen that the page sends with a reconnect (`LivePlugs.Helpers`)
  defp rejoin_resume_cursor(opts, feed_atom) when is_atom(feed_atom) and not is_nil(feed_atom) do
    if socket_rejoined?(opts),
      do: client_cursor(opts, :client_feed_resume, to_string(feed_atom))
  end

  defp rejoin_resume_cursor(_opts, _feed_atom), do: nil

  # Saved reading positions are recorded against a feed's default view; when the current
  # filters deviate from the feed preset's own (custom feed filters via URL or the
  # customize-feed widget), resuming would jump into the wrong keyset (and force
  # time_limit 0, overriding e.g. a "recent only" filter) — so don't resume then.
  @resume_significant_filter_keys [
    :activity_types,
    :exclude_activity_types,
    :object_types,
    :exclude_object_types,
    :media_types,
    :exclude_media_types,
    :origin,
    :time_limit,
    :subjects,
    :exclude_subjects,
    :subject_types,
    :exclude_subject_types,
    :subject_circles,
    :creators,
    :tags
  ]

  @doc """
  Best-effort check of a live-pushed (PubSub) activity against the feed's current filters,
  so filtered feeds (e.g. the customize-feed widget's Focus preset) don't get unrelated
  activities inserted at the top. Verb and subject dimensions are verified in memory;
  object types are verified when they resolve to tables; dimensions that would need a
  query (media types, circles, origin, tags...) are treated conservatively — but only
  when they DEVIATE from the feed preset's own canonical filters: a preset-set value
  (like the Local feed's `origin: :local`) is intrinsic to what gets published into that
  feed in the first place, so it must not block its live updates.
  """
  def live_activity_matches_filters?(activity, filters, opts \\ [])

  def live_activity_matches_filters?(_activity, filters, _opts) when filters in [nil, %{}, []],
    do: true

  def live_activity_matches_filters?(activity, filters, opts) do
    verb_id =
      e(activity, :verb_id, nil) || e(activity, :verb, :id, nil) ||
        e(activity, :activity, :verb_id, nil) || e(activity, :activity, :verb, :id, nil)

    passes_verb_exclude? =
      case Bonfire.Boundaries.Verbs.ids(List.wrap(e(filters, :exclude_activity_types, nil) || [])) do
        [] -> true
        # unknown verb + active exclusions -> be conservative and skip
        exclude_verb_ids -> is_binary(verb_id) and verb_id not in exclude_verb_ids
      end

    passes_verb_include? =
      case List.wrap(e(filters, :activity_types, nil) || []) do
        [] -> true
        types -> is_binary(verb_id) and verb_id in Bonfire.Boundaries.Verbs.ids(types)
      end

    passes_object_types? =
      case List.wrap(e(filters, :object_types, nil) || []) do
        [] ->
          true

        types ->
          case Bonfire.Social.Objects.partition_table_types(types) do
            {table_ids, [], _} when is_list(table_ids) and table_ids != [] ->
              object_table_id =
                Types.table_type(
                  e(activity, :object, nil) || e(activity, :activity, :object, nil)
                )

              is_binary(object_table_id) and object_table_id in table_ids

            _ ->
              # includes JSON/AP types we can't verify in memory
              false
          end
      end

    subject_id =
      e(activity, :subject, :id, nil) || e(activity, :activity, :subject, :id, nil) ||
        e(activity, :subject_id, nil)

    passes_subject_exclude? =
      case List.wrap(e(filters, :exclude_subjects, nil) || []) do
        [] ->
          true

        excluded ->
          is_nil(subject_id) or to_string(subject_id) not in Enum.map(excluded, &to_string/1)
      end

    # `:subjects` IS verifiable in memory (the activity carries its subject), so check it here rather than treating it as an unverifiable deviation below, otherwise a profile feed (which filters by its owner via `subjects: [owner_id]`) would skip EVERY live insert, even the owner's own activity.
    passes_subjects? =
      case List.wrap(e(filters, :subjects, nil) || []) do
        [] ->
          true

        subjects ->
          is_binary(subject_id) and subject_id in Enums.ids(subjects)
      end

    preset_filters = preset_canonical_filters(e(filters, :feed_name, nil), opts)

    # dimensions we can't verify in memory: skip live inserts only when they deviate from
    # the feed preset's own filters (deviation = the user customized them)
    unverifiable_deviates? =
      Enum.any?(
        [
          :exclude_object_types,
          :media_types,
          :exclude_media_types,
          :origin,
          :subject_types,
          :exclude_subject_types,
          :subject_circles,
          :exclude_subject_circles,
          :creators,
          :exclude_creators,
          :tags
        ],
        fn key ->
          not filter_value_matches?(e(filters, key, nil), e(preset_filters, key, nil))
        end
      )

    passes_verb_exclude? and passes_verb_include? and passes_object_types? and
      passes_subject_exclude? and passes_subjects? and not unverifiable_deviates?
  end

  defp custom_filters_active?(filters, feed_atom, opts) do
    preset_filters = preset_canonical_filters(feed_atom, opts)

    Enum.any?(@resume_significant_filter_keys, fn key ->
      # a key ABSENT (nil) from the current filters inherits the preset's value when the
      # query is built, so only a key that is explicitly set to something else counts as
      # a deviation (comparing absent vs preset would flag every preset feed as custom,
      # killing marker-resume on exactly the feeds it exists for)
      case e(filters, key, nil) do
        nil -> false
        value -> not filter_value_matches?(value, e(preset_filters, key, nil))
      end
    end)
  end

  @doc "The canonical filters a feed preset defines (empty map when there is no such permitted preset)."
  def preset_canonical_filters(feed_name, opts) do
    case Bonfire.Social.Feeds.feed_preset_if_permitted(feed_name, opts) do
      {:ok, %{filters: preset_filters}} -> preset_filters
      _ -> %{}
    end
  end

  @doc """
  The filter updates for switching one of the feed preferences' content switches (`WidgetCustomizeFeedLive.override_rows/2`): `key` is `"replies"`, `"boosts"` or `"group_activity"`, `on?` the new state. Empty when the switch already is in that state, or the key is unknown.

      iex> Bonfire.Social.Feeds.LiveHandler.override_filters("boosts", false, %{})
      %{exclude_activity_types: [:boost], activity_types: []}

      iex> Bonfire.Social.Feeds.LiveHandler.override_filters("boosts", true, %{})
      %{}

      iex> Bonfire.Social.Feeds.LiveHandler.override_filters("boosts", true, %{exclude_activity_types: [:boost, :reply]})
      %{exclude_activity_types: [:reply]}

      iex> Bonfire.Social.Feeds.LiveHandler.override_filters("unknown", false, %{})
      %{}
  """
  def override_filters("replies", on?, filters) do
    if on? == Bonfire.UI.Social.FeedExtraControlsLive.replies_excluded?(filters),
      do: toggle_exclude_activity_type(%{}, filters, :reply, not on?),
      else: %{}
  end

  def override_filters("boosts", on?, filters) do
    if on? == Bonfire.UI.Social.FeedExtraControlsLive.boosts_excluded?(filters),
      do: toggle_exclude_activity_type(%{}, filters, :boost, not on?),
      else: %{}
  end

  def override_filters("group_activity", on?, filters) do
    if on? == Bonfire.UI.Social.WidgetCustomizeFeedLive.group_activities_included?(filters),
      do: %{},
      else:
        Bonfire.UI.Social.WidgetCustomizeFeedLive.group_activities_toggle_filters(filters, on?)
  end

  def override_filters(_key, _on?, _filters), do: %{}

  defp reject_types(list, types) do
    types = Enum.map(List.wrap(types), &to_string/1)
    Enum.reject(list, &(to_string(&1) in types))
  end

  # Adds/removes one activity type in exclude_activity_types (and drops it from the
  # include list when hiding), composing with values another toggle already put in attrs
  # in the same event. Rejects before appending so a pre-existing string "reply"/"boost"
  # doesn't duplicate the atom.
  defp toggle_exclude_activity_type(attrs, filters, type, hide?) do
    exclude =
      Map.get(attrs, :exclude_activity_types) ||
        List.wrap(e(filters, :exclude_activity_types, []) || [])

    if hide? do
      include =
        Map.get(attrs, :activity_types) || List.wrap(e(filters, :activity_types, []) || [])

      attrs
      |> Map.put(:exclude_activity_types, reject_types(exclude, [type]) ++ [type])
      |> Map.put(:activity_types, reject_types(include, [type]))
    else
      Map.put(attrs, :exclude_activity_types, reject_types(exclude, [type]))
    end
  end

  @doc "Compares two filter values ignoring atom-vs-string, list order, and the empty representations (nil/false/0/[]). A struct or map (eg. the reader's user, which a preset's `parameterized` filters put in `subjects`) compares by its id."
  def filter_value_matches?(a, b), do: normalize_filter_value(a) == normalize_filter_value(b)

  defp normalize_filter_value(value) do
    case value do
      empty when empty in [nil, false, 0, []] -> []
      # list when is_list(list) -> list |> Enum.map(&to_string/1) |> Enum.sort()
      # other -> [to_string(other)]
      # replaced: `to_string` raises on a struct, eg. a parameterized `subjects: [%User{}]`
      list when is_list(list) -> list |> Enum.map(&normalize_filter_item/1) |> Enum.sort()
      other -> [normalize_filter_item(other)]
    end
  end

  defp normalize_filter_item(item) when is_map(item),
    do: to_string(Enums.id(item) || inspect(item))

  defp normalize_filter_item(item), do: to_string(item)

  defp client_reading_position(opts, feed_name),
    do: client_cursor(opts, :client_reading_positions, feed_name)

  # a cursor from one of the client's connect-param maps; untrusted, so ULIDs only
  defp client_cursor(opts, key, feed_name) when is_binary(feed_name) do
    positions = e(opts, key, nil) || e(opts, :__context__, key, nil)

    with %{} <- positions,
         cursor when is_binary(cursor) <-
           Map.get(positions, feed_name),
         true <- Bonfire.Common.Types.is_ulid?(cursor) do
      cursor
    else
      _ -> nil
    end
  end

  defp client_cursor(_opts, _key, _feed_name), do: nil

  defp feed_name_atom({name, _}) when is_atom(name), do: name
  defp feed_name_atom(name) when is_atom(name), do: name
  defp feed_name_atom(_), do: nil

  defp feed_id_only({feed_id, _feed_ids}), do: feed_id
  defp feed_id_only(feed_id), do: feed_id

  defp feed_filters_only({_feed_id, %{} = filters}), do: filters
  defp feed_filters_only(_), do: %{}

  @decorate time()
  defp feed_assigns(feed, opts)

  # defp feed_assigns({:flags, _filters}, opts) do
  #   # NOTE: we don't support extra filter on likes for now
  #   feed_assigns(:flags, opts)
  # end

  # defp feed_assigns({:curated, _filters}, opts) do
  #   # NOTE: we don't support extra filter on likes for now
  #   feed_assigns(:curated, opts)
  # end

  # defp feed_assigns({:likes, _filters}, opts) do
  #   # NOTE: we don't support extra filter on likes for now
  #   feed_assigns(:likes, opts)
  # end

  defp feed_assigns({:my, feed_id_or_ids}, opts) when is_list(feed_id_or_ids) do
    if Keyword.keyword?(feed_id_or_ids) do
      debug("looks like filters passed as a keyword list")
      feed_assigns({:my, Map.new(feed_id_or_ids)}, opts)
    else
      # My Feed
      debug("A. Starting feed_assigns for my feed")

      with {feed_filters, assigns, preloads, postloads} <-
             prepare_filters_assigns_preloads_posloads(
               :my,
               opts
             ),
           opts = opts ++ [preload: preloads],
           %{} = feed <-
             feed_id_or_ids
             |> debug("feed_id_or_ids")
             |> FeedLoader.my_feed(opts, ...) do
        merge_feed_assigns(
          feed,
          Keyword.merge(assigns,
            activity_preloads: {preloads, postloads},
            feed_filters: feed_filters
          ),
          e(opts, :page_info, nil)
        )
      end
    end
  end

  # defp feed_assigns("profile_" <> tab_and_user_or_other_id, opts) do
  #   [tab, user_or_other_id] =
  #     String.split(tab_and_user_or_other_id, "_", parts: 2)
  #     |> debug("tab and user_or_other_id")

  #   # FIXME socket/opts mismatch
  #   load_user_feed_assigns(tab, user_or_other_id, [], %{assigns: opts})
  #   # |> debug()
  # end

  # defp feed_assigns({"profile_" <> tab_and_user_or_other_id, other}, opts) do
  #   debug(other, "load user/other timeline: #{tab_and_user_or_other_id}")

  #   [tab, user_or_other_id] =
  #     String.split(tab_and_user_or_other_id, "_", parts: 2)
  #     |> debug("tab and user_or_other_id")

  #   # FIXME socket/opts mismatch
  #   load_user_feed_assigns(tab, user_or_other_id, other, %{assigns: opts})
  #   # |> debug()
  # end

  defp feed_assigns({{feed_id, nil}, %{} = feed_filters}, opts) when feed_filters != %{} do
    feed_assigns({feed_id, feed_filters}, opts)
  end

  defp feed_assigns({feed_name_or_id, %{} = feed_filters}, opts) when feed_filters != %{} do
    with {feed_filters, assigns, preloads, postloads} <-
           prepare_filters_assigns_preloads_posloads(
             Map.put(feed_filters, :feed_name, feed_name_or_id),
             opts
           ),
         opts = opts ++ [preload: preloads],
         %{} = feed <- FeedLoader.feed(feed_name_or_id, feed_filters, opts) do
      merge_feed_assigns(
        feed,
        Keyword.merge(assigns,
          activity_preloads: {preloads, postloads},
          feed_filters: feed_filters
        ),
        e(opts, :page_info, nil)
      )
    end
  end

  defp feed_assigns(feed_id, opts) when is_binary(feed_id) do
    feed_filters = e(opts, :feed_filters, %{})

    with {feed_filters, assigns, preloads, postloads} <-
           prepare_filters_assigns_preloads_posloads(
             Map.put(feed_filters, :feed_name, feed_id),
             opts
           ),
         opts = opts ++ [preload: preloads],
         %{} = feed <-
           feed_id
           |> debug("feed_id")
           |> FeedLoader.feed(..., feed_filters, opts) do
      merge_feed_assigns(
        feed,
        Keyword.merge(assigns,
          activity_preloads: {preloads, postloads},
          feed_filters: feed_filters
        ),
        e(opts, :page_info, nil)
      )
    end
  end

  # defp feed_assigns(:flags = _feed_id, opts) do
  #   current_user_required!(opts)

  #   opts =
  #     opts ++
  #       [
  #         paginate?: true,
  #         include_flags: :mediate
  #         # preload: preloads
  #       ]

  #   with %{} = feed <-
  #          Bonfire.Social.Flags.list_preloaded(opts) do
  #     merge_feed_assigns(
  #       feed,
  #       [loading: false],
  #       e(opts, :page_info, nil)
  #     )
  #   end
  # end

  defp feed_assigns(:curated = _feed_id, opts) do
    opts =
      opts ++
        [
          object_types: [],
          paginate?: true
          # preload: preloads
        ]

    # opts = paginate_opts(%{}, socket, opts)

    with %{} = feed <-
           Bonfire.Social.Pins.list_instance_pins(opts) do
      merge_feed_assigns(
        feed,
        [],
        e(opts, :page_info, nil)
      )
    end
  end

  # Add pagination ->
  # defp feed_assigns(:likes = _feed_id, opts) do
  #   current_user_required!(opts)

  #   opts =
  #     opts ++
  #       [
  #         paginate?: true
  #         # preload: preloads
  #       ]

  #   # opts = paginate_opts(%{}, socket, opts)

  #   with %{} = feed <-
  #          Bonfire.Common.Utils.maybe_apply(
  #            Bonfire.Social.Likes,
  #            :list_my,
  #            [opts]
  #          ) do
  #     merge_feed_assigns(
  #       feed,
  #       [loading: false],
  #       e(opts, :page_info, nil)
  #     )
  #   end
  # end

  defp feed_assigns(%Ecto.Query{} = custom_query, opts) do
    feed_filters = e(opts, :feed_filters, %{})

    with {feed_filters, assigns, preloads, postloads} <-
           prepare_filters_assigns_preloads_posloads(
             feed_filters,
             opts
           ),
         opts = opts ++ [preload: preloads],
         %{} = feed <-
           custom_query
           |> debug("custom_query")
           |> FeedLoader.feed(feed_filters, opts) do
      merge_feed_assigns(
        feed,
        Keyword.merge(assigns,
          activity_preloads: {preloads, postloads},
          feed_filters: feed_filters
        ),
        e(opts, :page_info, nil)
      )
    end
  end

  defp feed_assigns(feed_name, opts) when is_atom(feed_name) do
    feed_id =
      case Bonfire.Social.Feeds.named_feed_id(feed_name, opts) do
        feed_id when feed_id != feed_name ->
          feed_id

        other ->
          warn(other, "unrecognised feed_name")
          nil
      end

    feed_filters = e(opts, :feed_filters, %{})

    with {feed_filters, assigns, preloads, postloads} <-
           prepare_filters_assigns_preloads_posloads(
             Map.put(feed_filters, :feed_name, feed_name),
             opts
           ),
         opts = opts ++ [preload: preloads],
         %{} = feed <-
           FeedLoader.feed(
             if(feed_id, do: {feed_name, feed_id}, else: feed_name) |> debug("fnid"),
             feed_filters,
             opts
           ) do
      merge_feed_assigns(
        feed,
        Keyword.merge(assigns,
          feed_name: feed_name,
          feed_id: feed_id,
          activity_preloads: {preloads, postloads},
          feed_filters: feed_filters
        ),
        e(opts, :page_info, nil)
      )
    end
  end

  # defp feed_assigns(feed_name, %{feed_filters: feed_filters} = opts)
  #      when not is_nil(feed_filters) and feed_filters != [] do
  #   debug(feed_filters, "use feed_filters")
  #   feed_assigns({feed_name, feed_filters}, opts)
  # end

  defp feed_assigns({feed_id, other}, opts) when is_atom(feed_id) and not is_nil(feed_id) do
    warn(other, "ignoring unrecognised param, for feed #{inspect(feed_id)}")
    feed_assigns(feed_id, opts)
  end

  defp feed_assigns({feed_id, other}, opts) do
    warn(feed_id, "unrecognised feed_id")
    warn(other, "unrecognised param")
    feed_assigns(feed_id || other, opts)
  end

  defp feed_assigns(feed_id_or_name, opts) do
    case e(opts, :feed_filters, []) do
      [] ->
        error(feed_id_or_name, "Unrecognised feed")

      feed_filters ->
        debug(feed_filters, "use feed_filters")
        feed_assigns({feed_id_or_name, feed_filters}, opts)
    end
  end

  @doc "Called by `update_many` on `ActivityLive`. The batch is grouped by `activity_preloads` through `Enums.map_grouped/3`, and each group runs once with its own cards, so each card gets the postloads its own assigns ask for (eg. a widget's and the feed's). A batch with one value runs as one group. The results come back in the order of the batch, as LiveView needs."
  @decorate time()
  def activity_update_many(assigns_sockets, opts) do
    Enums.map_grouped(
      assigns_sockets,
      &update_many_partition_key(&1, [:activity_preloads]),
      &do_activity_update_many(&1, opts)
    )
  end

  defp update_many_partition_key({assigns, _socket}, keys),
    do: Enum.map(keys, &ed(assigns, &1, nil))

  defp do_activity_update_many(assigns_sockets, opts) do
    feed_live_update_many_preload_mode = feed_live_update_many_preload_mode()

    override_live_update_many_preload_mode =
      case feed_live_update_many_preload_mode() do
        # we also want to do other preloads inline
        :async_actions -> :inline
        other -> other
      end

    # |> debug("feed_live_update_many_preload_mode")

    {first_assigns, _} = List.first(assigns_sockets)

    opts =
      Keyword.merge(opts,
        live_update_many_preload_mode: override_live_update_many_preload_mode,
        preload_status_key: :preloaded_async_activities,
        return_assigns_socket_tuple: true,
        id:
          e(first_assigns, :feed_name, nil) || e(first_assigns, :feed_id, nil) ||
            e(first_assigns, :thread_id, nil) || id(first_assigns)
      )

    {current_user, opts} =
      opts_for_update_many_async(List.first(assigns_sockets), opts)

    assigns_sockets =
      assigns_sockets
      |> Bonfire.Boundaries.LiveHandler.maybe_check_boundaries(
        Keyword.merge(opts,
          verbs: [:read],
          current_user: current_user,
          return_assigns_socket_tuple: true
        )
      ) ||
        assigns_sockets

    # each card's boundary for the viewer, one query for the page (`Queries.granted_verbs_on/2`, ~23ms for 20 on prod against the feed's 69ms): whether its body may be shown, what its buttons may do, and its menu without a query on opening
    assigns_sockets =
      Bonfire.Boundaries.LiveHandler.preload_boundaries(assigns_sockets,
        current_user: current_user
      )
      |> put_hide_content(current_user)

    non_batch_opts =
      Keyword.merge(opts,
        assigns_to_params_fn: &assigns_to_params/1,
        preload_fn: &preload_extras/3
      )

    batch_opts = [
      # boundaries are loaded above (`preload_boundaries/2`), so the buttons ask `can?/3` in memory
      # TODO: add Likes, Bookmarks, etc as in `actions_update_many`
      non_batch_opts
    ]

    case feed_live_update_many_preload_mode do
      :async_actions ->
        # |> debug("ccccccc")
        update_many_async(
          current_user,
          assigns_sockets,
          non_batch_opts
        )

      :inline ->
        # |> debug("ccccccc")
        batch_update_many_async(
          current_user,
          assigns_sockets,
          batch_opts,
          opts
        )

      :async_total ->
        # |> debug("ccccccc")
        batch_update_many_async(
          current_user,
          assigns_sockets,
          batch_opts,
          opts
        )

      _ ->
        false
    end || assigns_sockets
  end

  @doc """
  Sets `hide_content` in each card's `object_boundary`: `true` when the card's own text (body, content warning, title) matches the viewer's filtered keywords (`Bonfire.Boundaries.BlockKeywords`), so `ActivityLive` shows a placeholder instead. Each card is decided once: here when its text is loaded, else in `do_preload_extras/2` once the postloads have loaded it.

  Takes and returns `{assigns, socket}` pairs, as `Bonfire.Boundaries.LiveHandler.preload_boundaries/2` does.
  """
  def put_hide_content(assigns_sockets, current_user) do
    case Bonfire.Boundaries.BlockKeywords.block_keywords_lists(current_user: current_user) do
      nil ->
        assigns_sockets

      lists ->
        Enum.map(assigns_sockets, fn {assigns, socket} ->
          {Map.update(
             assigns,
             :object_boundary,
             nil,
             &maybe_hide_content(&1, the_object(assigns), lists)
           ), socket}
        end)
    end
  end

  # only a loaded boundary map carries the verdict (`:reject`, `:warn` or `nil`), and only once; a card whose text isn't loaded yet is left for the postloads. Its text is read once for both lists (`BlockKeywords.verdict/2`)
  defp maybe_hide_content(%{} = object_boundary, object, lists)
       when not is_map_key(object_boundary, :hide_content) do
    case e(object, :post_content, nil) do
      %{html_body: _} = post_content ->
        Map.put(
          object_boundary,
          :hide_content,
          Bonfire.Boundaries.BlockKeywords.verdict(
            [post_content.html_body, post_content.summary, post_content.name],
            lists
          )
        )

      _ ->
        object_boundary
    end
  end

  defp maybe_hide_content(object_boundary, _object, _compiled), do: object_boundary

  defp maybe_put_hide_content(assigns, _object_boundary, _activity, nil), do: assigns

  defp maybe_put_hide_content(assigns, object_boundary, activity, compiled) do
    case maybe_hide_content(object_boundary, e(activity, :object, nil), compiled) do
      ^object_boundary -> assigns
      decided -> Map.put(assigns, :object_boundary, decided)
    end
  end

  @doc "Called by `update_many` on `ActionsLive`. The batch is grouped by `showing_within` through `Enums.map_grouped/3`, and each group runs once with its own cards, so each card gets the Boosts preload when its own `showing_within` allows it. A batch with one value runs as one group. The results come back in the order of the batch, as LiveView needs."
  @decorate time()
  def actions_update_many(assigns_sockets, opts) do
    Enums.map_grouped(
      assigns_sockets,
      &update_many_partition_key(&1, [:showing_within]),
      &do_actions_update_many(&1, opts)
    )
  end

  defp do_actions_update_many(assigns_sockets, opts) do
    if feed_live_update_many_preload_mode() in [:async_actions, :inline] do
      {first_assigns, _} = List.first(assigns_sockets)

      opts =
        Keyword.merge(opts,
          return_assigns_socket_tuple: true,
          preload_status_key: :preloaded_async_actions,
          live_update_many_preload_mode:
            if(feed_live_update_many_preload_mode() == :inline,
              do: :inline,
              else: :user_async_or_skip
            ),
          id:
            e(first_assigns, :feed_name, nil) || e(first_assigns, :feed_id, nil) ||
              e(first_assigns, :thread_id, nil) || id(first_assigns)
        )

      {current_user, opts} =
        opts_for_update_many_async(List.first(assigns_sockets), opts)

      # |> debug("opts_for_update_many_async")

      # |> debug("ccccccc")
      result =
        batch_update_many_async(
          current_user,
          assigns_sockets,
          if(opts[:showing_within] != :messages,
            do: [
              # NOTE: boundary verb preloading skipped for feed performance
              Utils.maybe_apply(
                Bonfire.Social.Boosts.LiveHandler,
                :update_many_opts,
                [opts]
              )
            ],
            else: []
          ) ++
            [
              Utils.maybe_apply(
                Bonfire.Social.Likes.LiveHandler,
                :update_many_opts,
                [opts]
              ),
              if(
                module_enabled?(Bonfire.UI.Reactions.BookmarkActionLive,
                  current_user: current_user
                ),
                do:
                  Utils.maybe_apply(
                    Bonfire.Social.Bookmarks.LiveHandler,
                    :update_many_opts,
                    [opts]
                  )
              )
            ],
          opts
        ) || assigns_sockets

      # resolve the counts-visibility setting once per batch (instead of once per count badge
      # per render) and assign it synchronously so the first render already has it
      show_counts? =
        !!Bonfire.Common.Settings.get([:ui, :show_activity_counts], false,
          current_user: current_user
        )

      Enum.map(result, fn
        {assigns, socket} -> {Map.put(assigns, :show_counts, show_counts?), socket}
        socket -> Phoenix.Component.assign(socket, :show_counts, show_counts?)
      end)

      # |> debug
    else
      assigns_sockets
    end
  end

  # NOTE: no ProcessTree read — nothing sets the key as a process override (test-env
  # `Config.get` already checks the process tree), while a MISS walked the whole ancestry on
  # every feed live-update batch
  def feed_live_update_many_preload_mode,
    do:
      (Config.get(:feed_live_update_many_preload_mode, nil,
         name: l("Feed Update Preload Mode"),
         description: l("How to preload data when updating feeds (technical setting).")
       ) || :async_actions)
      |> debug()

  defp assigns_to_params(assigns) do
    activity = activity_with_object_from_assigns(assigns)
    object = e(assigns, :object, nil) || e(activity, :object, nil)

    %{
      component_id: assigns.id,
      activity: activity,
      object: object,
      object_id: id(activity) || id(object),
      object_boundary: ed(assigns, :object_boundary, nil),
      activity_preloads: ed(assigns, :activity_preloads, nil),
      showing_within: ed(assigns, :showing_within, nil),
      thread_mode: ed(assigns, :thread_mode, nil),
      object_types: ed(assigns, :object_types, nil)
    }
  end

  def activity_with_object_from_assigns(%{activity: %{object: %{id: _}} = activity} = _assigns) do
    activity
  end

  def activity_with_object_from_assigns(
        %{activity: %{} = activity, object: %{id: _} = object} = _assigns
      ) do
    debug("Activity with both an activity and object")

    Map.put(
      activity,
      :object,
      object
    )
  end

  def activity_with_object_from_assigns(%{activity: %{} = activity} = assigns) do
    debug("Activity without :object as assoc")

    Activities.object_under_activity(activity, assigns[:object])
  end

  def activity_with_object_from_assigns(%{object: %{} = _object} = assigns) do
    debug("Activity with only an object")

    e(assigns[:object], :activity, nil) || activity_by_creator(assigns[:object])
  end

  def activity_with_object_from_assigns(_), do: nil

  # the byline links and shows the avatar by `subject_id`, so it goes with the `subject`
  defp activity_by_creator(object) do
    creator = e(object, :created, :creator, nil) || e(object, :creator, nil)

    %Activity{subject: creator, subject_id: id(creator), object: object}
  end

  def prepare_filters_assigns_preloads_posloads(filters, opts \\ []) do
    with {:ok, preset, filters} <-
           FeedLoader.prepare_feed_preset_and_filters(debug(filters, "initial filters"), opts) do
      {preload, postload} = activity_preloads_tuple_from_filters(filters, opts)

      {filters, preset[:assigns] || [], preload, postload}
    end
  end

  def activity_preloads_tuple_from_filters(filters, opts \\ []) do
    # TODO: should we first pass the feed_name through the preset fetcher?
    has_user? = not is_nil(current_user_id(opts))

    preload =
      opts[:preload] ||
        if has_user? do
          FeedLoader.contextual_preloads_from_filters(filters, :query)
        else
          # Guests have no async component preloading; load everything inline.
          FeedLoader.preloads_from_filters(filters)
        end

    postload =
      opts[:postload] ||
        if has_user? do
          FeedLoader.contextual_preloads_from_filters(filters, :post)
          |> FeedLoader.filter_already_preloaded(preload)
        else
          []
        end

    {preload, postload}
  end

  def feed_extra_preloads_list(showing_within, thread_mode \\ nil) do
    # TODO: entirely replace with filter-based preloads?
    case {showing_within, thread_mode} do
      {:annotations, :flat} ->
        [:quote_tags, :extra_info, :with_subject, :with_reply_to, :with_post_content]

      {:annotations, _} ->
        [:quote_tags, :extra_info, :with_subject, :with_post_content]

      {:thread, :flat} ->
        [
          :quote_tags,
          :feed,
          :with_reply_to,
          :with_media,
          :with_object_more,
          :maybe_with_labelled,
          :with_object_peered
        ]

      {:thread, _nested} ->
        [
          :quote_tags,
          :feed,
          :with_media,
          :with_object_more,
          :maybe_with_labelled,
          :with_object_peered
        ]

      {:feed_by_creator, _} ->
        [:quote_tags, :with_object_more, :feed_postload, :post_content]

      {:feed_by_subject, _} ->
        [:quote_tags, :feed_by_subject, :feed_postload, :post_content]

      {:media, _} ->
        [:quote_tags, :per_media, :with_creator, :with_post_content]

      _ ->
        [:quote_tags, :feed_by_subject, :feed_postload, :post_content]
    end
    |> debug("whatpreloads")
  end

  # def feed_async_preloads_list(showing_within, thread_mode \\ nil) do
  #   feed_extra_preloads_list(showing_within, thread_mode)
  # end

  @decorate time()
  defp preload_extras(list_of_components, _list_of_ids, current_user) do
    # TODO: optimise the following so we don't iterate over all component assigns X times
    _showing_within =
      list_of_components
      |> uniq_assign(:showing_within)
      |> debug("preloadwithin")

    _thread_mode =
      list_of_components
      |> uniq_assign(:thread_mode)
      |> debug("thread_mode")

    activity_preloads =
      list_of_components
      |> uniq_assign(:activity_preloads) || {nil, nil}

    # |> Enums.filter_empty(nil) || #feed_async_preloads_list(showing_within, thread_mode)

    preloaded =
      elem(activity_preloads, 0) || []

    # |> debug("many_activity_postloads")

    postloads =
      (elem(activity_preloads, 1) || [])
      |> debug("many_activity_postloads")

    do_preload_extras(
      list_of_components,
      preload: postloads,
      preloaded: preloaded,
      activity_preloads: activity_preloads,
      assign_activity_preloads: {preloaded ++ postloads, []},
      with_cache: false,
      current_user: current_user,
      # skip_boundary_check because it should already be checked it the initial query
      skip_boundary_check: true,
      # keyword matches are shown as a placeholder at render (`put_hide_content/2`), not rewritten in the data
      skip_keyword_filter: true
    )
  end

  defp do_preload_extras(list_of_components, opts) do
    # NOTE: we receive the `ActivityLive` assigns pre-prepare even though this is running async

    activities =
      list_of_components
      |> debug("list_of_components")
      #  FIXME: optimise by removing if not longer necessary
      |> Enum.map(fn
        %{activity: %{__struct__: _} = activity} ->
          # debug(activity, "struct")
          activity

        %{activity: %{id: _} = activity} ->
          struct(Activity, activity)

        %{object: %{__struct__: _} = object} ->
          %Activity{object: object}

        %{activity: nil} ->
          nil

        other ->
          warn(other, "cannot preload extras")
          nil
      end)
      |> filter_empty([])
      # |> debug("list_of_activities pre-postload")
      |> preload_activity_and_object_assocs([:object], opts)

    activities = preload_edges_of_verbs(activities)

    list_of_activities =
      activities
      |> Map.new(fn activity -> {id(activity) || id(e(activity, :object, nil)), activity} end)

    # |> debug("list_of_activities postloaded")

    {custom_emoji, standard_emoji} =
      activities
      |> Enum.map(fn a -> e(a, :edge, nil) end)
      |> Enums.filter_empty([])
      |> repo().maybe_preload(:emoji, skip_boundary_check: true)
      |> Enum.split_with(fn
        %{emoji: %Bonfire.Files.Media{}} ->
          true

        _ ->
          false
      end)

    standard_emoji =
      standard_emoji
      |> repo().maybe_preload([emoji: [:extra_info]],
        skip_boundary_check: true,
        prune: true
      )

    list_of_emoji =
      (standard_emoji ++ custom_emoji)
      |> Map.new(fn
        %{id: edge_id, emoji: %Bonfire.Files.Media{} = emoji} -> {edge_id, emoji}
        %{id: edge_id, emoji: %{extra_info: %{id: _} = emoji}} -> {edge_id, emoji}
        _ -> {nil, nil}
      end)

    # the cards whose text wasn't loaded when `put_hide_content/2` ran get their verdict now
    keyword_lists =
      if Enum.any?(
           list_of_components,
           &match?(%{object_boundary: %{} = b} when not is_map_key(b, :hide_content), &1)
         ),
         do: Bonfire.Boundaries.BlockKeywords.block_keywords_lists(opts)

    list_of_components
    # |> debug()
    |> Map.new(fn component ->
      activity = list_of_activities[component.object_id] || component.activity

      {
        component.component_id,
        if(activity,
          do:
            %{
              activity: Map.put(activity, :emoji, list_of_emoji[component.object_id]),
              # emoji: list_of_emoji[component.object_id],
              activity_preloads: opts[:assign_activity_preloads]
            }
            |> maybe_put_hide_content(component[:object_boundary], activity, keyword_lists)
        )
        # ActivityLive.assigns_from_activity(list_of_activities[component.object_id] || component.activity)
      }
    end)
  end

  # What an activity was for can be told only by its edge for some verbs (a like carrying an emoji, a join that answers an event, an invite that shares a post: see `Bonfire.Social.Activities.experienced_as/3`), so the activities of those verbs (`:postload_edge_verbs`) that do not carry their edge get it here: one query for the page, and none when the page has no such activity.
  defp preload_edges_of_verbs(activities) do
    import Ecto.Query, only: [from: 2]

    verb_ids =
      Bonfire.Common.Config.get([__MODULE__, :postload_edge_verbs], [:like, :join, :invite])
      |> Enum.map(&Bonfire.Boundaries.Verbs.get_id/1)
      |> Enum.reject(&is_nil/1)

    ids =
      for %{id: id, verb_id: verb_id} = activity <- activities,
          verb_id in verb_ids,
          is_nil(Map.get(activity, :edge)) or
            match?(%Ecto.Association.NotLoaded{}, Map.get(activity, :edge)),
          do: id

    case ids do
      [] ->
        activities

      ids ->
        edges =
          from(e in Bonfire.Data.Edges.Edge, where: e.id in ^ids)
          |> repo().all()
          |> Map.new(&{&1.id, &1})

        Enum.map(activities, fn activity ->
          case edges[Map.get(activity, :id)] do
            nil -> activity
            edge -> Map.put(activity, :edge, edge)
          end
        end)
    end
  end

  # @decorate time()
  # def preloads(feed, socket_or_opts \\ [])

  # def preloads(feed, socket_or_opts) when is_list(feed) and feed != [] do
  #   opts = e(socket_or_opts, :assigns, nil) || socket_or_opts

  #   preloads = e(opts, :preload, :feed)
  #   debug(preloads, "Feed: preload assocs")

  #   opts = [
  #     preload: preloads,
  #     with_cache: e(opts, :with_cache, false),
  #     current_user: current_user(opts) || current_user(feed),
  #     # skip boundary because it should already be check it the initial query
  #     skip_boundary_check: true
  #   ]

  #   case feed do
  #     # Edges (eg. likes, follows)
  #     [%{edge: %{id: _}} | _] ->
  #       feed
  #       |> preload_activity_and_object_assocs([:edge, :object], opts)

  #     # Feed with activities
  #     [%{activity: %{id: _}} | _] ->
  #       feed
  #       |> preload_activity_and_object_assocs([:activity, :object], opts)

  #     # Objects without activity
  #     [%{object: %{id: _}} | _] ->
  #       feed
  #       |> preload_activity_and_object_assocs([:object], opts)

  #     _ ->
  #       warn("Could not preload activities - feed data structure was not recognised")
  #       debug(feed)
  #       feed
  #   end
  # end

  # def preloads(%{edges: feed} = page, socket),
  #   do: Map.put(page, :edges, preloads(feed, socket))

  # def preloads(feed, socket) do
  #   warn("Could not preload activities - provided data structure was not recognised")
  #   debug(feed)
  #   feed
  # end

  def preload_activity_and_object_assocs(feed, under, opts) do
    preload = opts[:preload]

    if Bonfire.Common.Config.get([:ui, :feed_object_extension_preloads_disabled], false,
         name: l("Disable Feed Extension Preloads"),
         description:
           l("Technical setting to disable preloading extra fields for objects in feed.")
       ) != true do
      feed
      |> Bonfire.Social.Activities.activity_preloads(
        preload,
        Keyword.put(opts, :preload_nested, {under, object_preloads(opts[:preloaded] || [])})
      )

      # |> debug("pre-maybe_preloads_per_nested_schema")
      # |> Bonfire.Common.Repo.Preload.maybe_preloads_per_nested_schema(
      #   under,
      #   object_preloads(opts[:preloaded] || []),
      #   opts
      # )
    else
      feed
      |> Bonfire.Social.Activities.activity_preloads(preload, opts)
    end
  end

  # def preload_single_activity_and_object_assocs(feed, opts) do
  #   if Bonfire.Common.Config.get([:ui, :feed_object_extension_preloads_disabled]) != true do
  #     feed
  #     |> Bonfire.Social.Activities.activity_preloads(opts[:preload], opts)
  #     # |> debug("pre-maybe_preloads_per_nested_schema")
  #     |> Bonfire.Common.Repo.Preload.maybe_preloads_per_schema(
  #       object_preloads(),
  #       opts
  #     )
  #   else
  #     feed
  #     |> Bonfire.Social.Activities.activity_preloads(opts[:preload], opts)
  #   end
  # end

  def object_preloads(_preload \\ []) do
    # TODO: collect these from the code/config on startup, same as how we pick what preview component to use
    [
      # {Bonfire.Data.Social.Post, Bonfire.UI.Social.Activity.NoteLive.preloads()}, # only needed if we no longer preload the post_content by default
      # to follow Pointer
      # if(:per_media not in preload, do: Bonfire.Files.Media),
      {Bonfire.Files.Media, Bonfire.UI.Social.Activity.MediaLive.preloads()},
      # Bonfire.Data.Social.APActivity,
      {Bonfire.Poll.Question,
       Utils.maybe_apply(Bonfire.Poll.Web.Preview.QuestionLive, :preloads, [],
         fallback_return: nil,
         on_error: :ignore
       )},
      {Bonfire.Data.Identity.User,
       Utils.maybe_apply(Bonfire.UI.Me.Preview.CharacterLive, :preloads, [], fallback_return: nil)},
      {Bonfire.Classify.Category,
       Utils.maybe_apply(Bonfire.Classify.Web.Preview.CategoryLive, :preloads, [],
         fallback_return: nil,
         on_error: :ignore
       )},
      {ValueFlows.EconomicEvent,
       Utils.maybe_apply(Bonfire.UI.ValueFlows.Preview.EconomicEventLive, :preloads, [],
         fallback_return: nil,
         on_error: :ignore
       )},
      {ValueFlows.EconomicResource,
       Utils.maybe_apply(Bonfire.UI.ValueFlows.Preview.EconomicResourceLive, :preloads, [],
         fallback_return: nil,
         on_error: :ignore
       )},
      {ValueFlows.Planning.Intent, preview_preloads(ValueFlows.Planning.Intent)},
      {ValueFlows.Proposal, preview_preloads(ValueFlows.Proposal)},
      # whichever extension renders a Process (`bonfire_ui_valueflows`, or `bonfire_divlab`'s lists) says what to load, as for Intent: without its creator, the activity's author has no name
      {ValueFlows.Process, preview_preloads(ValueFlows.Process)},
      # its card (`bonfire_gatherings`) says what it needs: when and where
      {Bonfire.Gatherings.Event, preview_preloads(Bonfire.Gatherings.Event)}
    ]
    # a schema whose preview extension isn't installed (eg. `ValueFlows.Planning.Intent` without `bonfire_ui_valueflows`) has no preloads, and `Repo.preload/2` raises on `nil`
    |> Enum.reject(&match?({_schema, nil}, &1))
    |> Enums.filter_empty([])
    |> debug("preload object data in feed")
  end

  # the preloads of whichever component `[:ui, :object_preview]` registers for `schema`, so the extension that renders a schema also says what it needs loaded (several extensions can render an Intent)
  defp preview_preloads(schema) do
    if module = preview_module(schema) do
      Utils.maybe_apply(module, :preloads, [], fallback_return: nil, on_error: :ignore)
    end
  end

  @doc "What the component that previews `schema` also needs loaded on the object's own page (its optional `extra_preloads/0`), which feeds don't load."
  def preview_extra_preloads(schema) do
    if module = preview_module(schema) do
      Utils.maybe_apply(module, :extra_preloads, [], fallback_return: nil, on_error: :ignore)
    end
  end

  # whichever component `[:ui, :object_preview]` registers for `schema`
  defp preview_module(schema) do
    case Bonfire.Common.Config.get([:ui, :object_preview, schema]) do
      module when is_atom(module) and not is_nil(module) ->
        module

      # some extensions register a function that picks the component (eg. `bonfire_ui_valueflows` for a Process): its module says what to load
      fun when is_function(fun) ->
        Function.info(fun)[:module]

      _ ->
        nil
    end
  end

  defp merge_feed_assigns(feed, new_assigns, previous_page_info) do
    {e(feed, :edges, []),
     Keyword.merge(new_assigns,
       previous_page_info: previous_page_info,
       page_info: e(feed, :page_info, [])
     )}
  end

  # def user_feed_assign_or_load_async(
  #       tab,
  #       user_or_feed,
  #       params,
  #       %Phoenix.LiveView.Socket{} = socket
  #     ) do
  #   socket_connected = socket_connected?(socket)

  #   user = user_or_feed || e(assigns(socket), :user, nil) || current_user(socket)

  #   feed_id = e(user, :character, :outbox_id, nil) || id(user)

  #   feed_component_id =
  #     e(assigns(socket), :feed_component_id, nil) ||
  #       ComponentID.new(Bonfire.UI.Social.FeedLive, feed_id)

  #   if (socket_connected || not is_nil(current_user_id(socket))) && Config.env() != :test do
  #     if socket_connected do
  #       debug(tab, "socket connected, so load async")
  #       pid = self()

  #       apply_task(:start_async, fn ->
  #         debug("Query user activities asynchronously")

  #         load_user_feed_assigns(tab, user_or_feed, params, socket)
  #         |> send_feed_updates(
  #           pid,
  #           # "feed_profile_#{tab}",
  #           feed_component_id,
  #           ...,
  #           Bonfire.UI.Social.FeedLive
  #         )
  #       end)
  #     else
  #       debug(tab, "socket NOT connected, but logged in, so no need to load for SEO")
  #     end

  #     # return temporary assigns in the meantime
  #     {:noreply,
  #      assign(socket,
  #        loading: true,
  #        feed_component_id: feed_component_id,
  #        feed_ids: [feed_id],
  #        feed: [],
  #        selected_tab: tab
  #      )}
  #   else
  #     debug(tab, "socket not connected or not logged in, just load feed")
  #     # for dead mounts
  #     {:noreply,
  #      assign_feed(
  #        socket,
  #        load_user_feed_assigns(tab, user_or_feed, params, socket)
  #      )}
  #   end
  # end

  # def user_feed_assign_or_load_async(tab, user_or_feed, params, socket) do
  #   debug(tab, "not a socket, just load feed")

  #   {:noreply,
  #    assign_feed(
  #      socket,
  #      load_user_feed_assigns(tab, user_or_feed, params, socket)
  #    )}
  # end

  # # note the 3 arity
  # def load_user_feed_assigns(selected_tab_and_user_id, params, socket) do
  #   with [selected_tab, user_id] <- String.split(selected_tab_and_user_id, "_") do
  #     debug(params, "Load and maybe paginate feed for user: #{selected_tab_and_user_id}")
  #     load_user_feed_assigns(selected_tab, user_id, params, socket)
  #   end
  # end

  # # note the 4 arity
  # def load_user_feed_assigns(
  #       tab,
  #       feed_id,
  #       attrs,
  #       %{assigns: %{feed_filters: feed_filters}} = socket
  #     )
  #     when not is_nil(feed_filters) and feed_filters != [] do
  #   params = input_to_atoms(attrs)

  #   # for custom feeds
  #   feed_id =
  #     uid!(feed_id)

  #   # preloads = activity_preloads_tuple_from_filters(e(assigns(socket), :showing_within, nil))
  #   {preloads, postloads} =
  #     activity_preloads_tuple_from_filters(feed_filters,
  #       showing_within: e(assigns(socket), :showing_within, nil)
  #     )

  #   feed =
  #     if module = maybe_module(FeedLoader, socket),
  #       do:
  #         module.feed(
  #           feed_id,
  #           feed_filters,
  #           pagination: params,
  #           exclude_feed_ids: e(params, :exclude_feed_ids, []),
  #           current_user: current_user(socket),
  #           preload: preloads
  #         ),
  #       else: []

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       feed_update_mode: "append",
  #       loading: false,
  #       selected_tab: tab,
  #       feed_id: feed_id,
  #       activity_preloads: {preloads, postloads}
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  # # note the 4 arity
  # def load_user_feed_assigns("posts" = tab, user, params, socket) do
  #   user = user || e(assigns(socket), :user, nil)
  #   showing_within = :feed_by_creator
  #   current_user = current_user(socket)
  #   filters = e(assigns(socket), :filters, %{})
  #   # preloads = [:feed_by_creator] ++ activity_preloads_tuple_from_filters(showing_within)
  #   {preloads, postloads} =
  #     activity_preloads_tuple_from_filters(filters,
  #       showing_within: e(assigns(socket), :showing_within, nil)
  #     )

  #   #  TODO: use FeedLoader
  #   feed =
  #     Utils.maybe_apply(
  #       Bonfire.Posts,
  #       :list_by,
  #       [
  #         user,
  #         [
  #           pagination: input_to_atoms(params),
  #           current_user: current_user,
  #           preload: preloads
  #         ]
  #       ],
  #       current_user: current_user,
  #       fallback_return: []
  #     )

  #   # |> debug("posts")

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       loading: false,
  #       selected_tab: tab,
  #       page: "posts",
  #       showing_within: showing_within,
  #       activity_preloads: {preloads, postloads}
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  # def load_user_feed_assigns("objects" = tab, user, %{"extra" => type} = params, socket) do
  #   user = user || e(assigns(socket), :user, nil)
  #   current_user = current_user(socket)
  #   type = Types.maybe_to_atom(type)
  #   object_types = Types.maybe_to_module(type) || type
  #   filters = e(assigns(socket), :filters, %{})
  #   # preloads = [:feed_by_creator] ++ activity_preloads_tuple_from_filters(:feed_by_creator)
  #   {preloads, postloads} =
  #     activity_preloads_tuple_from_filters(filters,
  #       showing_within: e(assigns(socket), :showing_within, nil)
  #     )

  #   feed_id =
  #     if not is_nil(user),
  #       do:
  #         maybe_apply(Bonfire.Social.Feeds, :feed_id, [:outbox, user],
  #           current_user: current_user,
  #           fallback_return: nil
  #         )
  #         |> debug("outbox for #{id(user)}")

  #   feed =
  #     if not is_nil(feed_id),
  #       do:
  #         maybe_apply(
  #           FeedLoader,
  #           :feed,
  #           [
  #             feed_id,
  #             %{filters | object_types: object_types},
  #             [
  #               pagination: input_to_atoms(params),
  #               current_user: current_user(socket),
  #               subject_user: user,
  #               showing_within: type,
  #               preload: preloads
  #             ]
  #           ],
  #           current_user: current_user,
  #           fallback_return: []
  #         ),
  #       else: []

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       loading: false,
  #       selected_tab: tab,
  #       page: "objects",
  #       showing_within: type,
  #       activity_preloads: {preloads, postloads}
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  # def load_user_feed_assigns("boosts" = tab, user, params, socket) do
  #   user = user || e(assigns(socket), :user, nil)
  #   current_user = current_user(socket)

  #   #  TODO: use FeedLoader
  #   feed =
  #     maybe_apply(
  #       Bonfire.Social.Boosts,
  #       :list_by,
  #       [user, [pagination: input_to_atoms(params), current_user: current_user]],
  #       current_user: current_user,
  #       fallback_return: []
  #     )

  #   # |> debug("boosts")

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       loading: false,
  #       selected_tab: tab,
  #       showing_within: :feed_by_subject
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  # def load_user_feed_assigns("timeline" = tab, user, params, socket) do
  #   user = user || e(assigns(socket), :user, nil)
  #   filters = e(assigns(socket), :filters, %{})

  #   {preloads, postloads} =
  #     activity_preloads_tuple_from_filters(filters,
  #       showing_within: e(assigns(socket), :showing_within, nil)
  #     )

  #   current_user = current_user(socket)

  #   feed_id =
  #     if not is_nil(user),
  #       do:
  #         maybe_apply(Bonfire.Social.Feeds, :feed_id, [:outbox, user],
  #           current_user: current_user,
  #           fallback_return: nil
  #         )
  #         |> debug("outbox for #{id(user)}")

  #   feed =
  #     if not is_nil(feed_id),
  #       do:
  #         maybe_apply(
  #           FeedLoader,
  #           :feed,
  #           [
  #             feed_id,
  #             filters,
  #             [
  #               pagination: input_to_atoms(params),
  #               current_user: current_user(socket),
  #               subject_user: user,
  #               preload: preloads
  #             ]
  #           ],
  #           current_user: current_user,
  #           fallback_return: []
  #         ),
  #       else: []

  #   #  debug(feed: feed)

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       loading: false,
  #       selected_tab: tab,
  #       showing_within: :feed_by_subject,
  #       feed_id: feed_id,
  #       activity_preloads: {preloads, postloads}
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  # def load_user_feed_assigns(tab, feed_id, attrs, socket)
  #     when is_binary(tab) and is_binary(feed_id) do
  #   params = input_to_atoms(attrs)
  #   current_user = current_user(socket)
  #   filters = e(assigns(socket), :filters, %{})
  #   # for custom feeds
  #   feed_id =
  #     uid!(feed_id)
  #     |> debug("feed_id")

  #   {preloads, postloads} =
  #     activity_preloads_tuple_from_filters(filters,
  #       showing_within: e(assigns(socket), :showing_within, nil)
  #     )

  #   feed =
  #     maybe_apply(
  #       FeedLoader,
  #       :feed,
  #       [
  #         feed_id,
  #         filters,
  #         [
  #           pagination: params,
  #           exclude_feed_ids: e(params, :exclude_feed_ids, []),
  #           current_user: current_user,
  #           preload: preloads
  #         ]
  #       ],
  #       current_user: current_user,
  #       fallback_return: []
  #     )
  #     |> debug("feed")

  #   merge_feed_assigns(
  #     feed,
  #     [
  #       loading: false,
  #       selected_tab: tab,
  #       feed_id: feed_id,
  #       activity_preloads: {preloads, postloads}
  #     ],
  #     e(assigns(socket), :page_info, nil)
  #   )
  # end

  defp validate_feed_name_unique(name, current_user) do
    # Get all feed presets (both default and custom)
    all_presets = Bonfire.Social.Feeds.feed_presets(current_user: current_user)

    # Normalize the name for comparison
    normalized_name = Bonfire.Social.Feeds.normalize_feed_name(name)

    # Check if any existing preset has the same name (case-insensitive)
    duplicate_exists? =
      Enum.any?(all_presets, fn {_key, preset} ->
        existing_name = preset[:name] || ""
        Bonfire.Social.Feeds.normalize_feed_name(existing_name) == normalized_name
      end)

    if duplicate_exists? do
      {:error, :duplicate_name}
    else
      :ok
    end
  end
end
