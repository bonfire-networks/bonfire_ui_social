defmodule Bonfire.UI.Social.ThreadLive do
  use Bonfire.UI.Common.Web, :stateful_component
  import Untangle

  Settings.declare_settings_category(:discussions,
    name: l("Discussions"),
    description:
      l("How discussions are laid out and sorted, and what shows above replies in feeds"),
    parent: :content,
    order: 2
  )

  Settings.declare_settings_category(:discussions_feeds,
    name: l("In feeds"),
    parent: :discussions,
    order: 1
  )

  Settings.declare_settings_category(:discussions_threads,
    name: l("In threads"),
    parent: :discussions,
    order: 2
  )

  # `set` only re-reads the thread the visitor can already see, applying the view options from a fixed list (unknown keys are ignored), so it is what pull-to-refresh sends
  @guest_allowed_events ~w(set)
  # alias Bonfire.Fake
  #
  # alias Bonfire.Me.Users
  # alias Bonfire.UI.Me.CreateUserLive
  alias Bonfire.UI.Social.ThreadBranchLive
  alias Bonfire.UI.Social.CommentLive
  alias Bonfire.Social.Threads.LiveHandler
  # import Bonfire.Me.Integration

  prop replies, :any, default: nil
  prop class, :css_class, default: nil
  prop replies_class, :css_class, default: "bonfire-wrapper"
  prop threaded_replies, :any, default: nil
  prop page_info, :any, default: nil

  prop activity, :any, default: nil
  prop object, :any, default: nil
  prop thread_id, :any, default: nil
  prop highlight_reply_id, :any, default: nil
  prop reply_to_id, :any, default: nil
  prop include_path_ids, :any, default: nil
  prop depth_loaded, :any, default: nil
  prop include_descendants_of, :any, default: nil
  # %{reply_id => depth}: that reply's branch is loaded deeper than `depth_loaded`
  prop depth_loaded_under, :any, default: nil

  prop main_object_component_id, :any, default: nil
  # prop page, :any, default: "thread"
  prop feed_id, :any, default: nil
  # prop create_object_type, :any, default: nil
  # prop to_boundaries, :any, default: nil
  # prop to_circles, :list, default: []
  prop exclude_circles, :list, default: []
  prop current_url, :string, default: nil
  # prop smart_input_opts, :map, default: %{}
  prop participants, :any, default: nil

  prop thread_mode, :any, default: nil
  prop sort_by, :any, default: nil
  prop sort_order, :any, default: false
  prop showing_within, :atom, default: :thread
  prop hide_thread_stats, :boolean, default: false
  prop conversation, :boolean, default: false
  prop loading, :boolean, default: false

  prop activity_inception, :any, default: nil

  prop reply_count, :any, default: nil
  data thread_boost_count, :integer, default: 0
  data thread_like_count, :integer, default: 0
  data thread_quote_count, :integer, default: 0
  prop participant_count, :any, default: nil
  prop last_reply_id, :any, default: nil

  prop activity_preloads, :tuple, default: {nil, nil}

  data has_replies, :boolean, default: false

  @doc "After a reconnect, the reply that was on screen, for `ThreadPlaceTracker` to scroll back to; `nil` when it wasn't asked for"
  data rejoined_reply_id, :string, default: nil

  @doc "Whether the viewer may pin in this thread, decided once by `LiveHandler.thread_init/1` and passed to each comment; `nil` until then"
  data can_pin_in_thread, :boolean, default: nil

  # time-gap divider labels for top-level stream entries, keyed by reply id
  # (computed at insert time — stream items can't see their predecessor at render)
  data time_gaps, :map, default: %{}
  data last_top_reply_date, :any, default: nil
  data reply_generation, :integer, default: 0

  # posts shown as "not yet available" (see `LiveHandler.send_thread_updates/5`): when one arrives, the thread is reloaded rather than inserted into
  data placeholder_ids, :list, default: []

  def mount(socket) do
    {
      :ok,
      socket
      |> stream_configure(:replies, dom_id: &LiveHandler.component_id(&1, "flat"))
      |> stream(:replies, [])
      |> stream_configure(:threaded_replies, dom_id: &LiveHandler.component_id(&1, "nested"))
      |> stream(:threaded_replies, [])
    }
  end

  defp bump_reply_count(socket) do
    socket
    |> assign(has_replies: true)
    |> update(:reply_count, fn count -> (count || 0) + 1 end)
  end

  defp mark_has_replies(socket, count) when is_integer(count) and count > 0,
    do: assign(socket, has_replies: true)

  defp mark_has_replies(socket, _), do: socket

  defp insert_stream_count({:replies, items}) when is_list(items), do: length(items)
  defp insert_stream_count({:threaded_replies, items}) when is_list(items), do: length(items)
  defp insert_stream_count({:threaded_replies, items, _at}) when is_list(items), do: length(items)
  defp insert_stream_count(_), do: 0

  def update(%{insert_stream: entries} = assigns, socket) do
    debug("comments stream is being poured into")

    {:ok,
     socket
     |> assign(Map.drop(assigns, [:insert_stream]))
     # Clear both plain-assign lists so they don't re-render alongside the stream
     # (the manual-assign and stream blocks in thread_live.sface aren't exclusive).
     |> assign(replies: [], threaded_replies: [])
     |> mark_has_replies(insert_stream_count(entries))
     |> LiveHandler.insert_comments(entries, reset: assigns[:reset_stream])}
  end

  def update(
        %{replies: replies, page_info: page_info, loaded_async: loaded_async} = assigns,
        socket
      )
      when is_list(replies) and is_map(page_info) and is_binary(loaded_async) do
    debug("loading async-loaded replies")

    {:ok,
     socket
     |> assign(assigns)
     |> mark_has_replies(length(replies))}
  end

  def update(%{replies: replies, page_info: page_info} = assigns, socket)
      when is_list(replies) and is_map(page_info) do
    debug("showing passed-down replies")

    {:ok,
     socket
     |> assign(assigns)
     |> assign_new(:reply_count, fn -> length(replies) end)
     |> mark_has_replies(length(replies))
     |> LiveHandler.thread_init()}
  end

  # a post on the page as "not yet available", with the replies to it under it, has arrived. It may belong deeper in the thread, with a gap of its own above it: the thread is loaded again (resetting its stream), so everything shows where it now is
  def update(%{placeholder_filled: id}, socket) do
    if id in (e(assigns(socket), :placeholder_ids, nil) || []) do
      debug(id, "a post shown as not yet available has arrived, reloading the thread")

      {:ok, LiveHandler.load_thread_maybe_async(socket, false, true)}
    else
      {:ok, socket}
    end
  end

  def update(%{new_reply: new_reply}, socket) when is_map(new_reply) do
    debug("adding new reply")

    thread_id = e(assigns(socket), :thread_id, nil)
    current_user = current_user(socket)

    object_id =
      e(new_reply, :object, :id, nil) || e(new_reply, :activity, :object, :id, nil) ||
        e(new_reply, :id, nil)

    reply_to_id =
      e(new_reply, :replied, :reply_to_id, nil) ||
        e(new_reply, :activity, :replied, :reply_to_id, nil) ||
        e(new_reply, :reply_to_id, nil)

    debug(reply_to_id, "reply_to_idd")

    # Note: doing this here temporarily while not using pushed comment for nested threads
    permitted? =
      object_id &&
        Bonfire.Common.Needles.exists?([id: object_id],
          current_user: current_user
        )
        |> debug("double check boundary upon receiving a LivePush")

    if permitted? do
      # {:ok,
      #  socket
      #  |> LiveHandler.insert_comments(new_reply)
      # }

      # Resolve via socket OR Settings: a stateful component's `thread_mode`
      # assign can lag the user's chosen mode (parent re-render dropping the
      # prop, async load race), and the nested branch silently no-ops because
      # ThreadBranchLive isn't rendered in flat mode.
      {thread_mode, socket} = ensure_thread_mode(socket)

      if thread_mode == :flat do
        debug("flat thread")

        {:ok,
         socket
         |> LiveHandler.insert_comments({:replies, [new_reply]}, at: 0)
         |> bump_reply_count()}
      else
        debug("nested thread")

        insert = {:threaded_replies, [{new_reply, []}], 0}

        cond do
          # it is on the page as "not yet available", and is pushed while it is still being created: until its placeholder is filled it has the placeholder's type (so would show without its content) and the replies under it may be in the wrong place. The `placeholder_filled` update that follows shows it
          object_id in (e(assigns(socket), :placeholder_ids, nil) || []) ->
            debug(object_id, "a post shown as not yet available is arriving")

            {:ok, socket}

          reply_to_id == thread_id ->
            debug("top level reply")

            {:ok,
             socket
             |> LiveHandler.insert_comments(insert)
             |> bump_reply_count()}

          is_binary(reply_to_id) ->
            debug(reply_to_id, "send to branch")

            LiveHandler.send_thread_updates(
              self(),
              LiveHandler.component_id(reply_to_id, "nested"),
              [insert_stream: insert],
              ThreadBranchLive,
              current_user: current_user
            )

            {:ok, bump_reply_count(socket)}

          true ->
            # Unknown reply target (no preloaded reply_to_id): reload the thread
            # (resetting the stream) so it lands at the right nesting level once,
            # rather than guessing top-level and duplicating it on the next load.
            debug("unknown reply_to_id — reloading thread to place reply correctly")

            {:ok,
             socket
             |> bump_reply_count()
             |> LiveHandler.load_thread_maybe_async(false, true)}
        end

        # FIXME: we should inject the reply rather than reloading
        # load_comments(socket, false)
        # ^ cannot redirect in `update` so we trigger a re-query of the thread instead

        # temporary
        # activity_id = e(new_reply, :activity, :id, nil) || e(new_reply, :id, nil)

        # thread_url =
        #   if is_struct(e(assigns(socket), :object, nil)) do
        #     path(e(assigns(socket), :object, nil))
        #   else
        # "/discussion/#{thread_id}"
        #   end

        # permalink = "#{thread_url}/reply/#{activity_id}"

        # {
        #   :ok,
        #   socket
        #   |> patch_to(permalink)
        #   # |> LiveHandler.load_thread()
        # }

        # FIMXE: nesting gets messed up when replying to a reply that was added to the thread this way
        # path = (
        #   e(new_reply, :object, :replied, :path, nil)
        #   || e(new_reply, :replied, :path, nil)
        #   || e(new_reply, :activity, :replied, :path, [])
        # )
        # |> debug("path")

        # replies = [
        #   new_reply
        #   |> Map.put(:path, path)
        # ] ++ e(assigns(socket), :replies, [])

        # {:ok, socket
        #   |> assign(
        #     replies: replies,
        #     threaded_replies: Bonfire.Social.Threads.prepare_replies_tree(replies) |> debug()
        #   )
        # }
      end
    else
      {:ok, socket}
    end
  end

  def update(%{__context__: %{new_reply: new_reply}} = assigns, socket) do
    debug(new_reply, "context_reply")
    update(Map.merge(assigns, %{new_reply: new_reply}), socket)
  end

  def update(
        %{thread_mode: new_thread_mode} = assigns,
        %{assigns: %{thread_mode: thread_mode}} = socket
      )
      when new_thread_mode != thread_mode do
    debug("(re)load comments because changing thread mode")

    {:ok,
     socket
     |> assign(assigns)
     |> LiveHandler.load_thread_maybe_async(false, true)}
  end

  def update(%{thread_id: thread_id} = assigns, %{assigns: %{loaded_async: thread_id}} = socket) do
    debug("just show previously async-loaded replies for this thread")

    {:ok,
     socket
     |> assign(assigns)}
  end

  def update(%{skip_loading_comments: true} = assigns, socket) do
    debug("skip_loading_comments")

    {:ok,
     socket
     |> assign(assigns)}
  end

  def update(assigns, socket) do
    socket
    |> assign(assigns)
    |> load_comments()
  end

  defp ensure_thread_mode(socket) do
    case e(assigns(socket), :thread_mode, nil) do
      nil ->
        resolved =
          Settings.declare_and_get(
            [
              category: :discussions_threads,
              order: 1,
              name: l("Default layout"),
              description:
                l(
                  "Select the default way to view discussions (can always change in the feed controls options)"
                ),
              keywords: [l("threaded"), l("flat"), l("conversation view")],
              scopes: [:user, :instance],
              type: {:enum, [:nested, :flat]},
              labels: %{nested: l("Nested threads"), flat: l("Flat")}
            ],
            [Bonfire.UI.Social.ThreadLive, :thread_mode],
            :nested,
            assigns(socket)[:__context__]
          )

        {resolved, assign(socket, thread_mode: resolved)}

      mode ->
        {mode, socket}
    end
  end

  def load_comments(socket, show_loading? \\ true) do
    debug("Loading comments")
    {_thread_mode, socket} = ensure_thread_mode(socket)

    {:ok,
     socket
     |> update(:sort_by, fn
       nil ->
         # every option is offered, also without bonfire_ui_reactions
         Settings.declare_and_get(
           [
             category: :discussions_threads,
             order: 2,
             name: l("Default sort"),
             description:
               l(
                 "Select the default sorting options for viewing discussions (can always change in the feed controls options)"
               ),
             keywords: [l("order"), l("newest"), l("popular")],
             scopes: [:user, :instance],
             type:
               {:enum,
                [:latest_reply, :reply_count, :boost_count, :like_count, :popularity_score]},
             labels: %{
               nil => l("Chronological"),
               latest_reply: l("By latest reply"),
               reply_count: l("Amount of replies"),
               boost_count: l("Amount of boosts"),
               like_count: l("Amount of likes"),
               popularity_score: l("Popularity (combined score)")
             }
           ],
           [Bonfire.UI.Social.ThreadLive, :sort_by],
           nil,
           assigns(socket)[:__context__]
         )

       manual ->
         manual
     end)
     |> LiveHandler.thread_init()
     |> LiveHandler.load_thread_maybe_async(show_loading?)}
  end

  def handle_event(
        "set",
        attrs,
        socket
      ) do
    debug("need to reload comments so streams are updated")

    {
      :noreply,
      socket
      |> assign(replies: [])
      |> stream(:replies, [], reset: true)
      |> stream(:threaded_replies, [], reset: true)
      |> assign_view_options(attrs)
      |> LiveHandler.load_thread_maybe_async(true, true)
      # |> debug("seeet")
    }
  end

  # Only the view options offered by the thread controls can be set by the client, each from its fixed list of values.
  defp assign_view_options(socket, attrs) do
    assigns =
      Enum.reduce(attrs, %{}, fn {key, value}, acc ->
        case view_option(key, value) do
          {:ok, option, atom} ->
            Map.put(acc, option, atom)

          _ ->
            debug(key, "ignoring non-view option")
            acc
        end
      end)

    cond do
      assigns == %{} -> socket
      attrs["assign_global"] == "true" -> assign_global(socket, assigns)
      true -> assign_generic(socket, assigns)
    end
  end

  defp view_option("thread_mode", "nested"), do: {:ok, :thread_mode, :nested}
  defp view_option("thread_mode", "flat"), do: {:ok, :thread_mode, :flat}
  defp view_option("sort_by", "nil"), do: {:ok, :sort_by, nil}
  defp view_option("sort_by", "latest_reply"), do: {:ok, :sort_by, :latest_reply}
  defp view_option("sort_by", "reply_count"), do: {:ok, :sort_by, :reply_count}
  defp view_option("sort_by", "boost_count"), do: {:ok, :sort_by, :boost_count}
  defp view_option("sort_by", "like_count"), do: {:ok, :sort_by, :like_count}
  defp view_option("sort_by", "popularity_score"), do: {:ok, :sort_by, :popularity_score}
  defp view_option("sort_order", "asc"), do: {:ok, :sort_order, :asc}
  defp view_option("sort_order", "desc"), do: {:ok, :sort_order, :desc}
  defp view_option(_key, _value), do: :error
end
