defmodule Bonfire.Social.Threads.LiveHandler do
  use Bonfire.UI.Common.Web, :live_handler

  # pagination, and replying (a guest is sent to the remote interaction flow by the handler itself)
  @guest_allowed_events ~w(load_more_replies reply)
  import Untangle

  alias Bonfire.Social.Threads

  def handle_params(
        %{"after" => cursor} = _attrs,
        _,
        %{assigns: %{thread_id: thread_id}} = socket
      ) do
    live_more(thread_id, [after: cursor], socket)
  end

  def handle_params(%{"after" => cursor, "context" => thread_id} = _attrs, _, socket) do
    live_more(thread_id, [after: cursor], socket)
  end

  def handle_params(
        %{"before" => cursor} = _attrs,
        _,
        %{assigns: %{thread_id: thread_id}} = socket
      ) do
    live_more(thread_id, [before: cursor], socket)
  end

  def handle_params(%{"before" => cursor, "context" => thread_id} = _attrs, _, socket) do
    live_more(thread_id, [before: cursor], socket)
  end

  # workaround for a weird issue appearing in tests
  # def handle_params(attrs, uri, socket) do
  #   case URI.parse(uri) do
  #     %{path: "/discussion/" <> thread_id} -> live_more(thread_id, input_to_atoms(attrs), socket)
  #     %{path: "/post/" <> thread_id} -> live_more(thread_id, input_to_atoms(attrs), socket)
  #   end
  # end

  def handle_params(_attrs, _uri, socket) do
    {:noreply, socket}
  end

  def handle_event("load_more_replies", %{"id" => id, "level" => level}, socket) do
    debug("load extra reply level(s)")

    {level, _} = Integer.parse(level)

    assigns = assigns(socket)
    current_user = current_user(assigns)

    load_more_replies_step =
      Settings.declare_and_get(
        [
          category: :discussions_threads,
          order: 3,
          name: l("Reply levels"),
          description: l("How many levels of replies to load/display at a time"),
          scopes: [:user, :instance],
          type: :integer,
          min: 1
        ],
        :thread_default_max_depth,
        3,
        current_user: current_user
      )

    load_depth = level + load_more_replies_step

    thread_mode = e(assigns, :thread_mode, nil)
    showing_within = e(assigns, :showing_within, :thread)

    # TODO: take from assigns
    preloads =
      Bonfire.Social.Feeds.LiveHandler.feed_extra_preloads_list(showing_within, thread_mode)

    opts = [
      current_user: current_user,
      max_depth: load_depth,
      thread_mode: thread_mode,
      sort_by: e(assigns, :sort_by, nil),
      sort_order: e(assigns, :sort_order, nil),
      preload: preloads,
      # the query root: `rescue_orphaned_replies` must not stub this comment's own ancestors
      thread_id: id
    ]

    %{edges: replies, page_info: _page_info} =
      Bonfire.Social.Threads.list_nested_replies(id, opts)

    # TODO: do something with page_info? to support branch pagination

    if opts[:thread_mode] == :flat and is_list(replies) and
         e(assigns, :reply_count, 0) > 0 do
      {:noreply,
       socket
       |> assign_generic(depth_loaded: load_depth)
       |> insert_comments({:replies, replies})}
    else
      {:noreply,
       socket
       |> assign_generic(depth_loaded: load_depth)
       |> insert_comments(
         {:threaded_replies,
          Threads.prepare_replies_tree(
            replies,
            opts
          ) || []}
       )}
    end
  end

  def handle_event(
        "mark_seen",
        %{"scope" => "all", "thread_id" => thread_id},
        %{assigns: %{count: count}} = socket
      )
      when is_binary(thread_id) do
    current_user = current_user_required!(socket)

    marked =
      if current_user do
        # apply_task(:async, fn -> # TODO? asynchronously simply so the count is updated quicker for the user
        debug(thread_id, "mark_seen: all in thread")
        Bonfire.Social.Threads.mark_all_seen([thread_id: thread_id], socket)
        # end)
      end

    new_count = count - (marked || 0)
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

  def handle_event(
        "load_more",
        %{"after" => _cursor} = attrs,
        %{assigns: %{thread_id: thread_id}} = socket
      ) do
    live_more_stream(thread_id, input_to_atoms(attrs), socket)
  end

  def handle_event(
        "load_more",
        %{"before" => _cursor} = attrs,
        %{assigns: %{thread_id: thread_id}} = socket
      ) do
    live_more_stream(thread_id, input_to_atoms(attrs), socket)
  end

  # a post shown as "not yet available" in its thread (`Threads.mark_placeholder_stubs/1`), known only by its URL: fetched, which fills its placeholder (`Bonfire.Federate.ActivityPub.Incoming`), and the open thread then shows it in its place (`Bonfire.UI.Social.ThreadLive`)
  def handle_event("load_missing", %{"url" => "http" <> _ = url}, socket) do
    ActivityPub.Federator.Fetcher.maybe_fetch(url,
      user_id: current_user_id(socket),
      mode: :async,
      triggered_by: "live_handler:load_missing"
    )

    {:noreply,
     socket
     |> assign_flash(
       :info,
       l("Syncing with remote server. Content will gradually appear in the thread..")
     )}
  end

  def handle_event("reply", %{"id" => reply_to_id} = _params, socket) do
    activity = e(assigns(socket), :activity, %{})
    object_boundary = e(assigns(socket), :object_boundary, nil)

    # the socket's object when it is the one replied to, else the activity's (an activity component holds its object there)
    reply_to = assigned_object_or_id(socket, reply_to_id, [[:object], [:activity, :object]])

    reply(reply_to, activity, object_boundary, socket)

    # reply_to =
    #   e(assigns(socket), :object, nil) ||
    #     e(activity, :object, nil) ||
    #     e(assigns(socket), :object_id, nil) ||
    #     e(activity, :object_id, nil)
    #
    # if reply_to_id == Enums.id(reply_to) do
    #   reply(reply_to, activity, object_boundary, socket)
    # else
    #   reply(reply_to_id, activity, object_boundary, socket)
    # end
  end

  def handle_event("reply", _params, socket) do
    activity = e(assigns(socket), :activity, %{})
    object_boundary = e(assigns(socket), :object_boundary, nil)

    reply(
      e(assigns(socket), :object, nil) ||
        e(activity, :object, nil) ||
        e(assigns(socket), :object_id, nil) ||
        e(activity, :object_id, nil),
      activity,
      object_boundary,
      socket
    )
  end

  def handle_event("select_inline_action", %{"kind" => kind} = params, socket)
      when kind in ["report", "block"] do
    kind_atom = if(kind == "report", do: :report, else: :block)

    send_self(
      inline_action_kind: kind_atom,
      inline_action_target_slot_id: params["target_slot_id"],
      inline_action_object_id: params["object_id"],
      inline_action_object_type: params["object_type"],
      inline_action_object_label: params["object_label"],
      inline_action_is_remote: params["is_remote"] == "true",
      inline_action_permalink: params["permalink"]
    )

    {:noreply, socket}
  end

  def handle_event("clear_inline_action", _params, socket) do
    send_self(clear_inline_action_assigns())
    {:noreply, socket}
  end

  def handle_event("inline_flag", params, socket) do
    with {:noreply, socket} <-
           maybe_apply(Bonfire.Social.Flags.LiveHandler, :handle_event, ["flag", params, socket],
             fallback_return: {:error, :not_found}
           ) do
      send_self(clear_inline_action_assigns())
      {:noreply, socket}
    end
  end

  def handle_event("inline_block", params, socket) do
    with {:noreply, socket} <-
           Bonfire.Boundaries.Blocks.LiveHandler.handle_event("block", params, socket) do
      send_self(clear_inline_action_assigns())
      {:noreply, socket}
    end
  end

  def handle_event(
        "list_participants",
        _attrs,
        %{assigns: %{already_loaded_participants: true}} = socket
      ) do
    {:noreply, socket}
  end

  def handle_event(
        "list_participants",
        _attrs,
        socket
      ) do
    {:noreply,
     assign(socket,
       participants:
         Threads.list_participants(
           e(assigns(socket), :activity, nil) || e(assigns(socket), :object, nil),
           e(assigns(socket), :thread_id, nil),
           limit: 50,
           current_user: current_user(socket)
         ),
       already_loaded_participants: true
     )}
  end

  defp clear_inline_action_assigns do
    [
      inline_action_kind: nil,
      inline_action_target_slot_id: nil,
      inline_action_object_id: nil,
      inline_action_object_type: nil,
      inline_action_object_label: nil,
      inline_action_is_remote: false,
      inline_action_permalink: nil
    ]
  end

  def handle_info(:load_thread, socket) do
    debug("async loading")
    {:noreply, load_thread(socket)}
  end

  def handle_info({:new_reply, {thread_id, data}}, socket) do
    debug("received :new_reply")

    # id = e(data, :object, :id, nil) || e(data, :id, nil)
    # permitted? = id && Bonfire.Common.Needles.exists?([id: id], current_user: current_user(socket)) |> debug("double check boundary upon receiving a LivePush")

    # if permitted?, do: # Note: now checking permission in ThreadLive
    if socket_connected?(socket) != false,
      do: maybe_send_update(Bonfire.UI.Social.ThreadLive, thread_id, new_reply: data)

    {:noreply, socket}
  end

  def handle_info({:placeholder_filled, {thread_id, id}}, socket) do
    if socket_connected?(socket) != false,
      do: maybe_send_update(Bonfire.UI.Social.ThreadLive, thread_id, placeholder_filled: id)

    {:noreply, socket}
  end

  # Sets `replies`/`threaded_replies` as plain assigns — for callers whose consuming
  # component reads them as props (no streams configured on the calling socket).
  def live_more(thread_id, paginate, socket) do
    debug(paginate, "paginate thread (assign-based)")

    assigns = assigns(socket)
    showing_within = e(assigns, :showing_within, :thread)
    thread_mode = e(assigns, :thread_mode, nil)

    preloads =
      Bonfire.Social.Feeds.LiveHandler.feed_extra_preloads_list(showing_within, thread_mode)

    opts = [
      current_user: current_user(socket),
      paginate: paginate,
      thread_mode: thread_mode,
      sort_by: e(assigns, :sort_by, nil),
      max_depth: e(assigns, :max_depth, nil),
      sort_order: e(assigns, :sort_order, nil),
      preload: preloads,
      thread_id: thread_id,
      # lets small threads take the single-query path, where orphan rescue has full coverage
      total_replies_count: e(assigns, :object, :replied, :total_replies_count, nil)
    ]

    with %{edges: replies, page_info: page_info} <-
           Bonfire.Social.Threads.list_replies(thread_id, opts) do
      threaded_replies =
        if opts[:thread_mode] != :flat and is_list(replies) and replies != [],
          do: Threads.prepare_replies_tree(replies, opts),
          else: []

      {:noreply,
       socket
       |> assign(
         loading: false,
         replies: replies,
         threaded_replies: threaded_replies,
         page_info: page_info
       )}
    end
  end

  # Pushes new replies into the existing `:replies` / `:threaded_replies` stream so
  # they accumulate with what is already rendered, rather than appearing as a separate
  # block of plain assigns.
  def live_more_stream(thread_id, paginate, socket) do
    debug(paginate, "paginate thread (stream-based)")

    assigns = assigns(socket)
    showing_within = e(assigns, :showing_within, :thread)
    thread_mode = e(assigns, :thread_mode, nil)

    preloads =
      Bonfire.Social.Feeds.LiveHandler.feed_extra_preloads_list(showing_within, thread_mode)

    opts = [
      current_user: current_user(socket),
      paginate: paginate,
      thread_mode: thread_mode,
      sort_by: e(assigns, :sort_by, nil),
      max_depth: e(assigns, :max_depth, nil),
      sort_order: e(assigns, :sort_order, nil),
      preload: preloads,
      thread_id: thread_id,
      # lets small threads take the single-query path, where orphan rescue has full coverage
      total_replies_count: e(assigns, :object, :replied, :total_replies_count, nil)
    ]

    # `before:` paginates earlier items, so prepend to the stream instead of appending
    insert_opts = if paginate[:before], do: [at: 0], else: []

    with %{edges: replies, page_info: page_info} <-
           Bonfire.Social.Threads.list_replies(thread_id, opts) do
      socket = assign(socket, loading: false, page_info: page_info)

      if opts[:thread_mode] != :flat and is_list(replies) and replies != [] do
        threaded_replies = Threads.prepare_replies_tree(replies, opts) || []
        {:noreply, insert_comments(socket, {:threaded_replies, threaded_replies}, insert_opts)}
      else
        {:noreply, insert_comments(socket, {:replies, replies}, insert_opts)}
      end
    end
  end

  def prepare_reply_assigns(reply_to, activity, object_boundary, socket) do
    # TODO: we should be getting the type from ActivityLive
    object_type =
      case e(assigns(socket), :object_type, nil) || Types.object_type(reply_to) do
        Bonfire.Data.Social.APActivity ->
          json = e(activity, :object, :json, nil) || e(assigns(socket), :object, :json, nil)
          e(json, "object", "type", nil) || e(json, "type", nil)

        other ->
          other
      end

    # Use passed object_boundary or fall back to socket assigns
    object_boundary = object_boundary || e(assigns(socket), :object_boundary, nil)

    # the card's loaded boundary (`Bonfire.Boundaries.LiveHandler.preload_boundaries/2`), else loaded here, once, on replying: the composer's preview of what's replied to shows it only if they may read it, as the card does
    object_boundary =
      case object_boundary do
        %{object_id: _, verbs: verbs} = loaded when is_list(verbs) ->
          loaded

        _ ->
          Bonfire.Boundaries.boundaries_on_objects([Enums.id(reply_to)], current_user(socket))
          |> Map.get(Enums.id(reply_to))
      end

    reply_to_id = Enums.id(reply_to)

    with {:ok, current_user} <- current_user_or_remote_interaction(socket, "reply", reply_to),
         # TODO: can we use the preloaded object_boundaries rather than making an extra query
         true <- Bonfire.Boundaries.can?(current_user, :reply, reply_to_id) do
      published_in =
        e(assigns(socket), :published_in, nil) ||
          maybe_load_published_in(activity, e(assigns(socket), :verb, nil))

      published_in_id = id(published_in)

      create_object_type = if(object_type == Bonfire.Data.Social.Message, do: :message)

      # `replied` isn't preloaded on every surface (and `reply_to` may be a bare id),
      # so fall back to fetching it — this becomes the composer's `context_id`, and a
      # `{:clone_context, ...}` boundary submitted without it fails closed at publish
      # time, silently dropping the group/thread audience. The thread root always has
      # a `Replied` row (created by `start_new_thread`), but if all else fails treat
      # the object being replied to as the context itself.
      thread_id =
        e(activity, :replied, :thread_id, nil) ||
          e(reply_to, :replied, :thread_id, nil) ||
          Threads.fetch_thread_id(reply_to_id) ||
          reply_to_id

      # DMs re-address the whole thread audience so the original recipients
      # stay in the loop on every reply. TODO: extend to "mentions"-boundary
      # posts once `object_boundary` is reliably preloaded for non-preset ACLs.
      preserve_thread_audience? = create_object_type == :message

      participants =
        case e(assigns(socket), :participants, nil) do
          preloaded when is_list(preloaded) and preloaded != [] ->
            preloaded

          _ ->
            Bonfire.Social.Threads.list_participants(
              Map.put(activity, :object, reply_to),
              if(preserve_thread_audience?, do: thread_id || :skip, else: :skip),
              current_user: current_user
            ) || []
        end

      # `list_participants/3` doesn't read tags off the thread root, so DM
      # recipients drop out when an intermediate reply tags only a subset.
      participants =
        if preserve_thread_audience? && thread_id && thread_id != reply_to_id do
          (participants ++ thread_root_audience(thread_id, current_user))
          |> Enum.uniq_by(&(e(&1, :character, :id, nil) || Enums.id(&1)))
        else
          participants
        end
        |> reject_ids([id(current_user), published_in_id])

      # Whoever is being answered is GRANTED the reply, whatever its boundary, even outside a private group's audience: you are answering them, so they can read the answer. This is deliberate, and the one way a reply widens its audience, to exactly the people it answers. An @-mention, by contrast, only notifies them (see `Acls`' `custom_recipients/3`)
      to_circles =
        if participants != [],
          do:
            Enum.map(participants, &{e(&1, :id, nil), e(&1, :character, :username, l("someone"))})

      mention_text =
        if create_object_type != :message do
          participants
          |> Enum.map(&e(&1, :character, :username, nil))
          |> Enum.reject(&(&1 in [nil, ""]))
          |> case do
            [] -> nil
            usernames -> Enum.map_join(usernames, " ", &("@" <> &1)) <> " "
          end
        end

      # workaround for mobilizon not supported mentions

      summary_is_cw? =
        object_type not in [Bonfire.Articles.Article, :article, "Article", "Page"]

      [
        # reset_smart_input: false, # avoid double-reset
        reply_to_id: reply_to_id,
        reply_to_boundary: object_boundary,
        context_id: thread_id,
        participants: participants,
        to_circles: to_circles || [],
        mentions: if(published_in_id, do: [published_in_id], else: []),
        mention_text: mention_text,
        #  do not allow editing recipients when replying to a group thread
        smart_input_opts: [
          create_object_type: create_object_type,
          recipients_editable: false,
          reply_destination: reply_destination(published_in, current_user),
          reply_audiences:
            if(create_object_type == :message,
              do: [],
              else:
                Bonfire.UI.Common.SmartInput.LiveHandler.reply_audiences(
                  published_in,
                  reply_to,
                  current_user
                )
            ),
          cw:
            if(summary_is_cw?,
              do:
                e(reply_to, :post_content, :summary, nil) ||
                  e(activity, :object, :post_content, :summary, nil)
            ),
          inherit_sensitive:
            e(reply_to, :sensitive, :is_sensitive, nil) ||
              e(activity, :sensitive, :is_sensitive, nil) || false,
          # a reply in the thread of a group or topic marked sensitive opens with "sensitive" on, as the group's own composer does, and the author can turn it off
          show_sensitive: Bonfire.Social.Objects.any_sensitive?(published_in)
        ],
        to_boundaries: [
          if(create_object_type != :message,
            # the reply's default: no audience chosen. Despite the name, the reply gets the audience of the post it replies to (`reply_to`), not of the thread (`context_id`), since `SetBoundaries` merges `boundary: {:clone, reply_to}` over it
            do:
              {:clone_context,
               Bonfire.UI.Common.SmartInputLive.reply_audience_label("clone_context")},
            else:
              Bonfire.Boundaries.Presets.preset_boundary_tuple_from_acl(
                object_boundary,
                object_type
              )
          )
          |> debug("to_boundaries")
        ],
        activity_inception: "reply_to",
        # TODO: use assigns_merge and send_update to the ActivityLive component within smart_input instead, so that `update/2` isn't triggered again
        activity: activity,
        object: reply_to
      ]
    end
  end

  # Display metadata must not replace the thread ID used to inherit reply permissions.
  defp reply_destination(%{type: type} = context, current_user) when type in [:group, :topic] do
    group_name =
      if type == :topic do
        parent_id = context |> repo().maybe_preload(:tree) |> e(:tree, :parent_id, nil)

        with parent_id when is_binary(parent_id) <- parent_id,
             {:ok, parent} <-
               Bonfire.Classify.Categories.get(parent_id, current_user: current_user) do
          context_name(parent)
        else
          _ -> nil
        end
      end

    %{
      id: id(context),
      type: type,
      name: context_name(context),
      group_name: group_name
    }
  end

  defp reply_destination(_, _), do: nil

  defp context_name(context),
    do:
      Bonfire.UI.Social.Activity.PublishedInLive.context_label(context) || e(context, :name, nil)

  # The context (group/topic) an activity was published in comes from `activity.tree.parent`,
  # which feed pages preload in the `feed_postload` phase — surfaces that render activities
  # without that phase (e.g. the dashboard trending-discussions widget) don't have it, so
  # without this the reply would lose the `{:clone_context, ...}` boundary. Load it on
  # demand, same as `object_boundary` above.
  defp maybe_load_published_in(%{} = activity, verb) do
    if Bonfire.Common.Extend.module_enabled?(Bonfire.Classify.Tree) do
      repo().maybe_preload(activity, tree: [parent: [:profile, character: [:peered]]])
      |> Bonfire.UI.Social.ActivityLive.maybe_published_in(verb)
    end
  end

  defp maybe_load_published_in(_, _), do: nil

  # Excluding by `character.id` alone drops everyone when the character isn't preloaded
  # (`nil in [_, nil]` is true whenever there's no group context), so fall back to the
  # pointer id and never match on a nil exclusion.
  defp reject_ids(participants, exclude_ids) do
    exclude_ids = Enum.reject(exclude_ids, &is_nil/1)

    Enum.reject(participants, &((e(&1, :character, :id, nil) || Enums.id(&1)) in exclude_ids))
  end

  defp thread_root_audience(thread_id, current_user) do
    case Bonfire.Common.Needles.get(thread_id,
           current_user: current_user,
           skip_boundary_check: true
         ) do
      {:ok, root} ->
        root = repo().maybe_preload(root, created: [creator: [:character]])
        creator = e(root, :created, :creator, nil)
        user_tags = Bonfire.Social.Tags.list_tags_mentions(root, current_user)

        [creator | user_tags] |> Enum.reject(&is_nil/1)

      _ ->
        []
    end
  end

  def reply(reply_to, activity, object_boundary \\ nil, socket)

  def reply(
        reply_to,
        activity,
        object_boundary,
        %{assigns: %{showing_within: :thread_embed}} = socket
      ) do
    if current_user_id(socket) do
      with assigns when is_list(assigns) <-
             prepare_reply_assigns(reply_to, activity, object_boundary, socket) do
        # Components share the LiveView process — send a message so EmbedCommentsLive
        # updates reply_to_id and re-targets the portal
        send_self(reply_to_id: assigns[:reply_to_id])

        {:noreply,
         socket
         |> maybe_push_event("mention_suggestions", %{text: assigns[:mention_text] || ""})
         |> expand_inline_composer()}
      else
        false ->
          {:noreply,
           assign_flash(socket, :warning, l("The author has limited who can reply to this post."))}

        _ ->
          {:noreply, socket}
      end
    else
      send_self(reply_to_id: Enums.id(reply_to) || reply_to)
      {:noreply, expand_inline_composer(socket)}
    end
  end

  def reply(reply_to, activity, object_boundary, socket) do
    debug(reply_to, "reply!")

    with assigns when is_list(assigns) <-
           prepare_reply_assigns(reply_to, activity, object_boundary, socket) do
      # debug(mentions, "send activity to smart input")

      Bonfire.UI.Common.SmartInput.LiveHandler.open_with_text_suggestion(
        "",
        assigns,
        socket
      )

      {:noreply,
       socket
       |> maybe_push_event("mention_suggestions", %{text: assigns[:mention_text] || ""})
       # the reply opens ready to type (floating composer only)
       |> maybe_push_event("focus-editor", %{to: "smart_input", reply_to: assigns[:reply_to_id]})}
    else
      false ->
        {:noreply,
         assign_flash(socket, :warning, l("The author has limited who can reply to this post."))}

      other ->
        # for remote interaction redirect
        other
    end
  end

  defp expand_inline_composer(socket) do
    Phoenix.LiveView.push_event(socket, "inline_composer:expand", %{
      dom_id: to_string(Bonfire.UI.Common.SmartInputInlineLive.embed_reply_dom_id())
    })
  end

  def thread_init(socket) do
    # debug(assigns, "thread assigns")
    current_user = current_user(socket)
    object = e(assigns(socket), :object, nil) || e(assigns(socket), :activity, :object)

    thread_id =
      e(assigns(socket), :thread_id, nil) ||
        e(assigns(socket), :activity, :replied, :thread_id, nil) ||
        e(object, :replied, :thread_id, nil)

    socket
    |> maybe_subscribe(thread_id)
    |> assign(
      # activity: activity,
      # object: object,
      # reply_to_id: e(object, :id, thread_id),
      # TODO: change for thread forking?
      thread_id: thread_id,
      current_user: current_user,
      page: "thread",
      loading: user_socket_connected?(socket)
      # participants: participants
    )
    |> assign_can_pin_in_thread(current_user, thread_id)

    # |> debug
  end

  # once per thread, for every comment's menu: whether the viewer holds `:pin` on the thread, which `Bonfire.Social.Pins.may_pin_in?/3` requires to mark an answer or pin to it.
  defp assign_can_pin_in_thread(socket, current_user, thread_id) do
    if is_nil(e(assigns(socket), :can_pin_in_thread, nil)),
      do:
        assign(socket,
          can_pin_in_thread:
            not is_nil(current_user) and not is_nil(thread_id) and
              module_enabled?(Bonfire.Social.Pins, current_user) and
              Bonfire.Boundaries.can?(current_user, :pin, thread_id) == true
        ),
      else: socket
  end

  def load_thread_maybe_async(socket_or_opts, show_loader \\ true, reset_stream \\ false)

  def load_thread_maybe_async(%Phoenix.LiveView.Socket{} = socket, show_loader, reset_stream) do
    socket_connected = user_socket_connected?(socket)
    current_user = current_user(socket)
    rejoin_opts = rejoin_load_opts(assigns(socket), reset_stream)

    # Allow callers (e.g. benchmarks) to force synchronous loading via Process.put(:sync_load_thread, true).

    if (socket_connected || current_user != nil) && Config.env() != :test &&
         !ProcessTree.get(:sync_load_thread) do
      if socket_connected do
        load_thread_meta_async(socket)
        load_replies_when_connected(socket, show_loader, reset_stream, rejoin_opts)
      else
        debug("socket NOT connected, but logged in, so no need to load for SEO")
        assign(socket, loading: show_loader)
      end
    else
      debug("socket not connected or not logged in, just load thread")
      load_thread(socket, reset: reset_stream, load_opts: rejoin_opts)
    end
  end

  def load_thread_maybe_async(socket_or_opts, _, reset_stream) do
    debug("no socket, just load thread")
    # debug(e(socket_or_opts, :assigns, nil), "not socket")
    load_thread(socket_or_opts, reset: reset_stream)
  end

  # LiveView removes streamed entries that a rejoin doesn't insert again, so after a reconnect the replies have to load in the join itself
  defp load_replies_when_connected(socket, _show_loader, reset_stream, rejoin_opts)
       when is_list(rejoin_opts) do
    debug("socket reconnected, so load in the join")
    load_thread(socket, reset: reset_stream, load_opts: rejoin_opts)
  end

  defp load_replies_when_connected(socket, show_loader, reset_stream, _rejoin_opts) do
    debug("socket connected, so load async")
    load_replies_async(socket, reset_stream)
    assign(socket, loading: show_loader)
  end

  defp load_thread_meta_async(socket) do
    pid = self()
    current_user = current_user(socket)

    object = e(assigns(socket), :object, nil)
    activity = e(assigns(socket), :activity, nil)
    thread_id = e(assigns(socket), :thread_id, nil) || id(object)

    apply_task(
      :start_async,
      fn ->
        participants =
          Threads.list_participants(activity || object, thread_id,
            current_user: current_user,
            limit: 20
          )

        # NOTE: derives from `activity.tree.parent`, which only feed pages preload (feed_postload). The preview modal loads activities without that phase, so load it on demand here, otherwise the thread-context widget only shows on the full discussion/post page and not in the preview.
        thread_context_widget =
          case maybe_load_published_in(activity, nil) do
            %{id: _} = parent ->
              [{Bonfire.UI.Social.WidgetThreadContextLive, [category: parent]}]

            _ ->
              []
          end

        participant_widgets =
          if participants != [] do
            reply_counts = Threads.reply_counts_per_subject(thread_id)

            [
              {Bonfire.UI.Social.WidgetParticipantsLive,
               [participants: participants, reply_counts: reply_counts]}
            ]
          else
            []
          end

        secondary_widgets = thread_context_widget ++ participant_widgets

        if secondary_widgets != [] do
          send(
            pid,
            {:assign,
             preview_sidebar_widgets: [
               users: [
                 secondary: secondary_widgets
               ],
               guests: [
                 secondary: nil
               ]
             ]}
          )
        end
      end,
      socket: socket,
      id: "load_thread_meta"
    )
  end

  defp load_replies_async(socket, reset_stream) do
    pid = self()
    current_user = current_user(socket)

    thread_id = e(assigns(socket), :thread_id, nil) || id(e(assigns(socket), :object, nil))
    component_id = e(assigns(socket), :id, nil) || thread_id

    apply_task(
      :start_async,
      fn ->
        # Query comments asynchronously
        {replies, assigns} = load_thread_assigns(socket, thread_id)

        # TODO: use first or last depending on sort order
        last_reply = List.first(replies)

        # send comments
        send_thread_updates(
          pid,
          component_id,
          {replies,
           assigns ++
             [
               loaded_async: thread_id,
               reset_stream: reset_stream,
               last_reply_id: id(last_reply) || false
             ]},
          nil,
          current_user: current_user
        )
      end,
      socket: socket,
      id: "load_thread_comments"
    )
  end

  @doc "How to load a thread in the join after a reconnect, from what the browser had loaded and showed of it (`thread_rejoin`, see `thread_live.hooks.js`). `nil` when it should load as usual: on a first visit, for a thread that wasn't on the page, or once the reader changes the view (`reset_stream`)."
  def rejoin_load_opts(assigns, reset_stream)

  def rejoin_load_opts(_assigns, true), do: nil

  def rejoin_load_opts(assigns, _reset_stream) do
    thread_id = e(assigns, :thread_id, nil) || id(e(assigns, :object, nil))

    # empty on a first visit (see `Bonfire.UI.Common.LivePlugs.Helpers`)
    case e(assigns, :__context__, :client_threads_rejoined, nil) do
      %{^thread_id => place} ->
        rejoin_place_opts(place, Config.get(:thread_rejoin_max_root_replies, 45))

      _ ->
        nil
    end
  end

  # beyond the limit, showing the reply that was on screen would leave a gap before it, so it's left out
  defp rejoin_place_opts(%{loaded: loaded}, max) when is_integer(loaded) and loaded > max,
    do: [root_limit: max]

  defp rejoin_place_opts(%{loaded: loaded, reply_id: reply_id}, _max),
    do: [root_limit: loaded, rejoined_reply_id: reply_id]

  @doc "Loads a thread synchronously, honouring stream resets so fresh results replace previously loaded branches. `load_opts` go to `load_thread_assigns/3`."
  def load_thread(socket, opts \\ []) do
    {load_opts, opts} = Keyword.pop(opts, :load_opts)

    with {replies, assigns} when is_list(replies) and is_list(assigns) <-
           load_thread_assigns(socket, nil, load_opts || []) do
      thread_mode = e(assigns, :thread_mode, nil)
      assigns = mark_loaded(assigns)
      current_user = current_user(assigns) || current_user(socket)

      if thread_mode != :flat and is_list(replies) and
           e(assigns, :reply_count, 0) > 0 do
        debug("insert threaded_replies")

        socket
        |> assign(assigns)
        |> insert_comments(
          {:threaded_replies,
           Threads.prepare_replies_tree(replies,
             thread_mode: thread_mode,
             sort_by: e(assigns, :sort_by, nil),
             sort_order: e(assigns, :sort_order, nil),
             thread_id: e(assigns, :thread_id, nil),
             current_user: current_user
           )},
          opts
        )
      else
        socket
        |> assign(assigns)
        |> insert_comments(
          {:replies,
           Bonfire.Social.Activities.prepare_subject_and_creator(replies,
             current_user: current_user
           )},
          opts
        )
      end
    else
      e ->
        error(e)

        socket
        |> assign_error("Could not load comments")
        |> assign(loading: false)
    end
  end

  # marked as loaded for its thread, as an async load is (`loaded_async`), so a later update of the same thread shows what is loaded rather than loading it again into the stream unreset (see `Bonfire.UI.Social.ThreadLive.update/2`)
  defp mark_loaded(assigns) do
    case e(assigns, :thread_id, nil) do
      thread_id when is_binary(thread_id) -> Keyword.put(assigns, :loaded_async, thread_id)
      _ -> assigns
    end
  end

  # guests get 1.4× the instance/default max depth
  def max_depth(opts),
    do:
      (Settings.get(:thread_default_max_depth, 3, opts) *
         if(current_user_id(opts), do: 1, else: 1.4))
      |> round()

  def maybe_include_path_ids(reply_id, level, context) do
    current_user = current_user(context)

    if reply_id,
      do:
        Threads.compute_include_path_ids(reply_id,
          level: level,
          max_depth: max_depth(current_user: current_user),
          current_user: current_user
        )
  end

  @doc "For a reply page (the URL has a level), the focused reply and the depth down to which its descendants are also loaded: one max depth below it."
  def maybe_include_descendants_of(reply_id, level, context) do
    level = Types.maybe_to_integer(level, nil)

    if reply_id && level,
      do: {reply_id, level + max_depth(current_user: current_user(context))}
  end

  # the reply's ancestors are found when loading (see `Threads.list_replies/2`)
  defp include_rejoined_reply(include_path_ids, nil), do: include_path_ids

  defp include_rejoined_reply(include_path_ids, reply_id),
    do: List.wrap(include_path_ids) ++ [reply_id]

  def load_thread_assigns(socket, thread_id \\ nil, load_opts \\ []) do
    debug("load comments")
    assigns = assigns(socket)
    thread_id = thread_id || e(assigns, :thread_id, e(assigns, :object, :id, nil))

    if thread_id do
      debug("loading by thread_id")
      # debug(assigns)

      rejoined_reply_id = load_opts[:rejoined_reply_id]

      include_path_ids =
        assigns
        |> e(:include_path_ids, nil)
        |> include_rejoined_reply(rejoined_reply_id)

      include_descendants_of = e(assigns, :include_descendants_of, nil)
      thread_mode = e(assigns, :thread_mode, nil)
      sort_by = e(assigns, :sort_by, nil)
      sort_order = e(assigns, :sort_order, nil)
      showing_within = e(assigns, :showing_within, :thread)

      # TODO: use same logic as feeds preloads?
      # {preloads, postloads} =
      #   Bonfire.Social.Feeds.LiveHandler.activity_preloads_tuple_from_filters(%{
      #     sort_by: sort_by,
      #     sort_order: sort_order,
      #     showing_within: showing_within,
      #     thread_mode: thread_mode
      #   })
      preloads =
        Bonfire.Social.Feeds.LiveHandler.feed_extra_preloads_list(showing_within, thread_mode)

      max_depth = max_depth(assigns)
      current_user = current_user(assigns)

      opts = [
        current_user: current_user,
        preload: preloads,
        after: e(assigns, :after, nil),
        max_depth: max_depth,
        include_path_ids: include_path_ids,
        include_descendants_of: include_descendants_of,
        root_limit: load_opts[:root_limit],
        thread_mode: thread_mode,
        sort_by: sort_by,
        sort_order: sort_order,
        showing_within: showing_within,
        total_replies_count:
          e(assigns, :object, :replied, :total_replies_count, nil) ||
            e(assigns, :object, :replied, :direct_replies_count, nil)
      ]

      # |> debug("load_thread_assigns opts")

      with %{edges: replies, page_info: page_info} <-
             Threads.list_replies(
               thread_id,
               opts
             ) do
        reply_count = length(replies)

        # debug(replies, "queried replies")
        debug(thread_id, "loaded #{reply_count} comments for thread")

        {replies,
         [
           loading: false,
           thread_mode: thread_mode,
           sort_by: sort_by,
           sort_order: sort_order,
           page_info: page_info,
           thread_id: thread_id,
           #  include_path_ids: nil,
           depth_loaded: max_depth,
           # the focused reply's branch is loaded deeper than the rest of the page
           depth_loaded_under:
             case include_descendants_of do
               {reply_id, depth} -> %{reply_id => depth}
               _ -> nil
             end,
           rejoined_reply_id: rejoined_reply_id,
           reply_count: reply_count,
           has_replies: reply_count > 0,
           thread_boost_count:
             Bonfire.Social.Boosts.count([objects: thread_id],
               current_user: current_user
             ),
           thread_like_count:
             Bonfire.Social.Likes.count([objects: thread_id],
               current_user: current_user
             ),
           # Quote counts are disabled until their production query cost is addressed.
           # thread_quote_count:
           #   Bonfire.Social.Quotes.count([in_thread: thread_id],
           #     current_user: current_user(assigns)
           #   ),
           activity_preloads: {preloads, nil}
         ]
         |> debug("extra assigns")}
      end
    end
  end

  def send_thread_updates(
        pid \\ self(),
        thread_id,
        assigns_or_tuple,
        component \\ Bonfire.UI.Social.ThreadLive,
        opts \\ []
      )

  def send_thread_updates(pid, thread_id, {replies, assigns}, component, opts)
      when is_list(assigns) do
    thread_mode = e(assigns, :thread_mode, nil)

    if thread_mode != :flat and is_list(replies) and
         e(assigns, :reply_count, 0) > 0 do
      debug("send threaded replies to stream")

      Threads.prepare_replies_tree(
        replies,
        Keyword.merge(opts,
          thread_mode: thread_mode,
          sort_by: e(assigns, :sort_by, nil),
          sort_order: e(assigns, :sort_order, nil),
          thread_id: e(assigns, :thread_id, nil)
        )
      )
      |> {:threaded_replies, ...}
    else
      debug("send flat replies to stream")

      Bonfire.Social.Activities.prepare_subject_and_creator(replies, opts)
      |> {:replies, ...}
    end
    |> send_thread_updates(
      pid || self(),
      thread_id,
      assigns ++ [insert_stream: ...],
      component || Bonfire.UI.Social.ThreadLive,
      opts
    )
  end

  def send_thread_updates(pid, thread_id, assigns, component, _opts)
      when is_list(assigns) or is_map(assigns) do
    debug(thread_id, "Sending comments update to")

    maybe_send_update(
      component || Bonfire.UI.Social.ThreadLive,
      thread_id,
      assigns,
      pid || self()
    )
  end

  def send_thread_updates(pid, thread_id, {:error, e}, _component, _opts) do
    debug(thread_id, "Returning error instead of comments")
    assign_error(%{}, e, pid || self())
  end

  def insert_comments(socket, replies, opts \\ [])

  def insert_comments(socket, {[], assigns}, opts) do
    if opts[:reset] do
      debug(assigns, "nothing to add, but still should reset")

      socket
      |> assign_generic(assigns)
      |> insert_comments([], opts)
    else
      debug(assigns, "nothing to add")

      socket
      |> assign_generic(page_info: assigns[:page_info])

      # |> assign_generic(assigns)
    end
  end

  def insert_comments(socket, {:replies, replies}, opts) do
    debug(replies, "insert flat replies into stream")

    # e(assigns(socket), :replies, [])

    maybe_stream_insert(
      socket,
      :replies,
      replies,
      opts
    )
  end

  def insert_comments(socket, {:threaded_replies, replies}, opts) do
    debug(replies, "insert threaded replies into stream")

    socket
    |> maybe_reset_reply_generation(opts)
    |> maybe_track_time_gaps(replies, opts)
    |> track_placeholder_ids(replies, opts)
    |> maybe_stream_insert(:threaded_replies, replies, opts)
  end

  def insert_comments(socket, {:threaded_replies, replies, at}, opts) do
    insert_comments(socket, {:threaded_replies, replies}, opts ++ [at: at])
  end

  def insert_comments(socket, {replies, assigns}, opts)
      when is_list(replies) and is_list(assigns) do
    socket
    |> assign_generic(assigns)
    |> insert_comments(replies, opts)
  end

  def insert_comments(socket, replies, opts) do
    # socket
    # |> assign_generic(feed: feed_edges)

    if e(replies, :replies, nil) do
      # temp workaround for when we're not actually getting a feed but rather a list of assigns for some reason
      socket
      |> assign_generic(replies)
    else
      if e(assigns(socket), :thread_mode, nil) != :flat and is_list(replies) and
           e(assigns(socket), :reply_count, 0) > 0 do
        :threaded_replies
      else
        :replies
      end
      |> insert_comments(socket, {..., replies}, opts)
    end
  end

  # the posts shown as "not yet available" (`Threads.mark_placeholder_stubs/1`), so that when one arrives the thread is reloaded rather than inserted into (see `Bonfire.UI.Social.ThreadLive`)
  defp track_placeholder_ids(socket, replies, opts) do
    reset? = opts[:reset]

    case placeholder_ids(replies) do
      [] when not reset? ->
        socket

      ids ->
        known = if reset?, do: [], else: e(assigns(socket), :placeholder_ids, nil) || []
        assign_generic(socket, placeholder_ids: Enum.uniq(known ++ ids))
    end
  end

  defp placeholder_ids(tree) when is_list(tree) do
    Enum.flat_map(tree, fn
      {comment, children} ->
        if(e(comment, :fetch_url, nil), do: [id(comment)], else: []) ++ placeholder_ids(children)

      _ ->
        []
    end)
  end

  defp placeholder_ids(_), do: []

  defp maybe_reset_reply_generation(socket, opts) do
    if opts[:reset],
      do: assign(socket, :reply_generation, (socket.assigns[:reply_generation] || 0) + 1),
      else: socket
  end

  # Time-gap divider labels for top-level entries, computed as they're inserted into
  # the `:threaded_replies` stream (stream items render independently, so the template
  # can't compare an entry to its predecessor) and stored in `:time_gaps` keyed by
  # reply id; `:last_top_reply_date` carries the comparison across paginated batches.
  # Skipped for branch sockets (no stream — their plain lists get gaps in the
  # template), custom sorts, and `at: 0` prepends (live-pushed replies are new).
  defp maybe_track_time_gaps(socket, entries, opts) do
    assigns = assigns(socket)

    if is_list(entries) and entries != [] and
         match?(%{threaded_replies: _}, e(assigns, :streams, nil)) and
         is_nil(e(assigns, :sort_by, nil)) and
         opts[:at] != 0 do
      reset? = opts[:reset] == true

      {gaps, last_date} =
        Enum.reduce(
          entries,
          {%{}, if(reset?, do: nil, else: e(assigns, :last_top_reply_date, nil))},
          fn entry, {gaps, prev_date} ->
            reply =
              case entry do
                {reply, _children} -> reply
                reply -> reply
              end

            date = DatesTimes.date_from_pointer(reply)

            case Bonfire.UI.Social.ThreadBranchLive.time_gap_label(prev_date, date) do
              nil -> {gaps, date || prev_date}
              label -> {Map.put(gaps, id(reply), label), date || prev_date}
            end
          end
        )

      assign_generic(socket,
        time_gaps: Map.merge(if(reset?, do: %{}, else: e(assigns, :time_gaps, %{})), gaps),
        last_top_reply_date: last_date
      )
    else
      socket
    end
  end

  @doc "Deterministic DOM id for thread reply components. Shared by stream configs and `send_update` targets so PubSub updates reach branches at any depth."
  def component_id({entry, _children}, prefix), do: component_id(entry, prefix)
  def component_id(entry, prefix), do: "#{prefix}_#{id(entry)}"

  def maybe_subscribe(socket, thread_id) do
    # the `:pubsub_subscribed` assign guard below is replaced by `subscribe_once`, which guards per process rather than per socket
    # if thread_id && !e(assigns(socket), :pubsub_subscribed, nil) do
    if thread_id do
      debug(thread_id, "subscribing to live thread updates")
      PubSub.subscribe_once(thread_id, socket)

      socket
      |> assign(:pubsub_subscribed, true)
    else
      debug(
        thread_id,
        "no thread_id known, not subscribing to live thread updates"
      )

      socket
    end
  end
end
