defmodule Bonfire.UI.Social.ActivityLive do
  use Bonfire.UI.Common.Web, :stateful_component
  use Untangle

  alias Bonfire.Social.Activities
  # alias Bonfire.Data.Social.Activity
  alias Bonfire.Social.Feeds.LiveHandler

  # Groupings of `Bonfire.Social.Activities.experienced_as/2` answers that this component renders alike, declared in `bonfire_social`'s config. Compile-time, since a guard cannot hold a config call, so changing a family means a rebuild
  @reply_verbs Application.compile_env(:bonfire, [:verb_families, :reply]) || [:reply, :respond]
  @create_verbs Application.compile_env(:bonfire, [:verb_families, :create]) || [:create, :write]
  @react_verbs Application.compile_env(:bonfire, [:verb_families, :react]) || [:like, :react]
  @simple_verbs Application.compile_env(:bonfire, [:verb_families, :simple_action]) || []
  @react_or_simple_verbs @react_verbs ++ @simple_verbs
  # @react_or_reply_verbs @react_verbs ++ @reply_verbs
  @create_or_reply_verbs @create_verbs ++ @reply_verbs

  prop activity, :any, default: nil
  prop activity_id, :string, default: nil
  prop object, :any, default: nil
  prop object_id, :string, default: nil
  prop object_type, :any, default: nil

  # the verb the activity was stored as, and what it was for whoever is reading it (`Bonfire.Social.Activities.experienced_as/2`). Both atoms: the word is computed where it prints, by `Activities.experience_display/2`, so nothing downstream holds a string to compare
  prop verb, :atom, default: nil
  prop verb_default, :string, default: nil
  prop experienced_as, :atom, default: nil
  prop date_ago, :any, default: nil
  prop feed_id, :any, default: nil
  prop feed_name, :any, default: nil
  prop activity_component_id, :any, default: nil
  prop parent_id, :any, default: nil
  prop activity_inception, :any, default: nil
  prop activity_prepared, :atom, default: nil
  prop viewing_main_object, :boolean, default: false
  prop showing_within, :any, default: nil
  prop highlight_activity_id, :any, default: nil
  prop hide_reply, :boolean, default: false
  prop class, :string, required: false, default: ""
  prop thread_id, :string, default: nil
  prop thread_object, :any, default: nil
  prop thread_url, :string, default: nil
  prop thread_title, :string, default: nil
  prop thread_mode, :any, default: nil

  @doc "Whether the viewer may pin in this reply's thread (`:pin` on it), decided once by `Bonfire.UI.Social.ThreadLive` and passed to each comment"
  prop can_pin_in_thread, :boolean, default: false
  prop thread_level, :any, default: nil
  prop current_url, :string, default: nil
  prop permalink, :string, default: nil
  prop participants, :any, default: nil
  prop object_boundary, :any, default: :skip_boundary_preload
  prop cw, :any, default: nil
  prop emoji, :any, default: nil

  @doc "Re-check the viewer may see this card, in one batch with the other cards (`Bonfire.Boundaries.LiveHandler.maybe_check_boundaries/2`): `true` for `:read`, or the list of verbs to check, eg. `[:see, :read]` for a widget showing cached content, so authors the viewer silenced are dropped."
  prop check_object_boundary, :any, default: false

  @doc "When the viewer may not see this card, show the restricted content placeholder (if enabled), or `false` to render nothing (an empty `hidden` root), eg. in a widget."
  prop show_restricted, :boolean, default: true
  prop is_remote, :any, default: nil
  prop show_minimal_subject_and_note, :any, default: false
  prop hide_activity, :any, default: nil
  prop i, :integer, default: nil
  prop object_type_readable, :string, default: nil
  prop reply_count, :any, default: nil
  prop reply_to, :any, default: nil
  prop published_in, :any, default: nil
  prop labelled, :any, default: nil
  prop subject_user, :any, default: nil
  prop peered, :any, default: nil
  prop hide_actions, :any, default: false
  prop activity_preloads, :tuple, default: {nil, nil}
  prop custom_preview, :any, default: nil
  prop custom_actions, :any, default: nil
  prop quotes, :list, default: []
  prop hashtags, :list, default: []
  prop autoplay, :any, default: nil

  data widget_interactive?, :boolean, default: false
  data published_in_placement, :atom, default: :hidden
  data published_in_path, :any, default: nil
  data reply_context?, :boolean, default: false

  def update_many(assigns_sockets) do
    assigns_sockets
    |> LiveHandler.activity_update_many(caller_module: __MODULE__)
    |> debug("activity_updated_many")
    |> Enum.map(fn
      {assigns, socket} ->
        maybe_update(assigns, socket)
        # the parent may switch these on an entry it already showed (eg. a feed going from one entry per thread to every post drops the discussion footer), but the `maybe_update/2` clauses for a prepared entry keep only some assigns (eg. just `object_boundary`, which every feed update carries), so take them here whenever the parent sends them; updates that don't send them (eg. async preloads) leave them as they were
        |> assign(Map.take(assigns, [:custom_actions]))

      socket ->
        maybe_update(assigns(socket), socket)
    end)
  end

  defp debug_i(i, activity_inception), do: i || "inception-from-#{activity_inception}"

  def maybe_update(%{activity_remove: true}, socket) do
    remove(socket)
  end

  def maybe_update(
        %{preloaded_async_activities: preloaded_async_activities, activity: activity} = assigns,
        %{assigns: %{activity_prepared: true}} = socket
      )
      when is_map(activity) and preloaded_async_activities == true do
    debug(
      "Activity ##{debug_i(assigns(socket)[:activity_id], assigns(socket)[:activity_inception])} prepared already, just assign updated activity"
    )

    # debug(assigns)

    assign(
      socket,
      activity: if(is_map(activity), do: Map.delete(activity, :object)),
      object: e(activity, :object, nil)
    )
    |> maybe_update_some_assigns(assigns, [])
  end

  def maybe_update(
        %{update_activity: true} = assigns,
        socket
      ) do
    debug("Activity - assigns with `update_activity` so we update them")

    socket
    |> assign(assigns)
    |> maybe_update_some_assigns(assigns, [])
  end

  def maybe_update(
        %{object_boundary: object_boundary} = _assigns,
        %{assigns: %{activity_prepared: true}} = socket
      )
      when not is_nil(object_boundary) do
    debug(
      "Activity ##{debug_i(assigns(socket)[:activity_id], assigns(socket)[:activity_inception])} prepared already, just assign object_boundary"
    )

    socket
    |> assign(object_boundary: object_boundary)
  end

  def maybe_update(assigns, %{assigns: %{activity_prepared: true}} = socket) do
    debug(
      "Activity ##{debug_i(assigns[:activity_id] || assigns(socket)[:activity_id], assigns[:activity_inception] || assigns(socket)[:activity_inception])} prepared already"
    )

    # FYI: assigning blindly here causes problems
    socket
    |> maybe_update_some_assigns(assigns, [])
  end

  def maybe_update(assigns, socket) do
    debug(
      "Activity ##{debug_i(assigns[:activity_id] || assigns(socket)[:activity_id], assigns[:activity_inception] || assigns(socket)[:activity_inception])} not prepared, do so now"
    )

    socket
    |> assign(prepare_assigns(assigns) |> assigns_clean())
  end

  def maybe_update_some_assigns(socket \\ nil, assigns, extras) do
    socket
    |> assign(prepare_mutable_assigns(socket, assigns, extras) |> assigns_clean())
  end

  @doc """
  Gets the actor represented by an activity for display and locality checks.

  Quote requests store the quote post as their activity subject, so their actor is the creator of that post.

  ## Examples

      iex> activity = %{edge: %{subject: %{created: %{creator: %{id: "quoter"}}}}}
      iex> Bonfire.UI.Social.ActivityLive.get_activity_actor(:quote_request, activity)
      %{id: "quoter"}

      iex> Bonfire.UI.Social.ActivityLive.get_activity_actor(:like, %{subject: %{id: "liker"}})
      %{id: "liker"}
  """
  def get_activity_actor(:quote_request, activity) do
    e(activity, :edge, :subject, :created, :creator, nil) || e(activity, :subject, nil)
  end

  def get_activity_actor(_experience, activity), do: e(activity, :subject, nil)

  # can locality be decided without a mid-render preload? (loaded-nil = local, like `AdapterUtils.is_local?`)
  defp peered_loaded?(%{character: %{peered: peered}} = subject),
    do: Ecto.assoc_loaded?(peered) or peered_loaded?(Map.delete(subject, :character))

  defp peered_loaded?(%{peered: peered}), do: Ecto.assoc_loaded?(peered)
  defp peered_loaded?(_), do: false

  defp prepare_mutable_assigns(socket \\ %{}, assigns, extras)

  defp prepare_mutable_assigns(
         %Phoenix.LiveView.Socket{assigns: socket_assigns},
         assigns,
         extras
       ),
       do: prepare_mutable_assigns(socket_assigns, assigns, extras)

  defp prepare_mutable_assigns(socket_assigns, assigns, extras) do
    activity =
      (assigns[:activity] || socket_assigns[:activity])
      |> debug("the activity")

    object = assigns[:object] || e(activity, :object, nil) || socket_assigns[:object]

    showing_within =
      case e(assigns, :showing_within, nil) do
        nil -> e(socket_assigns, :showing_within, nil)
        existing -> existing
      end || :feed

    verb = extras[:verb] || Activities.verb_slug(activity)

    current_user = current_user(assigns)

    experienced_as =
      extras[:experienced_as] ||
        prepare_experience(activity, e(assigns, :verb_default, nil), current_user)

    activity_actor = get_activity_actor(experienced_as, activity)

    # `is_remote`/`peered` describe the *object*, so a remote actor boosting a local post must not flag it as remote: creator info comes from the object only (the boost/like activity's own `:created` is the booster's; created-less objects like Media carry a direct `:creator`)
    object_created = e(object, :created, nil)
    object_creator = e(object_created, :creator, nil) || e(object, :creator, nil)

    object_creator_id =
      e(object_created, :creator_id, nil) || e(object, :creator_id, nil) || id(object_creator)

    locality_subject =
      cond do
        # the actor authored the object
        not is_nil(object_creator_id) and object_creator_id == id(activity_actor) ->
          activity_actor

        peered_loaded?(object_creator) ->
          object_creator

        # creator differs from the actor but isn't classifiable without a preload: assume local rather than borrow the actor's locality
        not is_nil(object_creator_id) or experienced_as in @react_or_simple_verbs ->
          :unclassified

        # no separate creator info: the actor (or `subject_user` below) speaks for the object
        true ->
          activity_actor
      end

    peered =
      e(object, :peered, nil) ||
        if(id(object) == id(activity), do: e(activity, :peered, nil)) ||
        case locality_subject do
          %{} = subject -> e(subject, :character, :peered, nil) || e(subject, :peered, nil)
          _ -> nil
        end

    is_remote_computed =
      if is_nil(peered) and locality_subject == :unclassified do
        false
      else
        !Bonfire.Social.is_local?(
          peered ||
            if(is_map(locality_subject), do: locality_subject) ||
            e(assigns, :subject_user, nil) ||
            e(socket_assigns, :subject_user, nil),
          false
        )
      end

    published_in =
      if(showing_within not in [:smart_input, :pinned],
        do: maybe_published_in(debug(activity, "accct"), verb) |> debug("maybppp")
      )

    [
      showing_within: showing_within,
      verb: verb,
      experienced_as: experienced_as,
      thread_mode:
        case e(assigns, :thread_mode, nil) do
          nil -> e(socket_assigns, :thread_mode, nil)
          existing -> existing
        end,
      published_in: published_in,
      labelled: maybe_labelled(activity, verb),
      peered: peered,
      is_remote:
        (assigns[:is_remote] ||| socket_assigns[:is_remote] ||| is_remote_computed)
        |> debug("is_remote"),
      thread_title:
        e(assigns, :thread_title, nil) || e(socket_assigns, :thread_title, nil) ||
          e(extras[:thread], :named, :name, nil) ||
          e(activity, :replied, :thread_named, :name, nil) ||
          e(activity, :named, :name, nil) ||
          e(object, :named, :name, nil),
      hide_actions:
        case e(assigns, :hide_actions, nil) || e(socket_assigns, :hide_actions, nil) do
          nil ->
            (!(e(assigns, :viewing_main_object, nil) ||
                 e(socket_assigns, :viewing_main_object, nil)) and
               Settings.get(
                 [
                   Bonfire.UI.Social.Activity.ActionsLive,
                   showing_within,
                   :hide_until_hovered
                 ],
                 nil,
                 current_user || current_user(socket_assigns)
               )) && "until_hovered"

          hide_actions ->
            hide_actions
        end
    ]

    # |> debug("sooaa")
  end

  # def assigns_from_activity(activity) do
  #   # TODO: use this also in `prepare_assigns` to avoid duplication
  #   %{
  #     activity: if(is_map(activity), do: Map.drop(activity, [:object])),
  #     object: e(activity, :object, nil),
  #     # object_type: Types.object_type(list_of_activities[component.object_id]) || component.object_type
  #     published_in: maybe_published_in(activity, nil),
  #     is_remote:
  #         (e(activity, :peered, nil) != nil or
  #            e(activity, :object, :peered, nil) != nil),
  #     thread_title:
  #        e(activity, :replied, :thread, :named, :name, nil)
  #   }
  # end

  @doc """
  Returns common modal_assigns for thread preview modals, computing thread position
  so callers can concatenate their own unique assigns on top.
  """
  def thread_preview_modal_assigns(thread_id, object_id, activity_id, activity, object, reply_to) do
    top_of_thread? = is_nil(thread_id) or thread_id == (object_id || activity_id)

    reply_to_top_of_thread? =
      not is_nil(thread_id) and thread_id == e(reply_to, :object, :id, nil)

    conversation? =
      Bonfire.Social.Objects.LiveHandler.conversation?(object || e(activity, :object, nil))

    [
      thread_id: thread_id,
      object_id: thread_id || object_id,
      reply_id: object_id,
      include_path_ids:
        e(e(activity, :replied, nil) || e(object, :replied, nil), :path, []) ++ [object_id],
      show: true,
      loaded: true,
      hide_actions: false,
      label: "",
      showing_within: :thread,
      page_title_context:
        Bonfire.UI.Social.Activity.PublishedInLive.page_title_context(
          maybe_published_in(activity, nil)
        ),
      # rendered in the preview's header by PreviewContentLive
      page_header_aside:
        if(Bonfire.Social.Objects.LiveHandler.thread_bell?(object || e(activity, :object, nil)),
          do:
            Bonfire.Social.Objects.LiveHandler.thread_bell_aside(
              thread_id || object_id,
              "preview_thread_bell"
            ),
          else: []
        ),
      modal_component: Bonfire.UI.Social.ObjectThreadLive,
      # a direct message previews as a conversation, as its page does (`Bonfire.Social.Objects.LiveHandler.conversation?/1`): the header title, and no boost and like counts
      conversation: conversation?,
      activity_type: if(conversation?, do: l("Conversation")),
      modal_component_stateful?: true,
      check_object_boundary: true,
      # ^ enable stateful and boundary check for thread preview modal so that the user cannot read something they are allowed to see/discover but not allowed to read
      # modal_component_stateful?: not top_of_thread? and not reply_to_top_of_thread?,
      # check_object_boundary: not top_of_thread? and not reply_to_top_of_thread?,
      activity_inception: "preview",
      object:
        cond do
          top_of_thread? -> object
          reply_to_top_of_thread? -> e(reply_to, :object, nil)
          true -> nil
        end,
      activity:
        cond do
          top_of_thread? -> activity
          reply_to_top_of_thread? -> e(reply_to, :activity, nil)
          true -> nil
        end,
      replies:
        cond do
          top_of_thread? ->
            nil

          reply_to_top_of_thread? ->
            [%{id: "preview-comment", activity: Map.put(activity, :object, object)}]

          true ->
            [
              %{
                id: "preview-comment-reply_to",
                activity:
                  Map.put(e(reply_to, :activity, %{}), :object, e(reply_to, :object, nil)),
                replies: [
                  %{
                    id: "preview-comment-reply",
                    activity:
                      Map.put(if(is_map(activity), do: activity, else: %{}), :object, object)
                  }
                ]
              }
            ]
        end
    ]
  end

  def remove(socket) do
    assign(
      socket,
      hide_activity: "all",
      activity: %{},
      object: %{}
    )
  end

  @decorate time()
  def prepare_assigns(assigns)

  def prepare_assigns(%{activity: _, object: %{}} = assigns) do
    do_prepare_assigns(assigns)
  end

  def prepare_assigns(%{activity: %{object: object} = activity, object: nil} = assigns)
      when not is_nil(object) do
    debug(
      "Activity ##{debug_i(assigns[:activity_id] || id(assigns[:activity]), assigns[:activity_inception])} prepare_assigns activity with object in assoc"
    )

    Map.put(assigns, :object, object)
    |> Map.put(:activity, Map.delete(activity, :object))
    |> do_prepare_assigns()
  end

  def prepare_assigns(%{activity: %{object: object} = activity} = assigns)
      when not is_nil(object) do
    assigns
    |> Map.put(:object, object)
    |> Map.put(:activity, Map.delete(activity, :object))
    |> do_prepare_assigns()
  end

  def prepare_assigns(assigns), do: Map.put(assigns, :activity_prepared, :skipped)

  @doc """
  The loaded thread when there is one, as `prepare_assigns` builds its URL from it, else the page's thread id. The reply's own `thread_id` column is never used: a root the viewer can't read isn't loaded, and its id isn't named.

      iex> Bonfire.UI.Social.ActivityLive.thread(%{thread_object: %{id: "given"}, thread_id: "page"}, %{thread_id: "own"})
      %{id: "given"}

      iex> Bonfire.UI.Social.ActivityLive.thread(%{thread_id: "page"}, %{thread_id: "own"})
      "page"

      iex> Bonfire.UI.Social.ActivityLive.thread(%{thread_id: "page"}, nil)
      "page"
  """
  def thread(assigns, replied) do
    e(assigns, :thread_object, nil) || e(replied, :thread, nil) || e(assigns, :thread_id, nil)
  end

  defp do_prepare_assigns(%{activity: activity, object: object} = assigns)
       when not is_nil(object) do
    activity_inception = e(assigns, :activity_inception, nil)

    # debug("Activity ##{debug_i(assigns[:activity_id], activity_inception)} preparation started")
    # debug(assigns, "initial assigns")

    # debug(object, "object")

    verb = Activities.verb_slug(activity)

    experienced_as =
      prepare_experience(activity, e(assigns, :verb_default, nil), current_user(assigns))

    replied =
      e(activity, :replied, nil) ||
        e(object, :replied, nil)
        |> debug("areplied")

    thread_level = e(assigns, :thread_level, nil) || length(e(replied, :path, []))

    thread = thread(assigns, replied)

    show_reply_to? = show_reply_to?(experienced_as, activity, assigns[:showing_within])

    reply_to = if show_reply_to?, do: prepare_reply_to(replied || activity)

    object_type =
      assigns[:object_type] || Types.object_type(object)

    object_type =
      cond do
        # Article is a first-class type now, so `Types.object_type/1` already returns it —
        # just normalise to the `:article` atom the activity pipeline keys off of below.
        !reply_to and object_type == Bonfire.Articles.Article -> :article
        true -> object_type
      end
      |> debug("object_type!!")

    object_type_readable =
      assigns[:object_type_readable] ||
        cond do
          object_type == Bonfire.Data.Social.Post and not is_nil(reply_to) ->
            l("comment")

          object_type == :article ->
            lc("object", "article", [], :bonfire_articles)

          true ->
            Types.object_type_display(object_type)
        end

    thread_id = id(thread)
    # debug(thread, "thread")
    thread_url =
      e(assigns, :thread_url, nil) ||
        if not is_nil(thread) do
          if is_struct(thread) do
            path(thread, [], preload_if_needed: false)
          else
            "/discussion/#{thread_id}"
          end
        end

    # debug(activity, "theactivity")

    object_id = id(object)
    a_id = id(activity) || object_id
    o_id = object_id || a_id

    # Guard against using the page-level thread context when the activity actually
    # belongs to a different thread (e.g. quoted/embedded references) — that would
    # build /post/<wrong_thread>/reply/N/<this_object> which navigates to an unrelated OP.
    activity_thread_id =
      e(replied, :thread_id, nil) || id(e(replied, :thread, nil))

    current_url =
      (assigns[:current_url] || current_url(assigns[:__context__]))
      |> debug("activity_current_url")

    object_permalink =
      cond do
        thread_url && thread_id != o_id &&
            (is_nil(activity_thread_id) || activity_thread_id == thread_id) ->
          if thread_level != 0 do
            "#{thread_url}/reply/#{thread_level}/#{o_id}"
          else
            "#{thread_url}/reply/#{o_id}"
          end

        true ->
          path(object, [], preload_if_needed: false)
      end

    # permalink = if object_permalink == current_url, do: "", else: object_permalink
    permalink =
      cond do
        # an ask (to follow, join or quote) opens where it can be accepted or declined, not at its object, which for a follow ask is the reader themselves
        experienced_as in [:follow_request, :join_request, :quote_request, :request] ->
          "/notifications/requests"

        object_permalink == current_url ->
          ""

        true ->
          object_permalink
      end

    # |> debug()

    activity_component_id =
      Enums.id(assigns) || assigns[:activity_component_id] ||
        deterministic_dom_id(
          __MODULE__,
          a_id || "no-activity-id",
          activity_inception,
          e(assigns, :parent_id, nil)
        )

    {quotes, hashtags} = Bonfire.Social.Tags.tags_quotes_and_hashtags(activity)

    assigns
    |> prepare_mutable_assigns(
      verb: verb,
      experienced_as: experienced_as,
      thread: thread
    )
    |> Enum.into(debug(assigns, "original passed assigns"))
    |> Map.merge(%{
      activity_prepared: true,
      activity_id: a_id || "no-activity-id",
      object_id: o_id || "no-object-id",
      activity_component_id: activity_component_id,
      reply_to: reply_to,
      object_type: object_type,
      object_type_readable: object_type_readable,
      # unit: :minute
      # NOTE: skip narrow format which gives odd results in some languages
      # a notification is dated by when it happened (the like, the boost), since the list is in that order; elsewhere a row is dated by its object, so a boost shows when the post was written
      date_ago:
        DatesTimes.date_from_now(
          if(e(assigns, :showing_within, nil) == :notifications, do: a_id, else: object_id),
          format: :short
        ),
      verb: verb,
      experienced_as: experienced_as,
      permalink: permalink,
      thread_url: thread_url,
      current_url: current_url,
      thread_id: thread_id,
      thread_level: thread_level,
      quotes: quotes,
      hashtags: hashtags,
      cw:
        if e(assigns, :activity_inception, nil) do
          # This may be a reply_to, calculate CW based on reply_to data structure
          sensitive?(activity)

          # || e(object, :summary, nil) != nil  <-- summary is not a replacement for CW now that we include article objects
        else
          # For regular activities, calculate CW normally
          e(assigns, :cw, nil) ||
            sensitive?(activity)

          #  || e(object, :post_content, :summary, nil) != nil <-- summary is not a replacement for CW now that we include article objects
        end,
      reply_count: e(replied, :nested_replies_count, 0) + e(replied, :direct_replies_count, 0),
      parent_id:
        "#{activity_component_id}_#{e(assigns, :showing_within, nil)}_#{activity_inception}"
    })

    # |> debug("Activity preparation done")
  end

  defp do_prepare_assigns(assigns), do: Map.put(assigns, :activity_prepared, :skipped)

  @doc """
  What the activity was, for the person being shown it, as an atom.

  `recipient` because that decides it: the same post is a mention of the person it names and an ordinary post to everybody else. The wording comes later, from `Activities.experience_display_name/2`, so nothing here compares a word to work out what happened, which is what `verb_maybe_modify/2` did and what cannot work in a language whose word for "Create" is not "Create".
  """
  def prepare_experience(activity, fallback \\ nil, recipient \\ nil) do
    Activities.experienced_as(activity, recipient) || maybe_to_atom!(fallback) || :create
  end

  # defp derive_verb_from_table_id(%{table_id: "300STANN0VNCERESHARESH0VTS"}), do: "Boost"
  # defp derive_verb_from_table_id(%{table_id: "61KESLYKL1KE1Y0VL1KESTH1S"}), do: "Like"
  # defp derive_verb_from_table_id(_), do: nil

  defp sensitive?(activity) do
    case Map.get(activity, :sensitive) do
      nil ->
        false

      %Ecto.Association.NotLoaded{} ->
        # Default to nil when sensitive field is not preloaded
        # This can happen for guest/HTTP renders where preloads differ
        warn(activity, "Sensitive field not preloaded for activity")

        nil

      %{is_sensitive: is_sensitive} when is_boolean(is_sensitive) or is_nil(is_sensitive) ->
        is_sensitive

      bool when is_boolean(bool) ->
        bool

      other ->
        err(other, "Sensitive assoc returned something unexpected")
        nil
    end
  end

  # search results stand alone: a matching reply shows without the post it answers
  defp show_reply_to?(_experience, _activity, :search), do: false

  defp show_reply_to?(experience, activity, _showing_within),
    do: show_reply_to?(experience, activity)

  # Reply context is computed for reply verbs, but also when a group/topic boosts a reply
  # into feeds (posts in groups reach feeds as the category's auto-boost, a boost with
  # the category as subject) — otherwise a boosted reply renders with no parent at all.
  defp show_reply_to?(experience, _activity) when experience in @reply_verbs, do: true

  defp show_reply_to?(:boost, %{subject: %{table_id: "2AGSCANBECATEG0RY0RHASHTAG"}}),
    do: true

  # a mention can sit on a reply, and what it answers is part of reading it: the mention is what the activity was for this person, while the parent is what the activity is
  defp show_reply_to?(:mention, activity),
    do:
      not is_nil(
        e(activity, :replied, :reply_to_id, nil) || e(activity, :replied, :reply_to, nil)
      )

  defp show_reply_to?(_, _), do: false

  def maybe_published_in(%{subject: %{table_id: "2AGSCANBECATEG0RY0RHASHTAG"} = subject}, :boost) do
    subject
  end

  def maybe_published_in(%{tree: %{parent: %{id: _} = parent}}, _) do
    parent
    |> debug("maybe_published_in: matched tree.parent")
  end

  def maybe_published_in(%{tree: %{parent_id: parent_id}}, _) when is_binary(parent_id) do
    parent_id
    |> debug("maybe_published_in: matched tree.parent_id")
  end

  def maybe_published_in(none, verb) do
    debug(none, "maybe_published_in: no match for verb=#{verb}")
    nil
  end

  @doc """
  Whether an activity exposes publication context, and its fallback placement: `:chained` in boost attribution, `:standalone` above the post, or `:hidden`.

  Shared by both subject components. Stream displays visible context beside the author when available; Typographic uses the fallback placement. Both representations remain in the DOM because presets switch client-side. Only a person's boost chains; a group auto-boost keeps the standalone fallback and suppresses its redundant boost attribution.
  """
  def published_in_placement(assigns, subject_id) do
    published_in = assigns[:published_in]

    cond do
      is_nil(published_in) ->
        :hidden

      assigns[:viewing_main_object] || assigns[:activity_inception] ->
        :hidden

      # the card renders no body of its own, so there's nowhere for the context to sit
      not is_nil(assigns[:custom_preview]) or assigns[:hide_activity] == "all" ->
        :hidden

      published_in_implied?(assigns, published_in) ->
        :hidden

      is_nil(Bonfire.UI.Social.Activity.PublishedInLive.context_label(published_in)) ->
        :hidden

      chain_published_in?(assigns, published_in, subject_id) ->
        :chained

      true ->
        :standalone
    end
  end

  # a group's page also carries its topics' posts (`Categories.group_feed_ids/2` lists the group's own feed first), so there only the page's own context is implied, and a topic post keeps its row
  defp published_in_implied?(%{showing_within: showing_within} = assigns, published_in)
       when showing_within in [:group, :topic] do
    case {List.first(List.wrap(assigns[:feed_id])), e(published_in, :character, nil)} do
      {nil, _} -> true
      # can't tell which feeds the context owns without a DB round-trip, so trust the page
      {_, character} when not is_map(character) -> true
      {feed_id, character} -> owns_feed?(published_in, character, feed_id)
    end
  end

  defp published_in_implied?(assigns, published_in) do
    # already the feed we're looking at
    Bonfire.UI.Social.Activity.PublishedInLive.published_in_implied_by_context?(
      assigns[:showing_within]
    ) or
      id(published_in) == assigns[:feed_id]
  end

  defp owns_feed?(context, character, feed_id) do
    feed_id in [
      id(context),
      e(character, :outbox_id, nil),
      e(character, :inbox_id, nil),
      e(character, :notifications_id, nil)
    ]
  end

  defp chain_published_in?(assigns, published_in, subject_id) do
    # inside a group or topic `SubjectMinimalLive.hide_boost_reason?/4` hides the attribution line, so a topic's chip chained onto it would vanish with it
    assigns[:verb] == :boost and id(published_in) != subject_id and
      Bonfire.UI.Social.Activity.PublishedInLive.chainable_context?(assigns[:showing_within]) and
      not Bonfire.UI.Social.Activity.PublishedInLive.published_in_implied_by_context?(
        assigns[:showing_within]
      ) and
      assigns[:hide_activity] != "subject"
  end

  def maybe_labelled(%{labelled: %{subject: %{} = label} = _labelled}, _) do
    label
  end

  def maybe_labelled(%{labelled: %{id: _} = labelled}, _) do
    labelled
  end

  def maybe_labelled(%{subject: %{table_id: "2AGSCANBECATEG0RY0RHASHTAG"} = subject}, :label) do
    subject
  end

  def maybe_labelled(_none, _verb) do
    # debug(none, "none for #{verb}")
    nil
  end

  @doc "Where an email row leads, at an address an inbox can load. Worked out here rather than by the caller, since a nested row (a quote request's quoted post) is prepared on its own, with a path."
  def email_link(assigns), do: Bonfire.UI.Common.SEOImage.absolute_url(assigns[:permalink])

  @doc "The avatar of whoever did it (`get_activity_actor/2`), for an email row, at an address an inbox can load."
  def email_avatar(assigns) do
    assigns[:experienced_as]
    |> get_activity_actor(assigns[:activity])
    |> Bonfire.Common.Media.avatar_url()
    |> Bonfire.UI.Common.SEOImage.absolute_url()
  end

  @doc """
  The activity as `format` ("mjml" or "text"): each of its components rendered through its own email template, for `activity_live.mjml.heex` and `activity_live.text.eex` to join up.

  The components are the ones the page would show in the same place (`showing_within`), so an email of a notification is the notifications row it came from. A component with no template in this format (a post's buttons and menus) is left out.
  """
  def email_parts(assigns, format) do
    activity_components(
      assigns[:activity],
      assigns[:experienced_as],
      assigns[:object],
      assigns[:object_type],
      assigns[:activity_inception],
      assigns[:showing_within],
      assigns[:viewing_main_object],
      assigns[:thread_mode],
      assigns[:thread_id],
      assigns[:thread_title],
      assigns[:activity_component_id],
      assigns[:subject_user],
      assigns[:reply_to],
      assigns[:quotes] || [],
      # an email only goes to whom the fan-out found may see and read it (`Boundaries.permitted_users/3` in `Bonfire.Notify.FanOut`)
      can_read: true
    )
    |> Enum.flat_map(fn {component, component_assigns} ->
      # a component the page shows but an email cannot (its buttons and menus) has no template, and is left out without a warning; one that has a template and fails is reported by `maybe_apply/3`
      # once the component is loaded, the name of a template it has is an atom
      with true <- Code.ensure_loaded?(component),
           template when not is_nil(template) <-
             Bonfire.Common.Types.maybe_to_atom!(
               "#{filename_for_module_template(component)}_#{format}"
             ),
           true <- function_exported?(component, template, 1),
           rendered when not is_nil(rendered) <-
             maybe_apply(component, template, [Map.merge(assigns, component_assigns || %{})],
               fallback_return: nil
             ) do
        [rendered]
      else
        _ -> []
      end
    end)
  end

  def activity_components(
        activity,
        experience,
        object_override,
        showing_within
      ) do
    object = object_override || e(activity, :object, nil)

    replied =
      e(activity, :replied, nil) ||
        e(object, :replied, nil)

    thread = e(replied, :thread, nil)

    reply_to =
      if show_reply_to?(experience, activity, showing_within),
        do: prepare_reply_to(replied || activity)

    activity_components(
      activity,
      experience,
      object,
      Types.object_type(object),
      false,
      showing_within,
      false,
      nil,
      id(thread),
      nil,
      nil,
      nil,
      reply_to,
      []
    )
  end

  def activity_components(
        activity,
        experience,
        object,
        object_type,
        activity_inception,
        showing_within,
        viewing_main_object,
        thread_mode,
        thread_id,
        thread_title,
        activity_component_id,
        subject_user,
        reply_to,
        quotes,
        opts \\ []
      ) do
    # one the viewer may find but not read shows its name and summary, never its body or media, whatever its type. Fails closed: the caller says when they may (`can_read?/2`)
    can_read? = opts[:can_read] == true

    # its text matches keywords the viewer hides behind a warning (`object_boundary.hide_content: :warn`): shown as usual, closed behind "Hidden by filters", its media, quotes and hashtags hidden until opened. (`:reject`, hidden completely, never gets here: `render/1` has its own clause)
    warn? = opts[:hide_content] == :warn
    cw = opts[:cw] || warn?

    # the media its body places and the body cut there, found once for both the attachment list and the note's body
    # not for a quote request, which shows neither the quoted post's body nor its attachments here: the quoted post is its own `ActivityLive`, which finds them
    inline =
      if can_read? and experience != :quote_request,
        do: split_inline_media(activity, object, opts[:remote_media_scope])

    {primary_image, attachments_component} =
      cond do
        # Replaced by the `:warn` and `:reject` verdicts: a match is no longer shown as a placeholder
        # hide_content? ->
        #   {nil, []}

        can_read? ->
          primary_image_and_component_maybe_attachments(
            object_type,
            activity,
            object,
            inline,
            viewing_main_object
          )

        # of its media, only the one flagged as its primary image (a cover), whatever its type
        true ->
          {Bonfire.Social.RestrictedContent.preview(activity, object).primary_image, []}
      end

    object_components =
      cond do
        experience == :quote_request ->
          []

        # Replaced by the `:warn` and `:reject` verdicts: a match is no longer shown as a placeholder
        # hide_content? ->
        #   [
        #     {Bonfire.UI.Social.Activity.NoteLive,
        #      %{
        #        object:
        #          Map.put(object || %{}, :post_content, %Bonfire.Data.Social.PostContent{
        #            html_body: l("[Content blocked by filters]")
        #          }),
        #        cw: false,
        #        # translating loads the post itself
        #        translatable: false
        #      }}
        #   ]

        not can_read? ->
          [
            {Bonfire.UI.Social.RestrictedContentLive,
             %{object: object, primary_image: primary_image}}
          ]

        true ->
          # component_object(object, object_type, %{primary_image: primary_image})
          component_object(object, object_type, %{
            primary_image: primary_image,
            viewing_main_object: viewing_main_object,
            inline_media: inline[:inline_media],
            body_parts: inline[:parts]
          })
      end

    note? =
      Enum.any?(object_components, fn
        {Bonfire.UI.Social.Activity.NoteLive, _} -> true
        Bonfire.UI.Social.Activity.NoteLive -> true
        _ -> false
      end)

    # an article's card shows no body, and a poll has its own button for it
    opens_body? =
      note? or (object_type == :article and showing_within == :thread and viewing_main_object)

    media_in_body = if opens_body?, do: inline[:inline_media]

    media_count =
      if cw, do: count_media_behind_warning(attachments_component, media_in_body, primary_image)

    # Show CW button at activity level when NoteLive isn't in the component list
    # (e.g., media-only posts with no text body)
    cw_fallback =
      if can_read? and !!cw and not note? do
        [
          {Bonfire.UI.Social.Activity.CWLive,
           %{
             cw: cw,
             activity_component_id: activity_component_id,
             caption:
               Bonfire.UI.Social.Activity.NoteLive.reply_parent?(
                 activity_inception,
                 showing_within
               ),
             label: if(warn?, do: l("Hidden by filters")),
             media_count: media_count,
             summary: if(not warn?, do: e(object, :post_content, :summary, nil))
           }}
        ]
      else
        []
      end

    (if(showing_within == :media, do: attachments_component, else: []) ++
       component_maybe_reply_context(
         reply_to,
         showing_within,
         activity_inception,
         viewing_main_object,
         thread_mode,
         thread_id,
         thread_title,
         activity_component_id,
         opts
       ) ++
       (component_activity_subject(
          experience,
          activity,
          object,
          object_type,
          showing_within,
          activity_inception,
          subject_user
        )
        |> debug("component_activity_subject result")) ++
       cw_fallback ++
       object_components ++
       if(experience == :quote_request or showing_within == :media,
         do: [],
         else: attachments_component
       ) ++
       component_maybe_quote_post(activity_component_id, quotes, cw) ++
       component_maybe_hashtags_footer(if(not warn?, do: opts[:hashtags])) ++
       component_maybe_activity_name(activity) ++
       component_actions(
         experience,
         activity,
         object_type,
         showing_within,
         activity_inception,
         viewing_main_object
       ))
    |> debug("preview_components unfiltered - #{activity_inception}")
    |> Enum.reject(&is_nil/1)
    |> Enum.map(fn
      c when is_atom(c) -> {c, nil}
      other -> other
    end)
    |> Enum.map(fn
      # behind "Hidden by filters": the note closed under that label
      {Bonfire.UI.Social.Activity.NoteLive, assigns} when warn? ->
        {Bonfire.UI.Social.Activity.NoteLive,
         Map.merge(assigns || %{}, %{
           cw: true,
           cw_label: l("Hidden by filters"),
           media_count: media_count
         })}

      {Bonfire.UI.Social.Activity.NoteLive, assigns} ->
        {Bonfire.UI.Social.Activity.NoteLive, Map.put(assigns || %{}, :media_count, media_count)}

      other ->
        other
    end)
    |> Enum.flat_map(&component_maybe_media_behind_warning(&1, activity_component_id, cw))
    # a join request is its requester, the group and the decision (all in `SubjectMinimalLive`), wherever its edge is loaded: a moderator's notifications and a group's moderation page. The group's own card under it would only repeat the group, with buttons for following or deleting it
    |> Enum.filter(fn {component, _assigns} ->
      # experience != :join_request or showing_within != :notifications or
      experience != :join_request or
        component == Bonfire.UI.Social.Activity.SubjectMinimalLive
    end)
    |> debug("preview_components - #{activity_inception}")
  end

  def maybe_prepare(%{activity: _, activity_prepared: true} = assigns) do
    assigns
  end

  def maybe_prepare(%{activity: _} = assigns) do
    prepare_assigns(assigns)
  end

  # The viewer may `:see` the object but not `:read` it: `maybe_check_boundaries`
  # nulled the activity/object wherever `check_object_boundary` was set.
  @doc "Whether the viewer may read the object, from its loaded boundary (`Bonfire.Boundaries.LiveHandler.preload_boundaries/2`). Fails closed: without one, its body isn't shown"
  def can_read?(context, %{object_id: _, verbs: verbs} = object_boundary) when is_list(verbs),
    do: Bonfire.Boundaries.can?(context, :read, object_boundary) == true

  def can_read?(_context, _object_boundary), do: false

  # the id of a stateful preview component: its card's id plus a short name from its module (eg. `..._question_live`), so each card gets its own instance
  defp stateful_preview_id(component, parent_id),
    do: "#{parent_id}_#{component |> Module.split() |> List.last() |> Macro.underscore()}"

  # a flag in the notifications or flags feeds shows what was flagged to whoever moderates the instance, even when they couldn't read it otherwise. Cached per process by `can?/3`, so a page of flags asks once
  defp moderating_flag?(context, :flag, showing_within)
       when showing_within in [:flags, :notifications],
       do: Bonfire.Boundaries.can?(context, :mediate, :instance) == true

  defp moderating_flag?(_context, _experienced_as, _showing_within), do: false

  # it matches keywords the viewer hides completely (`object_boundary.hide_content: :reject`): gone, as if deleted. Nothing in a feed or a preview; in a thread the note a deleted post leaves, so the replies under it keep their place
  def render(%{object_boundary: %{hide_content: :reject}} = assigns) do
    assigns =
      assign(assigns,
        thread_note:
          cond do
            assigns[:viewing_main_object] == true ->
              l("It may have been deleted, or you may not have permission to see it.")

            assigns[:showing_within] in [:thread, :thread_embed, :messages] ->
              l("This comment is unavailable. It may have been deleted or is not visible to you.")

            true ->
              nil
          end
      )

    ~F"""
    <div data-id="activity_hidden_by_filters" hidden={is_nil(@thread_note)}>
      <div
        :if={@thread_note}
        data-role="comment-unavailable"
        role="note"
        class="mx-4 my-2 flex items-center gap-2 text-sm text-muted"
      >
        <#Icon iconify="ph:eye-slash-duotone" class="size-4 shrink-0" />
        <span>{@thread_note}</span>
      </div>
    </div>
    """
  end

  def render(%{object_boundary: :not_visible} = assigns) do
    ~F"""
    <div data-id="activity_not_visible" hidden={@show_restricted == false}>
      <StatelessComponent
        :if={@show_restricted != false and Bonfire.Social.RestrictedContent.enabled?(@__context__)}
        module={maybe_component(Bonfire.UI.Social.RestrictedContentLive, @__context__)}
        object_id={@object_id}
      />
    </div>
    """
  end

  def render(%{activity: _} = assigns) do
    assigns =
      if assigns[:activity_prepared] == :defer_to_render,
        do: maybe_prepare(assigns),
        else: assigns

    # widget rows are inert unless they opt into interactivity via a custom preview or
    # custom actions — computed once so the preview hook and click trigger share one rule
    assigns =
      assign(
        assigns,
        :widget_interactive?,
        assigns[:showing_within] != :widget or not is_nil(assigns[:custom_preview]) or
          not is_nil(assigns[:custom_actions])
      )

    placement = published_in_placement(assigns, e(assigns[:activity], :subject_id, nil))

    assigns =
      assign(assigns, %{
        published_in_placement: placement,
        # derived here and not in prepare, which dynamic (function-component) rendering skips along with every `data` default; a non-hidden placement already implies a resolvable label, so `path/1` never runs on a bare ULID
        published_in_path: if(placement != :hidden, do: path(assigns[:published_in])),
        reply_context?:
          not is_nil(assigns[:reply_to]) and is_nil(assigns[:activity_inception]) and
            Bonfire.UI.Social.Activity.NoteLive.reply_context_in?(assigns[:showing_within])
      })

    ~F"""
    <article
      id={@activity_component_id || "activity-unprepared-#{@activity_id || Text.random_string()}"}
      data-content-open={!@cw}
      data-object_id={@object_id}
      data-href={@permalink}
      data-url={@current_url}
      phx-hook={if @highlight_activity_id == @activity_id and @showing_within != :smart_input,
        do: "ScrollTo",
        else:
          if(
            !@viewing_main_object and
              @showing_within not in [
                :thread,
                :thread_embed,
                :smart_input,
                :nested_preview
              ] and @widget_interactive?,
            do: "Bonfire.UI.Common.PreviewContentLive#PreviewActivity"
          )}
      data-id="activity"
      data-rendered={@showing_within}
      data-avatar-hidden={Media.hide_avatars?(@__context__, @showing_within)}
      data-hidden={@hide_activity}
      data-answer={not is_nil(e(@activity, :replied, :pinned, nil) || e(@activity, :pinned, nil))}
      data-verb={@verb}
      data-experienced-as={@experienced_as}
      data-reply-context={@reply_context?}
      tabIndex={if @custom_preview && @showing_within == :widget, do: nil, else: "0"}
      class={[
        "activity focus-ring relative flex flex-col gap-3 #{@class}",
        "cursor-pointer":
          (@showing_within not in [:thread, :thread_embed, :smart_input, :widget] ||
             (@showing_within == :widget && !is_nil(@custom_actions))) &&
            (!@activity_inception || @showing_within == :quote_preview),
        "replied !p-0 mb-8":
          @activity_inception &&
            @showing_within not in [
              :smart_input,
              :pinned,
              :thread,
              :quote_preview,
              :quote_post,
              :nested_preview
            ],
        "unread-activity":
          is_nil(e(@activity, :seen, nil)) and @showing_within == :notifications and
            is_nil(@activity_inception),
        "active-activity highlighted":
          @highlight_activity_id == @activity_id and
            @showing_within not in [:smart_input, :pinned] and @viewing_main_object == false
      ]}
    >
      {!-- hidden when the shown parent IS the thread root: nothing is elided
           above the pair, so there's no fuller thread to point to --}
      <div
        :if={@reply_context? and e(@reply_to, :object, :id, nil) != @thread_id}
        data-role="thread_header"
        class="thread-header flex items-center min-h-6"
      >
        {!-- plain anchor with `preview_activity_link` so the PreviewActivity hook
             opens the PreviewContent modal instead of navigating (real link as fallback) --}
        <a
          href={@thread_url || @permalink || "#"}
          target={e(@__context__, :link_target, nil) || "_top"}
          rel={if e(@__context__, :link_target, nil) == "_blank", do: "noopener"}
          data-role="see_full_thread"
          class="preview_activity_link group no-underline"
          aria-label={l("See full thread")}
        >
          <span class="text-sm font-medium text-muted group-hover:text-base-content transition-colors">{l("See full thread")}</span>
        </a>
      </div>

      {!-- Preview click trigger (hidden `.open_preview_link`) — rendered alongside
           both the default activity content and any `@custom_preview`, so that
           clicking the article opens the PreviewContentLive modal in either case.
           Custom widget previews opt in while other widget activities remain inert. --}
      {#if @hide_activity != "all" and not is_nil(current_user_id(@__context__)) and
          @showing_within not in [:smart_input, :thread, :nested_preview] and
          @widget_interactive?}
        <div class="contents">
          {!-- TODO: make the list of preview paths/components/views configurable/hookable, and derive the view from object_type? and compute object_type not just based on schema, but also with some logic looking at fields (eg. action=="work") --}
          {#if String.starts_with?(@permalink || "", ["/post/", "/discussion/", "/discuss/"])}
            <Bonfire.UI.Common.OpenPreviewLive
              href={@permalink}
              parent_id={@activity_component_id}
              open_btn_text=""
              title_text={@thread_title || e(@object, :name, nil) || e(@object, :post_content, :name, nil) ||
                l("Discussion")}
              modal_assigns={thread_preview_modal_assigns(
                @thread_id,
                @object_id,
                @activity_id,
                @activity,
                @object,
                @reply_to
              ) ++
                [
                  post_id:
                    if(
                      @object_type in [Bonfire.Data.Social.Post, :article] or
                        String.starts_with?(@permalink || "", ["/post/"]),
                      do: @thread_id || @object_id
                    ),
                  # ^ tells the comments loader to include the ancestors of the object regardless of max depth
                  current_url: @permalink,
                  cw: false,
                  autoplay:
                    @autoplay ||
                      Settings.get([Bonfire.UI.Social.Activity.MediaLive, :autoplay], nil, @__context__) ==
                        true
                ]}
              root_assigns={[
                page_title: l("Discussion")
              ]}
            />
          {#elseif String.starts_with?(@permalink || "", ["/@", "/profile/", "/user"])}
          {#elseif String.starts_with?(@permalink || "", ["/coordination/task/"]) and
              module_enabled?(Bonfire.UI.Coordination.TaskLive)}
            <Bonfire.UI.Common.OpenPreviewLive
              href={@permalink}
              parent_id={@activity_component_id}
              open_btn_text={l("View task")}
              title_text={e(@object, :name, nil) || l("Task")}
              modal_assigns={[
                id: @thread_id || @object_id,
                current_url: @permalink,
                modal_view: Bonfire.UI.Coordination.TaskLive,
                activity_inception: "preview",
                check_object_boundary: false,
                loaded: true
              ]}
              root_assigns={[
                page_title: l("Task")
              ]}
            />
          {/if}
        </div>
      {/if}

      {#if @custom_preview}
        <StatelessComponent
          permalink={@permalink}
          reply_count={@reply_count}
          date_ago={@date_ago}
          object={@object}
          activity={@activity}
          activity_component_id={@activity_component_id}
          cw={@cw}
          participants={@participants}
          rank={@i}
          module={maybe_component(@custom_preview, @__context__)}
        />
      {#else}
        {#if @hide_activity != "all"}
          <form
            :if={!id(e(@activity, :seen, nil)) and not is_nil(@feed_id) and
              @showing_within in [:messages, :notifications] and
              current_user_id(@__context__) !=
                (e(@object, :created, :creator_id, nil) || e(@activity, :subject, :id, nil))}
            x-init={if @feed_id && current_user_id(@__context__),
              do:
                "if ($el.getBoundingClientRect().top < window.innerHeight && $el.getBoundingClientRect().bottom > 0) {
                $el.dispatchEvent(new Event('submit', {bubbles: true, cancelable: true}));
                $el.parentNode.classList.remove('unread-activity');
              }"}
            x-intersect.once.full={if @feed_id && current_user_id(@__context__),
              do:
                "$el.dispatchEvent(new Event('submit', {bubbles: true, cancelable: true})); $el.parentNode.classList.remove('unread-activity');"}
            phx-submit={if @feed_id && current_user_id(@__context__), do: "Bonfire.Social.Feeds:mark_seen"}
            phx-target={if @feed_id, do: "#unseen_count_#{@feed_id}"}
          >
            <input type="hidden" name="feed_id" value={@feed_id}>
            <input type="hidden" name="activity_id" value={@activity_id}>
          </form>

          {!-- Fallback for Typographic and cards without an author line; Stream hides it when the author carries the context. --}
          <Bonfire.UI.Social.Activity.PublishedInLive
            :if={@published_in_placement == :standalone}
            context={@published_in}
            to={@published_in_path}
          />

          {#for {component, component_assigns} when is_atom(component) <-
              activity_components(
                @activity,
                @experienced_as,
                @object,
                @object_type,
                @activity_inception,
                @showing_within,
                @viewing_main_object,
                @thread_mode,
                @thread_id,
                @thread_title,
                @activity_component_id,
                @subject_user,
                @reply_to,
                @quotes,
                current_user_context: @__context__,
                cw: @cw,
                hashtags: @hashtags,
                hide_content: e(@object_boundary, :hide_content, nil),
                remote_media_scope:
                  if(@is_remote,
                    do:
                      maybe_apply(Bonfire.Files.RemoteMediaPresets, :scope, [
                        @object_boundary,
                        @object_type
                      ])
                  ),
                can_read:
                  can_read?(@__context__, @object_boundary) or
                    moderating_flag?(@__context__, @experienced_as, @showing_within)
              ) || []}
            {#case component}
              {#match :html}
                {raw(component_assigns)}
              {#match _
                when component in [
                       Bonfire.UI.Social.Activity.SubjectLive,
                       Bonfire.UI.Social.Activity.SubjectMinimalLive,
                       Bonfire.UI.Social.Activity.NoSubjectLive
                     ]}
                <StatelessComponent
                  :if={@hide_activity != "subject"}
                  module={component}
                  path={case maybe_get(component_assigns, :character, nil) do
                    nil ->
                      maybe_get(component_assigns, :subject_id, nil)

                    character ->
                      character
                  end
                  |> path([], preload_if_needed: false)}
                  profile={maybe_get(component_assigns, :profile, nil)}
                  profile_id={id(maybe_get(component_assigns, :profile, nil))}
                  profile_media={Media.avatar_url(maybe_get(component_assigns, :profile, nil))}
                  profile_summary={e(component_assigns, :profile, :summary, nil)}
                  profile_name={e(
                    component_assigns,
                    :profile,
                    :name,
                    if(component != Bonfire.UI.Social.Activity.NoSubjectLive and @showing_within != :search,
                      do: :nil!
                    )
                  )}
                  character_username={e(component_assigns, :character, :username, nil)}
                  activity_id={maybe_get(
                    component_assigns,
                    :activity_id,
                    id(
                      maybe_get(component_assigns, :activity, @activity)
                      |> debug("activity used in ActivityLive")
                    )
                  )}
                  object_id={id(
                    maybe_get(component_assigns, :object, @object)
                    |> debug("object used in ActivityLive")
                  )}
                  subject_id={maybe_get(component_assigns, :subject_id, nil) ||
                    e(maybe_get(component_assigns, :activity, @activity), :subject_id, nil)}
                  hovercard_id={hovercard_id(
                    maybe_get(component_assigns, :subject_id, nil) ||
                      e(maybe_get(component_assigns, :activity, @activity), :subject_id, nil),
                    maybe_get(component_assigns, :activity, @activity),
                    maybe_get(component_assigns, :object, @object),
                    current_user_id(@__context__)
                  )}
                  subjects_more={maybe_get(component_assigns, :subjects_more, [])}
                  replies_more_count={e(maybe_get(component_assigns, :activity, @activity), :replies_more_count, 0)}
                  object={maybe_get(component_assigns, :object, @object)}
                  object_boundary={@object_boundary}
                  object_type={maybe_get(component_assigns, :object_type, @object_type)}
                  date_ago={maybe_get(component_assigns, :date_ago, @date_ago)}
                  permalink={maybe_get(component_assigns, :permalink, @permalink)}
                  viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                  activity_component_id={maybe_get(component_assigns, :activity_component_id, @activity_component_id)}
                  activity_inception={maybe_get(component_assigns, :activity_inception, @activity_inception)}
                  showing_within={@showing_within}
                  parent_id={@activity_component_id}
                  thread_id={@thread_id}
                  published_in={@published_in}
                  published_in_placement={@published_in_placement}
                  published_in_path={@published_in_path}
                  feed_id={@feed_id}
                  verb={maybe_get(component_assigns, :verb, @verb)}
                  experienced_as={maybe_get(component_assigns, :experienced_as, @experienced_as)}
                  emoji={@emoji || e(maybe_get(component_assigns, :activity, @activity), :emoji, nil)}
                  reply_to_id={e(@activity, :replied, :reply_to_id, nil)}
                  about_id={maybe_get(component_assigns, :about_id, nil)}
                  peered={@peered}
                  is_remote={@is_remote}
                  thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                  subject_user={@subject_user}
                  show_minimal_subject_and_note={maybe_get(component_assigns, :show_minimal_subject_and_note, @show_minimal_subject_and_note)}
                  request={e(maybe_get(component_assigns, :activity, @activity), :edge, :request, nil)}
                  extra_info={e(@object, :extra_info, nil)}
                />
              {#match Bonfire.UI.Social.Activity.CWLive}
                <Bonfire.UI.Social.Activity.CWLive
                  cw={maybe_get(component_assigns, :cw, @cw)}
                  activity_component_id={maybe_get(component_assigns, :activity_component_id, @activity_component_id)}
                  summary={maybe_get(component_assigns, :summary, nil)}
                  label={maybe_get(component_assigns, :label, nil)}
                  caption={maybe_get(component_assigns, :caption, false)}
                  media_count={maybe_get(component_assigns, :media_count, nil)}
                />
              {#match Bonfire.UI.Social.Activity.NoteLive}
                <Bonfire.UI.Social.Activity.NoteLive
                  :if={@hide_activity != "note"}
                  showing_within={@showing_within}
                  parent_id={@activity_component_id}
                  activity_inception={@activity_inception}
                  activity_component_id={maybe_get(component_assigns, :activity_component_id, @activity_component_id)}
                  activity={maybe_get(component_assigns, :activity, @activity)}
                  object={maybe_get(component_assigns, :object, @object)}
                  viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                  cw={maybe_get(component_assigns, :cw, @cw)}
                  thread_title={@thread_title}
                  is_remote={@is_remote}
                  hide_actions={@hide_actions}
                  translatable={maybe_get(component_assigns, :translatable, true)}
                  cw_label={maybe_get(component_assigns, :cw_label, nil)}
                  media_count={maybe_get(component_assigns, :media_count, nil)}
                  inline_media={maybe_get(component_assigns, :inline_media, nil)}
                  body_parts={maybe_get(component_assigns, :body_parts, nil)}
                />
              {#match _
                when component in [
                       Bonfire.UI.Social.Activity.UnknownLive,
                       Bonfire.UI.Social.Activity.UnknownActivityStreamsLive,
                       Bonfire.UI.Social.Activity.AudioActivityStreamsLive,
                       Bonfire.UI.Social.Activity.VideoActivityStreamsLive
                     ]}
                <StatelessComponent
                  module={component}
                  __context__={@__context__}
                  showing_within={@showing_within}
                  parent_id={@activity_component_id}
                  viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                  activity={maybe_get(component_assigns, :activity, @activity)}
                  object={maybe_get(component_assigns, :object, @object)}
                  object_type={maybe_get(component_assigns, :object_type, @object_type)}
                  object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                  json={maybe_get(component_assigns, :json, nil)}
                />
              {#match Bonfire.UI.Social.Activity.MediaSkeletonLive}
                <Bonfire.UI.Social.Activity.MediaSkeletonLive
                  __context__={@__context__}
                  showing_within={@showing_within}
                  activity_inception={@activity_inception}
                  viewing_main_object={@viewing_main_object}
                  {...component_assigns || []}
                />
              {#match Bonfire.UI.Social.Activity.MediaLive}
                <Bonfire.UI.Social.Activity.MediaLive
                  :if={@hide_activity != "media"}
                  __context__={@__context__}
                  parent_id={@activity_component_id}
                  activity_inception={@activity_inception}
                  showing_within={maybe_get(component_assigns, :showing_within, @showing_within)}
                  viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                  media={maybe_get(component_assigns, :media, [])}
                  media_text_up_font?={maybe_get(component_assigns, :media_text_up_font?, false)}
                  cw={maybe_get(component_assigns, :cw, @cw)}
                  behind_warning={maybe_get(component_assigns, :behind_warning, false)}
                  autoplay={@autoplay}
                />
              {#match _
                when component in [
                       Bonfire.UI.Social.Activity.ActionsLive,
                       Bonfire.UI.Moderation.FlaggedActionsLive
                     ]}
                {#if @hide_activity != "actions" and @hide_actions != true and !@custom_actions}
                  {#if user_socket_connected?(@__context__) &&
                      LiveHandler.feed_live_update_many_preload_mode() in [:async_actions, :inline]}
                    <StatefulComponent
                      id={"#{@activity_component_id}_actions"}
                      module={component}
                      __context__={@__context__}
                      showing_within={@showing_within}
                      feed_name={@feed_name}
                      feed_id={@feed_id}
                      thread_mode={@thread_mode}
                      activity={maybe_get(component_assigns, :activity, @activity)}
                      object={maybe_get(component_assigns, :object, @object)}
                      object_boundary={maybe_get(component_assigns, :object_boundary, @object_boundary)}
                      object_type={maybe_get(component_assigns, :object_type, @object_type)}
                      object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                      verb={maybe_get(component_assigns, :verb, @verb)}
                      thread_id={@thread_id}
                      thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                      permalink={maybe_get(component_assigns, :permalink, @permalink)}
                      viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                      activity_component_id={maybe_get(component_assigns, :activity_component_id, @activity_component_id)}
                      parent_id={@activity_component_id}
                      published_in={@published_in}
                      labelled={@labelled}
                      reply_count={@reply_count}
                      is_remote={@is_remote}
                      is_answer={not is_nil(e(@activity, :replied, :pinned, nil) || e(@activity, :pinned, nil))}
                      can_pin_in_thread={@can_pin_in_thread}
                      hide_actions={@hide_actions}
                      subject_user={@subject_user}
                      creator={e(@object, :created, :creator, nil) || e(@activity, :created, :creator, nil) ||
                        e(@object, :creator, nil) || e(@activity, :subject, nil)}
                      participants={@participants}
                      quotes={@quotes}
                    />
                  {#else}
                    <StatelessComponent
                      module={component}
                      myself={@myself}
                      __context__={@__context__}
                      showing_within={@showing_within}
                      thread_mode={@thread_mode}
                      activity={maybe_get(component_assigns, :activity, @activity)}
                      object={maybe_get(component_assigns, :object, @object)}
                      object_boundary={maybe_get(component_assigns, :object_boundary, @object_boundary)}
                      object_type={maybe_get(component_assigns, :object_type, @object_type)}
                      object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                      verb={maybe_get(component_assigns, :verb, @verb)}
                      thread_id={maybe_get(component_assigns, :thread_id, @thread_id)}
                      thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                      permalink={maybe_get(component_assigns, :permalink, @permalink)}
                      viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                      activity_component_id={maybe_get(component_assigns, :activity_component_id, @activity_component_id)}
                      parent_id={@activity_component_id}
                      published_in={maybe_get(component_assigns, :published_in, @published_in)}
                      labelled={maybe_get(component_assigns, :labelled, @labelled)}
                      reply_count={maybe_get(component_assigns, :reply_count, @reply_count)}
                      is_remote={maybe_get(component_assigns, :is_remote, @is_remote)}
                      can_pin_in_thread={@can_pin_in_thread}
                      hide_actions={@hide_actions}
                      subject_user={@subject_user}
                      creator={e(maybe_get(component_assigns, :object, @object), :created, :creator, nil) ||
                        e(maybe_get(component_assigns, :activity, @activity), :created, :creator, nil) ||
                        e(maybe_get(component_assigns, :object, @object), :creator, nil) ||
                        e(maybe_get(component_assigns, :activity, @activity), :subject, nil)}
                    />
                  {/if}
                {/if}
              {#match Bonfire.UI.Social.Activity.HashtagsFooterLive}
                <StatelessComponent
                  module={Bonfire.UI.Social.Activity.HashtagsFooterLive}
                  {...component_assigns}
                />
              {#match Bonfire.UI.Social.Activity.ActivityNameLive}
                <StatelessComponent module={Bonfire.UI.Social.Activity.ActivityNameLive} {...component_assigns} />
              {#match Bonfire.UI.Social.RestrictedContentLive}
                <Bonfire.UI.Social.RestrictedContentLive
                  viewing_main_object={@viewing_main_object}
                  object={maybe_get(component_assigns, :object, @object)}
                  object_id={id(maybe_get(component_assigns, :object, @object))}
                  object_type_name={@object_type_readable}
                  primary_image={maybe_get(component_assigns, :primary_image, nil)}
                  published_in={@published_in}
                />
                {!-- ActivityLive-specific branch, folded into the generic stateful branch below
              {#match Bonfire.UI.Social.ActivityLive}
                <StatefulComponent
                  :if={@hide_activity != "dynamic"}
                  module={component}
                  id={maybe_get(component_assigns, :id, nil)}
                  activity_component_id={maybe_get(component_assigns, :id, nil)}
                  activity_inception={maybe_get(component_assigns, :activity_inception, @activity_inception)}
                  showing_within={maybe_get(component_assigns, :showing_within, @showing_within)}
                  thread_mode={@thread_mode}
                  activity={maybe_get(component_assigns, :activity, @activity)}
                  object={maybe_get(component_assigns, :object, @object)}
                  object_id={maybe_get(component_assigns, :object_id, @object_id)}
                  object_type={maybe_get(component_assigns, :object_type, @object_type)}
                  object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                  date_ago={maybe_get(component_assigns, :date_ago, @date_ago)}
                  verb={maybe_get(component_assigns, :verb, @verb)}
                  experienced_as={maybe_get(component_assigns, :experienced_as, @experienced_as)}
                  permalink={maybe_get(component_assigns, :permalink, @permalink)}
                  thread_url={maybe_get(component_assigns, :thread_url, @thread_url)}
                  thread_id={maybe_get(component_assigns, :thread_id, @thread_id)}
                  thread_level={maybe_get(component_assigns, :thread_level, @thread_level)}
                  viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                  show_minimal_subject_and_note={maybe_get(component_assigns, :show_minimal_subject_and_note, @show_minimal_subject_and_note)}
                  hide_reply={maybe_get(component_assigns, :hide_reply, @hide_reply)}
                  class={maybe_get(component_assigns, :class, nil)}
                  is_remote={maybe_get(component_assigns, :is_remote, @is_remote)}
                  hide_actions={maybe_get(component_assigns, :hide_actions, @hide_actions)}
                  parent_id={@activity_component_id}
                  cw={maybe_get(component_assigns, :cw, @cw)}
                  thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                  subject={maybe_get(component_assigns, :subject, @subject_user)}
                />
              --}
              {#match _}
                {!-- a preview component that is a LiveComponent is stateful: it gets its own id, so it can batch its data over the whole page in `update_many/1` and handle its own events. `component_type/1` is checked in a nested `{#case}` as it can't be called in a `{#match ... when ...}` guard --}
                {#case Bonfire.UI.Common.component_type(component)}
                  {#match component_type when component_type in [Surface.LiveComponent, Phoenix.LiveComponent]}
                    {!-- a nested preview (a quoted post, the post replied to) is its own card: it loads its own boundary and keyword verdict in `update_many`, so it isn't given its parent's `object_boundary`. It gets no `profile` or `character` either: a stateful component has an `id` assign, and `current_user/1` takes assigns holding an id and a profile or character for a user --}
                    <StatefulComponent
                      :if={@hide_activity != "dynamic"}
                      module={component}
                      id={maybe_get(component_assigns, :id, nil) ||
                        stateful_preview_id(component, id(component_assigns) || @activity_component_id)}
                      __context__={@__context__}
                      activity_component_id={id(component_assigns) || @activity_component_id}
                      activity_prepared={if component == Bonfire.UI.Social.ActivityLive, do: nil, else: :defer_to_render}
                      activity_inception={maybe_get(component_assigns, :activity_inception, @activity_inception)}
                      showing_within={maybe_get(component_assigns, :showing_within, @showing_within)}
                      thread_mode={@thread_mode}
                      activity={maybe_get(component_assigns, :activity, @activity)}
                      object={maybe_get(component_assigns, :object, @object)}
                      object_id={maybe_get(component_assigns, :object_id, @object_id)}
                      object_boundary={if component == Bonfire.UI.Social.ActivityLive,
                        do: :skip_boundary_preload,
                        else: maybe_get(component_assigns, :object_boundary, @object_boundary)}
                      object_type={maybe_get(component_assigns, :object_type, @object_type)}
                      object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                      date_ago={maybe_get(component_assigns, :date_ago, @date_ago)}
                      verb={maybe_get(component_assigns, :verb, @verb)}
                      experienced_as={maybe_get(component_assigns, :experienced_as, @experienced_as)}
                      permalink={maybe_get(component_assigns, :permalink, @permalink)}
                      thread_url={maybe_get(component_assigns, :thread_url, @thread_url)}
                      thread_id={maybe_get(component_assigns, :thread_id, @thread_id)}
                      thread_level={maybe_get(component_assigns, :thread_level, @thread_level)}
                      viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                      show_minimal_subject_and_note={maybe_get(component_assigns, :show_minimal_subject_and_note, @show_minimal_subject_and_note)}
                      hide_reply={maybe_get(component_assigns, :hide_reply, @hide_reply)}
                      media={maybe_get(component_assigns, :media, nil)}
                      json={maybe_get(component_assigns, :json, nil)}
                      label={maybe_get(component_assigns, :label, nil)}
                      class={maybe_get(component_assigns, :class, nil)}
                      to={maybe_get(component_assigns, :to, nil)}
                      is_remote={maybe_get(component_assigns, :is_remote, @is_remote)}
                      hide_actions={maybe_get(component_assigns, :hide_actions, @hide_actions)}
                      parent_id={@activity_component_id}
                      cw={maybe_get(component_assigns, :cw, @cw)}
                      thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                      subject={maybe_get(component_assigns, :subject, @subject_user)}
                      primary_image={maybe_get(component_assigns, :primary_image, nil)}
                      inline_media={maybe_get(component_assigns, :inline_media, nil)}
                    />
                  {#match _}
                    <StatelessComponent
                      :if={@hide_activity != "dynamic"}
                      module={component}
                      activity_component_id={id(component_assigns) || @activity_component_id}
                      activity_prepared={:defer_to_render}
                      activity_inception={maybe_get(component_assigns, :activity_inception, @activity_inception)}
                      myself={nil}
                      showing_within={maybe_get(component_assigns, :showing_within, @showing_within)}
                      thread_mode={@thread_mode}
                      activity={maybe_get(component_assigns, :activity, @activity)}
                      object={maybe_get(component_assigns, :object, @object)}
                      object_id={maybe_get(component_assigns, :object_id, @object_id)}
                      object_boundary={maybe_get(component_assigns, :object_boundary, @object_boundary)}
                      object_type={maybe_get(component_assigns, :object_type, @object_type)}
                      object_type_readable={maybe_get(component_assigns, :object_type_readable, @object_type_readable)}
                      date_ago={maybe_get(component_assigns, :date_ago, @date_ago)}
                      verb={maybe_get(component_assigns, :verb, @verb)}
                      experienced_as={maybe_get(component_assigns, :experienced_as, @experienced_as)}
                      permalink={maybe_get(component_assigns, :permalink, @permalink)}
                      thread_url={maybe_get(component_assigns, :thread_url, @thread_url)}
                      thread_id={maybe_get(component_assigns, :thread_id, @thread_id)}
                      thread_level={maybe_get(component_assigns, :thread_level, @thread_level)}
                      viewing_main_object={maybe_get(component_assigns, :viewing_main_object, @viewing_main_object)}
                      show_minimal_subject_and_note={maybe_get(component_assigns, :show_minimal_subject_and_note, @show_minimal_subject_and_note)}
                      hide_reply={maybe_get(component_assigns, :hide_reply, @hide_reply)}
                      profile={maybe_get(component_assigns, :profile, nil)}
                      character={maybe_get(component_assigns, :character, nil)}
                      media={maybe_get(component_assigns, :media, nil)}
                      json={maybe_get(component_assigns, :json, nil)}
                      label={maybe_get(component_assigns, :label, nil)}
                      class={maybe_get(component_assigns, :class, nil)}
                      to={maybe_get(component_assigns, :to, nil)}
                      is_remote={maybe_get(component_assigns, :is_remote, @is_remote)}
                      hide_actions={maybe_get(component_assigns, :hide_actions, @hide_actions)}
                      parent_id={@activity_component_id}
                      cw={@cw}
                      thread_title={maybe_get(component_assigns, :thread_title, @thread_title)}
                      subject={maybe_get(component_assigns, :subject, @subject_user)}
                      primary_image={maybe_get(component_assigns, :primary_image, nil)}
                      inline_media={maybe_get(component_assigns, :inline_media, nil)}
                      body_parts={maybe_get(component_assigns, :body_parts, nil)}
                    />
                {/case}
            {/case}
          {/for}

          {!-- Caller-provided replacement for `ActionsLive` (rendered outside the
               component loop so it applies to any object type, since
               `actions_for_object_type` only yields actions for some types) --}
          <StatefulComponent
            :if={@custom_actions && @hide_activity != "actions"}
            id={"#{@activity_component_id}_custom_actions"}
            module={maybe_component(@custom_actions, @__context__)}
            activity={@activity}
            object={@object}
            permalink={@permalink}
            reply_count={@reply_count}
            activity_component_id={@activity_component_id}
            showing_within={@showing_within}
          />
        {/if}
      {/if}
    </article>
    """
  end

  def render(assigns) do
    warn("No activity provided")
    debug(assigns)

    ~F"""
    <div />
    """
  end

  # def show_minimal_reply?(object, activity, showing_within) do
  #   (e(object, :post_content, nil) != nil and showing_within == :smart_input) or
  #     (id(object) != nil and e(activity, :replied, :reply_to_id, nil) == nil and
  #        id(activity) == nil and showing_within != :search)
  # end

  @doc "The byline's `data-hovercard-id`: `subject_id` when the loaded subject is a user other than the viewer, otherwise `nil`."
  def hovercard_id(subject_id, activity, object, current_user_id) do
    if shown_user(subject_id, activity, object, current_user_id), do: subject_id
  end

  @doc "The user with `id` this post already loaded for its byline, for the profile hover card to show without a query; `nil` for the viewer, a group, or a user it didn't load."
  def hovercard_user(assigns, id) do
    shown_user(id, e(assigns, :activity, nil), e(assigns, :object, nil), current_user_id(assigns))
  end

  @doc """
  Whether `creator_id` is the activity's subject, comparing ids only (no preload needed): uses `subject_id`, else the id of a loaded `subject`. False when `creator_id` is nil.

    iex> creator_is_subject?("alice", %{subject_id: "alice"})
    true

    iex> creator_is_subject?("alice", %{subject_id: "bob"})
    false

    iex> creator_is_subject?("alice", %{subject: %{id: "alice"}})
    true

    iex> creator_is_subject?(nil, %{subject_id: "alice"})
    false

    iex> creator_is_subject?(nil, %{})
    false
  """
  def creator_is_subject?(creator_id, activity) do
    not is_nil(creator_id) and
      creator_id == (e(activity, :subject_id, nil) || id(e(activity, :subject, nil)))
  end

  defp shown_user(subject_id, activity, object, current_user_id)
       when is_binary(subject_id) and subject_id != current_user_id do
    # under a boost or like the byline shows the post's creator, not the actor
    [
      e(activity, :subject, nil),
      e(object, :created, :creator, nil),
      e(activity, :object, :created, :creator, nil)
    ]
    |> Enum.find(&(loaded_struct?(&1) and id(&1) == subject_id))
    |> case do
      nil -> nil
      shown -> if Types.object_type(shown) == Bonfire.Data.Identity.User, do: shown
    end
  end

  defp shown_user(_subject_id, _activity, _object, _current_user_id), do: nil

  # `e/3` already turns an unloaded association into nil; this skips that and other non-structs, which `Types.object_type/2` can't type
  defp loaded_struct?(%{__struct__: _}), do: true
  defp loaded_struct?(_), do: false

  # @decorate time()
  def component_activity_subject(
        experience,
        activity,
        object,
        object_type,
        showing_within,
        activity_inception,
        subject_user
      )

  # don't show subject twice
  def component_activity_subject(_experience, activity, _, Bonfire.Data.Identity.User, _, _, _),
    do: [
      {Bonfire.UI.Social.Activity.SubjectMinimalLive,
       %{
         subject_id: e(activity, :subject_id, nil),
         subjects_more: e(activity, :subjects_more, []),
         profile: e(activity, :subject, :profile, nil),
         character: e(activity, :subject, :character, nil)
       }}
    ]

  # quoting a reply_to <-- this is handled by the Bonfire.UI.Social.Activity.SubjectLive internally
  # def component_activity_subject(_, _, %{activity_inception: true}), do: [Bonfire.UI.Social.Activity.SubjectRepliedLive]

  # def component_activity_subject(verb, activity, _, object_type, _, _, _)
  #     when verb in @react_or_simple_verbs and object_type == Bonfire.Data.Identity.User do
  #   [
  #     {Bonfire.UI.Social.Activity.SubjectMinimalLive,
  #      %{
  #        verb: verb,
  #        subject_id: e(activity, :subject_id, nil),
  #        subjects_more: e(activity, :subjects_more, []),
  #        profile: e(activity, :subject, :profile, nil),
  #        character: e(activity, :subject, :character, nil)
  #      }}
  #   ]
  # end

  # def component_activity_subject(verb, activity, _object, _object_type, :notifications, _, _)
  #     when verb in @react_or_request_verbs,
  #     do: [
  #       {Bonfire.UI.Social.Activity.SubjectMinimalLive,
  #        %{
  #          # activity: repo().maybe_preload(activity, subject: [:character]),
  #          verb: verb,
  #          subject_id: e(activity, :subject_id, nil),
  #          subjects_more: e(activity, :subjects_more, []),
  #          profile: e(activity, :subject, :profile, nil),
  #          character: e(activity, :subject, :character, nil)
  #        }}
  #     ]

  # reactions should show the reactor (or requester for requests) + original creator

  def component_activity_subject(
        :quote_request = experience,
        activity,
        object,
        _object_type,
        _,
        activity_inception,
        _
      ) do
    quoter = get_activity_actor(experience, activity)
    quoter_profile = e(quoter, :profile, nil)
    quoter_character = e(quoter, :character, nil)
    quote_post = e(activity, :edge, :subject, nil)

    original_creator = e(object, :created, :creator, nil)

    quoted_id =
      deterministic_dom_id("quote_request_quoted", object, activity_inception, id(activity))

    [
      # Header: "nikita wants to quote your post", or "nikita quoted your post" once approved. Only the header's wording changes: the row stays a `:quote_request` for chips, pushes and the footer
      {Bonfire.UI.Social.Activity.SubjectMinimalLive,
       %{
         subject_id: id(quoter),
         subjects_more: e(activity, :subjects_more, []),
         profile: quoter_profile,
         character: quoter_character,
         experienced_as:
           if(e(activity, :edge, :request, :accepted_at, nil),
             do: :quote_accepted,
             else: experience
           )
       }},
      # Quoter's subject line (with avatar), which is about the quote post they wrote rather than about the asking
      {Bonfire.UI.Social.Activity.SubjectLive,
       %{
         verb: :create,
         experienced_as: :create,
         subject_id: id(quoter),
         profile: quoter_profile,
         character: quoter_character
       }},
      # Quoter's note
      {Bonfire.UI.Social.Activity.NoteLive, %{object: quote_post}},
      # Your quoted post (with border + quote icon)
      {Bonfire.UI.Social.ActivityLive,
       %{
         id: quoted_id,
         activity: %{
           subject: original_creator,
           subject_id: e(object, :created, :creator_id, nil) || id(original_creator)
         },
         object: object,
         activity_inception: quoted_id,
         showing_within: :quote_preview,
         viewing_main_object: false,
         hide_actions: true,
         class: "quote-preview"
       }
       |> prepare_assigns()}
    ]
    |> debug("MATCHED quote request in component_activity_subject")
  end

  # poll votes (notifications): prepend a minimal "X voted on your poll" header
  # above the poll (the vote activity's object + its creator)
  def component_activity_subject(
        :vote,
        activity,
        object,
        object_type,
        :notifications,
        _,
        _
      ) do
    [
      {Bonfire.UI.Social.Activity.SubjectMinimalLive,
       %{
         subject_id: e(activity, :subject_id, nil),
         subjects_more: e(activity, :subjects_more, []),
         profile: e(activity, :subject, :profile, nil),
         character: e(activity, :subject, :character, nil)
       }}
    ] ++ dated_by_object(component_activity_maybe_creator(activity, object, object_type))
  end

  # an approved ask to quote, read by the one who asked: a header naming who approved it (the author of the quoted post, which is the activity's object), above the quoted post. The activity's own subject is the asker's quoting post, so it cannot name them
  def component_activity_subject(:quote, activity, object, object_type, :notifications, _, _) do
    [
      {Bonfire.UI.Social.Activity.SubjectMinimalLive,
       %{
         subject_id: e(object, :created, :creator_id, nil),
         profile: e(object, :created, :creator, :profile, nil),
         character: e(object, :created, :creator, :character, nil)
       }}
    ] ++ dated_by_object(component_activity_maybe_creator(activity, object, object_type))
  end

  def component_activity_subject(experience, activity, object, object_type, _, _, _)
      when experience in @react_or_simple_verbs do
    # activity: repo().maybe_preload(activity, subject: [:character]),
    ([
       {Bonfire.UI.Social.Activity.SubjectMinimalLive,
        %{
          subject_id: e(activity, :subject_id, nil),
          subjects_more: e(activity, :subjects_more, []),
          profile: e(activity, :subject, :profile, nil),
          character: e(activity, :subject, :character, nil)
        }}
     ] ++ dated_by_object(component_activity_maybe_creator(activity, object, object_type)))
    |> debug("MATCHED react case for #{inspect(experience)} in component_activity_subject")
  end

  # replies and mentions (when shown in notifications): prepend a minimal
  # "X replied/mentioned you" header above the standard subject line
  def component_activity_subject(experience, activity, object, _, :notifications, _, _)
      when experience in @create_or_reply_verbs do
    profile = e(activity, :subject, :profile, nil)
    character = e(activity, :subject, :character, nil)

    [
      {Bonfire.UI.Social.Activity.SubjectMinimalLive,
       %{
         tagged: e(object, :tagged, nil),
         subject_id: e(activity, :subject_id, nil),
         subjects_more: e(activity, :subjects_more, []),
         profile: profile,
         character: character,
         # decides between its category's `self` and `other` wording ("replied to you", or in a thread you follow), as a push and an email decide it
         about_id: Bonfire.Social.Notifications.about_id(activity, object)
       }},
      {Bonfire.UI.Social.Activity.SubjectLive, %{profile: profile, character: character}}
    ]
  end

  # create (or reply) activities
  def component_activity_subject(
        experience,
        %{subject: %{profile: %{id: _} = profile, character: %{id: _} = character}},
        _,
        _,
        _,
        _,
        _
      )
      when experience in @create_or_reply_verbs,
      do: [{Bonfire.UI.Social.Activity.SubjectLive, %{profile: profile, character: character}}]

  def component_activity_subject(
        experience,
        %{subject: %{profile: %{id: _} = profile}},
        _,
        _,
        _,
        _,
        _
      )
      when experience in @create_or_reply_verbs,
      do: [{Bonfire.UI.Social.Activity.SubjectLive, %{profile: profile, character: nil}}]

  def component_activity_subject(
        experience,
        %{subject: %{character: %{id: _} = character}},
        _,
        _,
        _,
        _,
        _
      )
      when experience in @create_or_reply_verbs,
      do: [{Bonfire.UI.Social.Activity.SubjectLive, %{profile: nil, character: character}}]

  def component_activity_subject(experience, %{subject_id: id}, _, _, _, _, %{
        id: id,
        profile: profile,
        character: character
      })
      when experience in @create_or_reply_verbs,
      do: [{Bonfire.UI.Social.Activity.SubjectLive, %{profile: profile, character: character}}]

  # def component_activity_subject(verb, %{subject_id: id} = _activity, %{created: %{creator: nil}} = _object, _object_type, _, _, _) when verb in @create_or_reply_verbs, do: [{Bonfire.UI.Social.Activity.SubjectLive, %{subject_id: id}}]

  # def component_activity_subject(verb, %{subject_id: id} = activity, object, object_type, _, _, _)
  # when verb in @create_or_reply_verbs,
  # do: if is_nil(e(activity, :object, :created, :creator, nil)) and is_nil(e(object, :created, :creator, nil)), do: [{Bonfire.UI.Social.Activity.SubjectLive, %{subject_id: id}}], else: component_activity_maybe_creator(activity, object, object_type)

  # Handle smart_input showing_within - extract subject info from any activity structure
  # def component_activity_subject(verb, activity, object, object_type, :smart_input, _, _) do
  #   # Try to extract subject info from various possible structures
  #   subject_id = e(activity, :subject_id, nil) || e(activity, :subject, :id, nil)

  #   if subject_id do
  #     # Check if we have preloaded subject data
  #     profile = e(activity, :subject, :profile, nil)
  #     character = e(activity, :subject, :character, nil)

  #     # If we have subject_id but no profile/character, try to get creator data instead
  #     if is_nil(profile) and is_nil(character) do
  #       activity
  #       |> component_activity_maybe_creator(object, object_type)
  #     else
  #       # We have proper subject data
  #       [
  #         {Bonfire.UI.Social.Activity.SubjectLive,
  #          %{
  #            verb: verb,
  #            subject_id: subject_id,
  #            profile: profile,
  #            character: character
  #          }}
  #       ]
  #     end
  #   else
  #     # Fall back to the default behavior when no subject is found
  #     activity
  #     |> component_activity_maybe_creator(object, object_type)
  #   end
  # end

  # other
  def component_activity_subject(_verb, activity, object, object_type, _, _, _),
    do:
      activity
      # |> debug("activity")
      |> component_activity_maybe_creator(object, object_type)
      # this clause renders the object creator's byline for any verb, so date it by the object
      |> dated_by_object()

  # a creator byline must not inherit the wrapping activity's id: `DateTimeLive` prefers `activity_id` and would date the post by when it was boosted/liked
  defp dated_by_object(components) do
    Enum.map(components, fn
      {module, assigns} when is_map(assigns) -> {module, Map.put(assigns, :activity_id, nil)}
      module -> {module, %{activity_id: nil}}
    end)
  end

  # @decorate time()
  def component_activity_maybe_creator(activity, object, object_type)

  def component_activity_maybe_creator(_, _, object_type)
      when object_type == Bonfire.Data.Identity.User,
      do: []

  #  if subject is also the creator use that
  def component_activity_maybe_creator(
        %{subject: %{id: id} = subject} = _activity,
        %{created: %{creator_id: id}} = _object,
        _
      ),
      do: component_maybe_creator(subject) || []

  def component_activity_maybe_creator(
        #  NOTE: this is when creator_id==subject_id
        %{subject: %{id: id} = subject, object: %{created: %{creator_id: id}}} = activity,
        object,
        _
      ),
      do:
        component_maybe_creator(subject) ||
          component_maybe_creator_fallback(activity, object)

  # def component_activity_maybe_creator(
  #       %{object: %{created: %{creator_id: id, creator: nil}}} = _activity,
  #       _object,
  #       _
  #     ),
  #     do: warn("zzzz") && [{Bonfire.UI.Social.Activity.SubjectLive, %{subject_id: id}}]

  #   def component_activity_maybe_creator(
  #       _activity,
  #       %{created: %{creator_id: id, creator: nil}} = _object,
  #       _
  #     ),
  #     do: [{Bonfire.UI.Social.Activity.SubjectLive, %{subject_id: id}}]

  def component_activity_maybe_creator(
        activity,
        %{created: %{creator: %{} = creator}} = object,
        _
      ),
      do:
        component_maybe_creator(creator) |> debug("component_activity_maybe_creator: result1") ||
          component_maybe_creator_fallback(activity, object)
          |> debug("component_activity_maybe_creator: fallback result1")

  def component_activity_maybe_creator(
        %{object: %{created: %{creator: %{} = creator}}} = activity,
        object,
        _
      ),
      do:
        component_maybe_creator(creator) |> debug("component_activity_maybe_creator: result2") ||
          component_maybe_creator_fallback(activity, object)
          |> debug("component_activity_maybe_creator: fallback result2")

  def component_activity_maybe_creator(activity, object, _) do
    # debug(activity, "component_activity_maybe_creator: activity")
    # debug(object, "component_activity_maybe_creator: object")
    component_maybe_creator_fallback(activity, object)
    # |> debug("component_activity_maybe_creator: fallback result3")
  end

  def component_maybe_creator(%{
        creator_profile: %{id: id} = profile,
        creator_character: %{id: _} = character
      }),
      do: [
        {Bonfire.UI.Social.Activity.SubjectLive,
         %{
           verb: :create,
           experienced_as: :create,
           subject_id: id,
           profile: profile,
           character: character
         }}
      ]

  # def component_maybe_creator(%{provider: %{id: _} = provider} = object),
  #   do: [{Bonfire.UI.ValueFlows.Preview.ProviderReceiverLive, %{object: object}}]

  # def component_maybe_creator(%{primary_accountable: %{id: _} = primary_accountable} = object),
  #   do: [{Bonfire.UI.ValueFlows.Preview.ProviderReceiverLive, %{object: object}}]

  # def component_maybe_creator(%{receiver: %{id: _} = receiver} = object),
  #   do: [{Bonfire.UI.ValueFlows.Preview.ProviderReceiverLive, %{object: object}}]

  #  if subject is also the creator use that
  def component_maybe_creator(
        %{subject: %{id: id} = subject, created: %{creator_id: id}} = _activity
      ),
      do: component_maybe_creator(subject)

  #  if subject is also the creator use that
  def component_maybe_creator(
        %{subject: %{id: id} = subject, object: %{created: %{creator_id: id}}} = _activity
      ),
      do: component_maybe_creator(subject)

  def component_maybe_creator(%{created: %{creator: %{} = creator}} = _object) do
    debug("component_maybe_creator: found created.creator")
    debug(creator, "creator details")

    creator
    |> component_maybe_creator()
  end

  def component_maybe_creator(%{creator: %{id: _}} = object),
    do:
      object
      # |> repo().maybe_preload(creator: [:profile, :character])
      |> e(:creator, nil)
      |> component_maybe_creator()

  # def component_maybe_creator(%{subject: %{profile: _, character: _}} = object),
  #   do:
  #     object
  #     # |> repo().maybe_preload(subject: [:profile, :character])
  #     |> e(:subject, nil)
  #     |> component_maybe_creator()

  def component_maybe_creator(
        %{
          profile: %{id: id} = profile,
          character: %{id: _} = character
        } = _creator
      ),
      do: [
        {Bonfire.UI.Social.Activity.SubjectLive,
         %{
           verb: :create,
           experienced_as: :create,
           subject_id: id,
           profile: profile,
           character: character
         }}
      ]

  # def component_maybe_creator(
  #       %{provider: %Ecto.Association.NotLoaded{}, receiver: %Ecto.Association.NotLoaded{}} =
  #         object
  #     ),
  #     do:
  #       object
  #       |> repo().maybe_preload(
  #         provider: [:profile, :character],
  #         receiver: [:profile, :character]
  #       )
  #       |> component_maybe_creator()

  # def component_maybe_creator(%{provider: %Ecto.Association.NotLoaded{}} = object),
  #   do:
  #     object
  #     |> repo().maybe_preload(
  #       provider: [:profile, :character],
  #       receiver: [:profile, :character],
  #       primary_accountable: [:profile, :character]
  #     )
  #     |> component_maybe_creator()

  # def component_maybe_creator(%{receiver: %Ecto.Association.NotLoaded{}} = object),
  #   do:
  #     object
  #     |> repo().maybe_preload(
  #       provider: [:profile, :character],
  #       receiver: [:profile, :character],
  #       primary_accountable: [:profile, :character]
  #     )
  #     |> component_maybe_creator()

  # def component_maybe_creator(%{primary_accountable: %Ecto.Association.NotLoaded{}} = object),
  #   do:
  #     object
  #     |> repo().maybe_preload(
  #       provider: [:profile, :character],
  #       receiver: [:profile, :character],
  #       primary_accountable: [:profile, :character]
  #     )
  #     |> component_maybe_creator()

  def component_maybe_creator(_activity_or_object) do
    # warn(activity_or_object, "could not find a creator")
    nil
  end

  defp component_maybe_creator_fallback(activity, object),
    do:
      component_maybe_creator(object) ||
        component_maybe_creator(activity) ||
        (
          creator =
            e(object, :created, :creator, nil) || e(activity, :created, :creator, nil) ||
              e(activity, :object, :created, :creator, nil) || e(object, :creator, nil) ||
              e(activity, :object, :creator, nil)

          creator_id =
            e(object, :created, :creator_id, nil) || e(activity, :created, :creator_id, nil) ||
              e(object, :creator_id, nil) || e(activity, :object, :creator_id, nil)

          case (creator ||
                  if(not is_nil(creator_id) and creator_id == e(activity, :subject_id, nil),
                    do: e(activity, :subject, nil)
                  ) || creator_id)
               |> debug("this is a fallback, component_maybe_creator *should* handle most cases") do
            nil ->
              debug("could not find a creator in activity or object")
              debug(activity, "activity")
              debug(object, "object")
              [Bonfire.UI.Social.Activity.NoSubjectLive]

            # [Bonfire.UI.Social.Activity.SubjectLive]

            %{
              profile: %{id: id} = profile,
              character: %{id: _} = character
            } ->
              [
                {Bonfire.UI.Social.Activity.SubjectLive,
                 %{
                   verb: :create,
                   experienced_as: :create,
                   subject_id: id,
                   profile: profile,
                   character: character
                 }}
              ]

            creator_id when is_binary(creator_id) ->
              debug("could only find a creator_id")
              # debug(activity)
              # debug(object)
              [
                {Bonfire.UI.Social.Activity.SubjectLive,
                 %{verb: :create, experienced_as: :create, subject_id: creator_id}}
              ]

            other ->
              error(other, "invalid creator")

              # [Bonfire.UI.Social.Activity.NoSubjectLive]
              [
                {Bonfire.UI.Social.Activity.SubjectLive,
                 %{verb: :create, experienced_as: :create}}
              ]
          end
        )

  def prepare_reply_to(%{
        id: activity_id,
        reply_to:
          %{
            post_content: %{id: _id},
            created: %{
              creator: %{
                character: %{id: creator_id} = _subject_character,
                profile: %{id: _} = _subject_profile
              }
            }
          } = reply_to
      }) do
    debug("we have a reply_to, preloaded with post_content")

    %{
      activity_id: activity_id,
      object: reply_to,
      subject_id: creator_id,
      activity: reply_to
    }
  end

  def prepare_reply_to(%{
        id: activity_id,
        reply_to:
          %{
            id: reply_to_id,
            created: %{
              creator: %{
                character: %{id: _} = subject_character,
                profile: %{id: creator_id} = subject_profile
              }
            }
          } = reply_to
      })
      when is_binary(reply_to_id) do
    debug("we have another kind of reply_to, preloaded with creator")

    %{
      activity_id: activity_id,
      object: reply_to,
      # object_type: Types.object_type(reply_to),
      subject_id: creator_id,
      activity: %{
        # Activities.load_object(reply_to, skip_boundary_check: true),
        subject: %{
          profile: subject_profile,
          character: subject_character
        }
      }
    }
  end

  def prepare_reply_to(%{id: activity_id, reply_to: reply_to})
      when is_struct(reply_to, Bonfire.Files.Media) do
    debug("we have a media-only reply_to, preloading its direct creator")

    reply_to =
      repo().maybe_preload(reply_to, [creator: [profile: [:icon], character: []]], force: true)

    case reply_to do
      %{
        creator: %{
          id: creator_user_id,
          character: %{id: _} = character,
          profile: %{id: _} = profile
        }
      }
      when is_binary(creator_user_id) ->
        %{
          activity_id: activity_id,
          object: reply_to,
          subject_id: creator_user_id,
          activity: %{
            subject_id: creator_user_id,
            subject: %{id: creator_user_id, profile: profile, character: character}
          }
        }

      _ ->
        # creator unresolvable — generic shape (renders without an author)
        %{activity_id: activity_id, object: reply_to, subject_id: true, activity: %{subject: nil}}
    end
  end

  def prepare_reply_to(%{
        id: activity_id,
        reply_to:
          %{
            id: _reply_to_id
          } = reply_to
      }) do
    debug("we have another kind of reply_to, but no creator")

    %{
      activity_id: activity_id,
      object: reply_to,
      # object_type: Types.object_type(reply_to),
      subject_id: true,
      activity: %{
        # Activities.load_object(reply_to, skip_boundary_check: true),
        subject: nil
      }
    }
  end

  # def prepare_reply_to(
  #       %{
  #         id: activity_id,
  #         reply_to:
  #           %{
  #             id: reply_to_id
  #           } = replied
  #       }
  #     )
  #     # other kind of reply
  #     when is_binary(reply_to_id) do
  #   maybe_load_in_reply_to(replied, activity_id, current_user: current_user(assigns))
  # end

  # def prepare_reply_to(
  #       %{id: object_id, thread: %{id: thread_id} = thread}
  #     )
  #     when object_id != thread_id,
  #     do: maybe_load_in_reply_to(thread, thread_id, current_user: current_user(assigns))

  def prepare_reply_to(%{replied: %{id: _} = replied}),
    do: prepare_reply_to(replied)

  def prepare_reply_to(_),
    do: nil

  @doc """
  Checks the reply context mode setting and returns appropriate components.

  Modes:
  - `:reply_to` (default) - Show the post being replied to
  - `:minimal` - Show just a "Replied in thread" label
  """
  def component_maybe_reply_context(
        reply_to,
        showing_within,
        activity_inception,
        viewing_main_object,
        thread_mode,
        thread_id,
        thread_title,
        activity_component_id,
        opts
      ) do
    current_user_context = Keyword.get(opts, :current_user_context)

    reply_context_mode =
      Settings.declare_and_get(
        [
          category: :discussions_feeds,
          order: 2,
          name: l("Reply context in feeds"),
          description: l("Choose what to show above replies in your feed"),
          scopes: [:user, :instance],
          type: {:enum, [:reply_to, :minimal]},
          labels: %{
            reply_to: l("Show post being replied to"),
            minimal: l("Show only 'Replied in thread' label")
          }
        ],
        [Bonfire.UI.Social.ActivityLive, :reply_context_mode],
        :reply_to,
        current_user_context
      )

    case reply_context_mode do
      :minimal
      when showing_within in [:feed, :profile] and is_nil(activity_inception) and
             not is_nil(reply_to) ->
        [{Bonfire.UI.Social.Activity.RepliedInThreadIndicatorLive, %{}}]

      _ ->
        component_maybe_in_reply_to(
          reply_to,
          showing_within,
          activity_inception,
          viewing_main_object,
          thread_mode,
          thread_id,
          thread_title,
          activity_component_id
        )
    end
  end

  # @decorate time()
  def component_maybe_in_reply_to(
        reply_to,
        showing_within,
        activity_inception,
        viewing_main_object,
        thread_mode,
        thread_id,
        thread_title,
        activity_component_id
      )

  def component_maybe_in_reply_to(
        reply_to,
        showing_within,
        activity_inception,
        viewing_main_object,
        thread_mode,
        _thread_id,
        _thread_title,
        _activity_component_id
      )
      # cases where we do not show reply_to
      when is_nil(reply_to) or
             showing_within == :notifications or
             (not is_nil(activity_inception) or
                (viewing_main_object != true and
                   showing_within in [:thread, :thread_embed, :smart_input, :pinned] and
                   thread_mode != :flat)),
      do: []

  def component_maybe_in_reply_to(
        %{object: %{id: reply_to_id}},
        showing_within,
        _,
        _,
        thread_mode,
        thread_id,
        _,
        _
      )
      when thread_mode == :flat and reply_to_id == thread_id and
             showing_within in [:thread, :thread_embed, :messages],
      do: []

  def component_maybe_in_reply_to(
        %{
          activity_id: activity_id,
          subject_id: subject_id,
          activity: activity,
          object: %{id: object_id} = reply_to_object
        } = _reply_to,
        _,
        _,
        _,
        _,
        thread_id,
        thread_title,
        activity_component_id
      ) do
    debug(reply_to_object, "we have a reply_to, preloaded with post_content?")

    Bonfire.Common.Cache.put("has_reply_to:#{activity_id}", true)

    [
      {Bonfire.UI.Social.ActivityLive,
       %{
         id: "reply_to-#{activity_component_id}-#{object_id}",
         activity_inception: activity_id,
         # show the reply_to parent's full byline + body (the "post with reply" design)
         show_minimal_subject_and_note: false,
         viewing_main_object: false,
         # share thread context with parent so the nested article computes a
         # /discussion/{thread_id}/... permalink (matching the reply) instead
         # of falling back to path(object) which yields /discuss/{id}
         thread_id: thread_id,
         thread_title: thread_title,
         object: reply_to_object,
         object_type: Types.object_type(reply_to_object),
         subject_id: subject_id,
         activity: activity,
         cw: sensitive?(activity)
         #  || e(reply_to_object, :summary, nil) != nil <-- summary is not a replacement for cw
       }
       |> prepare_assigns()}
    ]
  end

  # def component_maybe_in_reply_to(
  #       %{activity_id: activity_id, object: %Ecto.Association.NotLoaded{}},
  #       showing_within,
  #       _,
  #       viewing_main_object,
  #       thread_mode,
  #       _,
  #       _,
  #       _
  #     )
  #     when viewing_main_object != true and (showing_within != :thread or thread_mode == :flat) do
  #   case Bonfire.Common.Cache.get("has_reply_to:#{activity_id}") do
  #     {:ok, true} ->
  #       debug("reply_to was not loaded")

  #       [
  #         {:html,
  #          """
  #          <div role="status" class="space-y-2.5 animate-pulse max-w-[50%] mb-2">
  #          <div class="flex items-center w-full space-x-2">
  #          <div class="h-2.5 bg-fill-strong rounded-full w-10"></div>
  #          <div class="h-2.5 bg-fill-strong rounded-full w-24"></div>
  #          <div class="h-2.5 bg-fill-strong rounded-full w-full"></div>
  #          </div>
  #          <span class="sr-only">Loading...</span>
  #          </div>

  #          """}
  #       ]

  #     _ ->
  #       debug(id, "no has_reply_to in cache")
  #       []
  #   end
  # end

  def component_maybe_in_reply_to(a, _, _, _, _, _, _, _) do
    debug(a, "cannot determine if there's a reply_to")
    []
  end

  def name_or_text(%{post_content: %{name: _} = post_content} = _data),
    do: name_or_text(post_content)

  def name_or_text(%{named: %{name: name}} = _data), do: name

  def name_or_text(%{name: _} = data),
    do: e(data, :name, nil) || e(data, :summary, nil) || e(data, :html_body, nil)

  def name_or_text(_data), do: nil

  # @decorate time()
  # def maybe_load_in_reply_to(
  #       %{
  #         id: reply_to_id
  #       } = replied,
  #       activity_inception,
  #       opts
  #     ) do
  #   warn("FIXME: avoid n+1 and preload at feed level")
  #   reply_to_activity = load_reply_to(replied, opts)

  #      %{
  #        object: e(reply_to_activity, :object, nil),
  #        # |> IO.inspect,
  #        activity: reply_to_activity |> Map.delete(:object),
  #      }
  # end

  # def load_reply_to(reply_to, opts) do
  #   reply_to =
  #     Activities.load_object(reply_to, opts)
  #     # |> debug()

  #   %{
  #     object: reply_to,
  #     subject: %{
  #       profile: e(reply_to, :created, :creator_profile, nil),
  #       character: e(reply_to, :created, :creator_character, nil)
  #     }
  #   }
  # end

  # @decorate time()
  def component_object(object, object_type, assigns \\ %{})

  # def component_object(%{profile: %{id: _}}, object_type, _)
  #     when object_type not in [:group, :topic],
  #     do: [Bonfire.UI.Me.Preview.CharacterLive]
  # def component_object(%{character: %{id: _}}, object_type, _)
  #     when object_type not in [:group, :topic],
  #     do: [Bonfire.UI.Me.Preview.CharacterLive]
  # def component_object(_, Bonfire.Data.Identity.User, _),
  #   do: [Bonfire.UI.Me.Preview.CharacterLive]

  def component_object(object, type, assigns) when is_atom(type) and not is_nil(type) do
    component_for_object_type(type, object, assigns)
  end

  def component_object(%{} = object, object_type, assigns) do
    case object_type || Types.object_type(object) do
      type when is_atom(type) and not is_nil(type) ->
        debug(type, "component object_type recognised")
        component_for_object_type(type, object, assigns)

      _ ->
        warn(
          object_type || object,
          "use UnknownLive because component object_type NOT detected"
        )

        [Bonfire.UI.Social.Activity.UnknownLive]
    end
  end

  def component_object(_, _, _) do
    debug("activity has no object")
    []
  end

  # Articles are rendered by a component registered (by bonfire_articles) under
  # `config :bonfire, :ui, object_preview: [{:article, …}]`, resolved dynamically so
  # there's no compile-time dependency on that extension. `assigns` carries
  # `primary_image` (see `component_object/3` call site).
  def component_for_object_type(:article, object, assigns) do
    component_def_for(:object_preview, :article, object, fn _, _ ->
      [Bonfire.UI.Social.Activity.NoteLive]
    end)
    |> Enum.map(fn
      {mod, _a} -> {mod, assigns}
      mod -> {mod, assigns}
    end)
  end

  def component_for_object_type(
        Bonfire.Data.Social.Post,
        %{post_content: %{html_body: _}},
        assigns
      ),
      do: [{Bonfire.UI.Social.Activity.NoteLive, assigns}]

  def component_for_object_type(Bonfire.Data.Social.Post, %{html_body: _}, assigns),
    do: [{Bonfire.UI.Social.Activity.NoteLive, assigns}]

  def component_for_object_type(Bonfire.Data.Social.PostContent, _, assigns),
    do: [{Bonfire.UI.Social.Activity.NoteLive, assigns}]

  def component_for_object_type(Bonfire.Data.Social.Post, _object, _) do
    debug("post with no text content (eg. only with attachments)")
    []
  end

  def component_for_object_type(Bonfire.Data.Social.Message, _, assigns),
    do: [{Bonfire.UI.Social.Activity.NoteLive, assigns}]

  # def component_for_object_type(type, _) when type in [Bonfire.Data.Identity.User],
  #   do: [Bonfire.UI.Me.Preview.CharacterLive]
  # def component_for_object_type(type, _) when type in [Bonfire.Data.Social.Follow],
  #   do: [Bonfire.UI.Me.Preview.CharacterLive]

  # def component_for_object_type(type, _) when type in [:group],
  #   do: [Bonfire.UI.Groups.Preview.GroupLive]

  # def component_for_object_type(type, _) when type in [:topic, Bonfire.Classify.Category],
  #   do: [Bonfire.Classify.Web.Preview.CategoryLive]

  # def component_for_object_type(type, object) when type in [ValueFlows.EconomicEvent],
  #   do: [Bonfire.UI.ValueFlows.Preview.EconomicEventLive.activity_component(object)]

  # def component_for_object_type(type, _) when type in [ValueFlows.EconomicResource],
  #   do: [Bonfire.UI.ValueFlows.Preview.EconomicResourceLive]

  # # TODO: choose between Task and other Intent types
  # def component_for_object_type(type, _) when type in [ValueFlows.Planning.Intent],
  #   do: [Bonfire.UI.ValueFlows.Preview.IntentTaskLive]

  def component_for_object_type(Bonfire.Data.Social.APActivity, object, assigns) do
    json =
      e(object, :json, nil)
      |> debug("APActivity json")

    types =
      List.wrap(e(json, "object", "type", nil) || e(json, "type", nil) || "Remote Activity")
      |> Enum.map(&String.capitalize/1)

    # Check for matching types in order of preference
    {type, component} =
      cond do
        Enum.any?(types, &(&1 == "Event")) ->
          {l("Event"), Bonfire.UI.Social.Activity.EventActivityStreamsLive}

        Enum.any?(types, &(&1 == "Arrive")) ->
          {l("Arrive"), Bonfire.UI.Social.Activity.ArriveActivityStreamsLive}

        # NOTE: probably not used now as they're being created as Media
        Enum.any?(types, &(&1 == "Video")) ->
          {l("Video"), Bonfire.UI.Social.Activity.VideoActivityStreamsLive}

        Enum.any?(types, &(&1 == "Edition" || &1 == "Book")) ->
          {l("Edition"), Bonfire.UI.Social.Activity.BookActivityStreamsLive}

        # a recipe (from cuisine.social) arrives as `["Note", "Preparation"]`, so the type is only
        # kept whole (rather than becoming a Post) when claimed via `AP_HANDLE_OBJECT_TYPES`
        Enum.any?(types, &(&1 == "Preparation")) ->
          {l("Recipe"), Bonfire.UI.Social.Activity.PreparationActivityStreamsLive}

        # NOTE: probably not used now as Article is being created as a Post and Page as Media
        Enum.any?(types, &(&1 == "Article" || &1 == "Page")) ->
          {l("Article"), Bonfire.UI.Social.Activity.ArticleActivityStreamsLive}

        # NOTE: probably not used now as they're being created as Media
        Enum.any?(types, &(&1 == "Audio" || &1 == "PodcastEpisode")) ->
          {l("Audio"), Bonfire.UI.Social.Activity.AudioActivityStreamsLive}

        true ->
          {List.first(types) || l("Remote Activity"),
           Bonfire.UI.Social.Activity.UnknownActivityStreamsLive}
      end

    # Events are self-contained cards (location shown in-card), so skip nested previews that would otherwise duplicate the location as an empty box below:
    # if "Event" in types, do: [], else: 
    # nested =
    #   nested_object_components(json)
    # an event's nested previews (its place, with a map) on its own page only, not in feeds
    nested =
      if "Event" in types and not e(assigns, :viewing_main_object, false),
        do: [],
        else: nested_object_components(json)

    [
      {component, Enum.into(%{json: json, object_type_readable: type}, assigns)}
    ] ++ nested
  end

  # def component_for_object_type(type, object) when type in [ValueFlows.Process], do: [Bonfire.UI.ValueFlows.Preview.ProcessListLive.activity_component(object)]

  # def component_for_object_type(type, object, _assigns) when is_atom(type) and not is_nil(type) do
  #   component_def_for(:object_preview, type, object, &component_object_fallback/2)
  # end
  # a card that shows its primary image as a cover (`primary_image_as_cover?/0`) gets it, added to the assigns its config gives
  def component_for_object_type(type, object, assigns) when is_atom(type) and not is_nil(type) do
    component_def_for(:object_preview, type, object, &component_object_fallback/2)
    |> maybe_with_primary_image(e(assigns, :primary_image, nil))
  end

  def component_for_object_type(type, object, _assigns) do
    component_object_fallback(type, object)
  end

  defp maybe_with_primary_image(components, nil), do: components

  defp maybe_with_primary_image(components, primary_image) do
    Enum.map(components, fn
      {mod, a} when is_map(a) -> {mod, Map.put(a, :primary_image, primary_image)}
      {mod, a} when is_list(a) -> {mod, Keyword.put(a, :primary_image, primary_image)}
      mod when is_atom(mod) -> {mod, %{primary_image: primary_image}}
      other -> other
    end)
  end

  defp component_def_for(key, type, object, fallback) when is_atom(type) and not is_nil(type) do
    case Config.get([:ui, key, type]) do
      nil ->
        if is_function(fallback), do: fallback.(type, object), else: [fallback]

      module when is_atom(module) ->
        [module]

      module_def when is_list(module_def) ->
        module_def

      module_def when is_tuple(module_def) ->
        [module_def]

      module_fun when is_function(module_fun) ->
        # such functions (eg. `ProcessListLive.activity_component/1`) return a single `{module, assigns}` tuple, but callers concatenate a list
        List.wrap(module_fun.(object))

      other ->
        error(other, "Unrecognised object_preview config")
        if is_function(fallback), do: fallback.(type, object), else: [fallback]
    end
    |> debug("component from config")
  end

  defp component_object_fallback(_object_type, %{profile: %{id: _}}),
    do: [Bonfire.UI.Me.Preview.CharacterLive]

  defp component_object_fallback(_object_type, %{character: %{id: _}}),
    do: [Bonfire.UI.Me.Preview.CharacterLive]

  defp component_object_fallback(type, %{} = object) when type == Bonfire.Files.Media,
    do: [{Bonfire.UI.Social.Activity.MediaLive, %{media: object, media_text_up_font?: true}}]

  defp component_object_fallback(type, %{named: %{name: name}} = object)
       when type == Bonfire.Tag.Hashtag do
    [{LinkLive, label: "##{name}", to: path(object, [], preload_if_needed: false)}]
  end

  defp component_object_fallback(_type, %{name: name} = object) do
    [{LinkLive, label: name, to: path(object, [], preload_if_needed: false)}]
  end

  defp component_object_fallback(_type, %{named: %{name: name}} = object) do
    [{LinkLive, label: name, to: path(object, [], preload_if_needed: false)}]
  end

  defp component_object_fallback(type, _object) do
    warn(type, "no component set up for object_type, fallback to UnknownLive")

    [Bonfire.UI.Social.Activity.UnknownLive]
  end

  # `inline`: what `split_inline_media/3` found
  defp primary_image_and_component_maybe_attachments(
         object_type,
         activity,
         object,
         inline,
         viewing_main_object
       ) do
    do_primary_image_and_component_maybe_attachments(
      id(object) || id(activity),
      inline[:media],
      object_type,
      inline,
      viewing_main_object
    )

    # |> debug("prim_img")
  end

  # the object's attached media, the media its body places and the body cut there, in one pass (`Bonfire.Files.InlineMedia.split/3`), cut with the options its body is rendered with (`Bonfire.UI.Common.HtmlBodyLive`, which a note never gives `is_remote`)
  # `remote_media_scope`: for the media of a remote object, where the presets keep it (see `Bonfire.Files.RemoteMediaPresets.scope/2`): what they keep here and has no file yet is marked, so it shows as a link to its origin (`MediaLive`, and the body's images through `split/3`); nil for a local object
  defp split_inline_media(activity, object, remote_media_scope) do
    # e(activity, :files, nil) || e(object, :files, nil) || e(activity, :media, nil) ||
    #   e(object, :media, nil),
    # the first that has any: an empty list is truthy, so a loaded but empty `activity.files` hid the object's own
    media =
      Enum.find_value(
        [
          e(activity, :files, nil),
          e(object, :files, nil),
          e(activity, :media, nil),
          e(object, :media, nil)
        ],
        &Enums.filter_empty(&1, nil)
      )

    media =
      if remote_media_scope,
        do:
          maybe_apply(Bonfire.Files.RemoteMedia, :mark_pending, [media, remote_media_scope],
            fallback_return: media
          ),
        else: media

    maybe_apply(
      Bonfire.Files.InlineMedia,
      :split,
      [
        media,
        e(object, :post_content, :html_body, nil),
        Bonfire.UI.Common.HtmlBodyPartsLive.parts_opts(Bonfire.UI.Common.HtmlBodyLive.rich_opts())
      ],
      fallback_return: %{parts: nil, inline_media: %{}, unplaced: List.wrap(media)}
    )
    |> Map.put(:media, media)
  end

  # defp primary_image_and_component_maybe_attachments(_, _activity, _object, _activity_inception), do: []

  # `restricted_primary_image/2` moved to `Bonfire.Social.RestrictedContent.preview/2` on 2 November, shared with the API's statuses

  # `body`: the object's body, whose media (see `Bonfire.Files.InlineMedia`) are shown there, where they sit, rather than in the attachment list; or what `Bonfire.Files.InlineMedia.split/3` already found in it
  # `viewing_main_object`: on the object's own page a card may not take the cover (see `split_media_for_cover/3`)
  def do_primary_image_and_component_maybe_attachments(
        id,
        files,
        object_type,
        body \\ nil,
        viewing_main_object \\ false
      )

  def do_primary_image_and_component_maybe_attachments(
        _id,
        files,
        object_type,
        body,
        viewing_main_object
      )
      when (is_list(files) and files != []) or is_map(files) do
    # for articles, the media flagged as `primary_image` becomes the cover; any
    # remaining attachments still render via MediaLive like they do for posts
    # {primary_image, files} =
    #   if object_type == :article, do: Bonfire.Files.split_primary_image(files), else: {nil, files}
    # whichever card shows its primary image as a cover says so (articles, events), rather than a list of types here
    {primary_image, files} =
      if primary_image_as_cover?(object_type),
        do: split_media_for_cover(object_type, files, viewing_main_object),
        else: {nil, files}

    files =
      if is_list(files) do
        unplaced =
          case body do
            %{unplaced: unplaced} ->
              unplaced

            body ->
              maybe_apply(Bonfire.Files.InlineMedia, :split, [files, body],
                fallback_return: %{unplaced: files}
              )[:unplaced]
          end

        Enum.filter(files, &(&1 in unplaced))
      else
        files
      end

    {primary_image,
     if files == [] or is_nil(files) do
       []
     else
       [{Bonfire.UI.Social.Activity.MediaLive, %{media: files}}]
     end}
  end

  # when the object IS itself a media (link/article/image/audio/video/Media),
  # it is already rendered by its own object component — don't also emit a
  # (never-resolving) attachment skeleton from the cached media counts
  def do_primary_image_and_component_maybe_attachments(
        _id,
        _other,
        object_type,
        _body,
        _viewing_main_object
      )
      when object_type in [
             Bonfire.Files.Media,
             :link,
             :article,
             :image,
             :audio,
             :video
           ] do
    {nil, []}
  end

  def do_primary_image_and_component_maybe_attachments(
        id,
        other,
        _object_type,
        _body,
        _viewing_main_object
      ) do
    # use cached amounts of images to display from MediaLive in case media is preloaded async
    case Bonfire.Common.Cache.get("num_media:#{id}") do
      {:ok, %{} = media_skeleton} ->
        {nil,
         [
           {Bonfire.UI.Social.Activity.MediaSkeletonLive, media_skeleton_assigns(media_skeleton)}
         ]}

      {:ok, [_, _, _, _] = media_skeleton} ->
        {nil,
         [
           {Bonfire.UI.Social.Activity.MediaSkeletonLive, media_skeleton_assigns(media_skeleton)}
         ]}

      {:ok, nil} ->
        {nil, []}

      _ ->
        debug(other, "no files")
        {nil, []}
    end
  end

  # the card may split its media itself (`split_media/2`, given whether the object's own page is shown: the cover, and the media to list), else the primary image is the cover and the rest is listed
  defp split_media_for_cover(object_type, files, viewing_main_object) do
    with module when is_atom(module) and not is_nil(module) <-
           Bonfire.Common.Config.get([:ui, :object_preview, object_type]),
         true <- Code.ensure_loaded?(module) and function_exported?(module, :split_media, 2) do
      module.split_media(files, viewing_main_object)
    else
      _ -> Bonfire.Files.split_primary_image(files)
    end
  end

  @doc "Whether the card registered for `object_type` (`[:ui, :object_preview]`) shows the object's primary image as its cover, which it says with `primary_image_as_cover?/0`."
  def primary_image_as_cover?(object_type) do
    case Bonfire.Common.Config.get([:ui, :object_preview, object_type]) do
      module when is_atom(module) and not is_nil(module) ->
        maybe_apply(module, :primary_image_as_cover?, [], fallback_return: false) == true

      _ ->
        false
    end
  end

  defp media_skeleton_assigns(%{} = media_skeleton) do
    %{
      multimedia_count: Map.get(media_skeleton, :multimedia_count, 0),
      image_count: Map.get(media_skeleton, :image_count, 0),
      video_count: Map.get(media_skeleton, :video_count, 0),
      gif_count: Map.get(media_skeleton, :gif_count, 0),
      visual_count: Map.get(media_skeleton, :visual_count, 0),
      link_count: Map.get(media_skeleton, :link_count, 0),
      visible_link_count:
        Map.get(media_skeleton, :visible_link_count, Map.get(media_skeleton, :link_count, 0)),
      link_preview_count: Map.get(media_skeleton, :link_preview_count, 0),
      no_cover_links?: Map.get(media_skeleton, :no_cover_links?, false),
      small_icon_links?: Map.get(media_skeleton, :small_icon_links?, false)
    }
  end

  defp media_skeleton_assigns([multimedia_count, image_count, gif_count, link_count]) do
    %{
      multimedia_count: multimedia_count,
      image_count: image_count,
      video_count: 0,
      gif_count: gif_count,
      visual_count: image_count + gif_count,
      link_count: link_count,
      visible_link_count: link_count,
      link_preview_count: 0,
      no_cover_links?: link_count > 1,
      small_icon_links?: link_count > 1
    }
  end

  # @decorate time()
  def component_actions(
        experience,
        activity,
        object_type,
        showing_within,
        activity_inception,
        viewing_main_object
      )

  # don't show any
  def component_actions(_, _, _, showing_within, activity_inception, _)
      when not is_nil(activity_inception) and showing_within != :thread,
      do: []

  def component_actions(_, _, _, showing_within, _, _)
      when showing_within in [:smart_input, :pinned],
      do: []

  # Quote request notifications show a custom footer with quote preview + accept/decline buttons
  def component_actions(:quote_request, activity, _, _, _, _) do
    [{Bonfire.UI.Social.Activity.QuoteRequestFooterLive, %{activity: activity}}]
  end

  # WIP: THIS NEEDS TO BE REFACTORED ACCORDING TO actions_for_object_type
  # Flag activities get the moderation action menu (Mediate / Take action),
  # not the regular post actions.
  def component_actions(:flag, _, _, _, _, _), do: [Bonfire.UI.Moderation.FlaggedActionsLive]

  # def component_actions(_, activity, _, _, _, true) do
  #   [Bonfire.UI.Social.Activity.MainObjectInfoLive] ++ component_actions(nil, activity, nil)
  # end

  def component_actions(_, activity, object_type, _, _, _) when not is_nil(object_type) do
    actions_for_object_type(activity, object_type)
  end

  def component_actions(_, _, _, _, _, _), do: []

  # WIP: Customize actions for each activity type
  def actions_for_object_type(_activity, type)
      when type in [Bonfire.Data.Identity.User, Bonfire.Data.Identity.Character],
      do: []

  def actions_for_object_type(_activity, type) when type == Bonfire.Data.Social.Flag, do: []

  def actions_for_object_type(_activity, type)
      when type in [Bonfire.Data.Social.Post, Bonfire.Data.Social.PostContent],
      do: [Bonfire.UI.Social.Activity.ActionsLive]

  # def actions_for_object_type(activity, type)
  #     when type in [Bonfire.Classify.Category],
  #     do: [Bonfire.Classify.Web.CategoryActionsLive]

  # def actions_for_object_type(_activity, type)
  #     when type in [Bonfire.Classify.Category],
  #     do: []

  # def actions_for_object_type(activity, type) when type in [ValueFlows.EconomicEvent],
  #   do: [
  #   {Bonfire.UI.ValueFlows.Preview.EventActionsLive,
  #    %{object: e(activity, :object, :resource_inventoried_as, nil) || e(activity, :object, nil)}}
  # ]

  # def actions_for_object_type(activity, type) when type in [ValueFlows.EconomicResource],
  #   do: [Bonfire.UI.ValueFlows.Preview.ProcessActionsLive]

  # def actions_for_object_type(_activity, type) when type in [ValueFlows.Planning.Intent],
  #   do: []

  # def actions_for_object_type(_activity, type) when type in [ValueFlows.Process],
  #   do: []

  def actions_for_object_type(activity, type) when is_atom(type) and not is_nil(type) do
    component_def_for(:object_actions, type, activity, Bonfire.UI.Social.Activity.ActionsLive)
  end

  def actions_for_object_type(_activity, type) do
    debug(type, "No specific actions defined fot this type")
    [Bonfire.UI.Social.Activity.ActionsLive]
    # [Bonfire.UI.Social.Activity.NoActionsLive]
  end

  # def reply_to_display(%Needle.Pointer{} = reply_to) do
  #   Bonfire.Common.Needles.get!(reply_to)
  #   |> repo().maybe_preload([:post_content])
  #   |> repo().maybe_preload([:profile, :character])
  #   |> reply_to_display()
  # end
  # def reply_to_display(%{post_content: post_content} = _post), do: post_content |> reply_to_display()
  # def reply_to_display(%{profile: profile, character: character}), do: Map.merge(profile, character) |> reply_to_display()

  # def reply_to_display(%{name: name} = reply_to) when is_binary(name) and name !="", do: "commented on " <> object_link(name, reply_to)
  # def reply_to_display(%{summary: summary} = reply_to) when is_binary(summary) and summary !="", do: "responded to " <> object_link(summary, reply_to)
  # def reply_to_display(%{html_body: html_body} = reply_to), do: "responded to " <> object_link(html_body, reply_to, "hover:underline italic")

  # # TODO: use live_redirect
  # def object_link(text, %{character: %{username: username}}, class \\ "hover:underline font-bold"), do: "<a class='#{class}' href='/user/#{username}'>#{text}</a>"
  # def object_link(text, %{id: id}, class), do: "<a class='#{class}' href='/discussion/#{id}'>#{text}</a>"

  def component_id(id, fallback, activity_inception \\ nil)

  def component_id(id, _fallback, activity_inception) when is_binary(id) do
    # This is already deterministic, but ensure consistent format
    "#{activity_inception}activity_#{id}"
  end

  def component_id(_id, fallback, activity_inception) do
    # Ensure the fallback is also deterministic
    fallback_id = if is_binary(fallback), do: fallback, else: "fallback"
    "#{activity_inception}#{fallback_id}"
  end

  @doc """
  Returns a list of components for rendering nested object previews in APActivity JSON.
  Uses the stored metadata to determine which fields have preloaded pointers.
  Reuses existing component_object/3 logic to keep it DRY.
  """
  def nested_object_components(json) when is_map(json) do
    preloaded_fields = Map.get(json, "__bonfire_preloaded_fields__", [])

    if preloaded_fields != [] do
      Enum.flat_map(preloaded_fields, fn path ->
        field_str = Enum.join(path, ".")

        # path is now a list of keys for nested fields
        case get_in(json, path) do
          %{"nested_object" => pointer_object} = _field_data when is_map(pointer_object) ->
            nested_object_preview_components(
              field_str,
              Types.object_type(pointer_object),
              pointer_object
            )

          list when is_list(list) ->
            list
            |> Enum.with_index()
            |> Enum.flat_map(fn {item, index} ->
              case item do
                %{"nested_object" => pointer_object} = _item_data when is_map(pointer_object) ->
                  nested_object_preview_components(
                    "#{field_str}[#{index}]",
                    Types.object_type(pointer_object),
                    pointer_object
                  )

                _ ->
                  []
              end
            end)

          _ ->
            []
        end
      end)
    else
      []
    end
  end

  def nested_object_components(_), do: []

  defp nested_object_preview_components(field_str, Bonfire.Data.Social.Activity, pointer_activity) do
    [
      {Bonfire.UI.Social.ActivityLive,
       %{
         id: "nested_object_#{field_str}_#{id(pointer_activity)}",
         activity: pointer_activity,
         object: nil,
         activity_inception: "nested_#{field_str}",
         showing_within: :nested_preview,
         viewing_main_object: false,
         hide_actions: true,
         class: ""
       }
       |> prepare_assigns()}
    ]
  end

  defp nested_object_preview_components(field_name, object_type, pointer_object) do
    # Reuse the existing component_object logic but wrap it in a preview container
    object_components = component_object(pointer_object, object_type, %{})

    # Wrap each component with preview styling and add a header
    _preview_header = [
      {:html, "<h4 class=\"text-sm font-medium text-muted mb-2\">#{field_name}:</h4>"}
    ]

    preview_components =
      Enum.map(object_components, fn
        {component_module, component_assigns} when is_map(component_assigns) ->
          {component_module,
           Map.merge(
             %{
               object: pointer_object,
               class: "",
               showing_within: :nested_preview,
               hide_actions: true
             },
             component_assigns
           )}

        {component_module, component_assigns} ->
          {component_module, component_assigns}

        component_module when is_atom(component_module) ->
          {component_module,
           %{
             object: pointer_object,
             class: "",
             showing_within: :nested_preview,
             hide_actions: true
           }}
      end)

    # preview_header ++ preview_components WIP temp removed to find a better way to show preview_header
    preview_components
  end

  @doc """
  Check if the object has quoted posts and return components to render them.
  When `cw` is truthy, wraps quoted posts in a hidden div that can be toggled
  by the CW button via `#cw_quotes_{activity_component_id}`.
  """
  def component_maybe_quote_post(activity_component_id, quotes, cw \\ nil) do
    case quotes do
      [] ->
        []

      quoted_objects when is_list(quoted_objects) ->
        quote_components =
          quoted_objects
          |> Enum.with_index()
          |> Enum.map(fn {quoted_object, index} ->
            id = "#{activity_component_id}_quoted_post_#{index}_#{id(quoted_object)}"

            {Bonfire.UI.Social.ActivityLive,
             %{
               id: id,
               activity: quoted_object |> debug("quoted_object"),
               object: quoted_object,
               activity_inception: id,
               showing_within: :quote_preview,
               viewing_main_object: false,
               hide_actions: true,
               thread_url: nil,
               thread_id: id(quoted_object),
               class: "quote-preview"
             }
             |> prepare_assigns()}
          end)

        hidden_class = if cw, do: " hidden", else: ""

        [{:html, "<div id=\"cw_quotes_#{activity_component_id}\" class=\"#{hidden_class}\">"}] ++
          quote_components ++
          [{:html, "</div>"}]
    end
  end

  # nil when there's no media to open. A cover isn't counted: it stays visible
  defp count_media_behind_warning([], placed, _primary_image) when placed in [nil, %{}], do: nil

  defp count_media_behind_warning(attachments_component, placed, primary_image) do
    alias Bonfire.UI.Social.Activity.MediaLive

    attached =
      Enum.flat_map(attachments_component, fn
        {MediaLive, %{media: media}} -> List.wrap(media)
        _ -> []
      end)

    # as media, since an attachment row's id is the post's
    cover_ids = primary_image |> List.wrap() |> MediaLive.the_medias() |> Enum.map(&id/1)

    (attached ++ Map.values(placed || %{}))
    |> MediaLive.the_medias()
    # `placed` is keyed by URL, and one media can have several
    |> Enum.uniq_by(&id/1)
    |> Enum.reject(&(id(&1) in cover_ids))
    |> MediaLive.count_files()
  end

  # `CWLive` toggles this wrapper, as it does for quoted posts
  defp component_maybe_media_behind_warning({component, assigns}, activity_component_id, cw)
       when component in [
              Bonfire.UI.Social.Activity.MediaLive,
              Bonfire.UI.Social.Activity.MediaSkeletonLive
            ] and cw not in [nil, false] do
    assigns =
      if component == Bonfire.UI.Social.Activity.MediaLive,
        do: Map.merge(assigns || %{}, %{cw: true, behind_warning: true}),
        else: assigns

    [
      {:html, "<div id=\"cw_media_#{activity_component_id}\" class=\"hidden\">"},
      {component, assigns},
      {:html, "</div>"}
    ]
  end

  defp component_maybe_media_behind_warning(other, _activity_component_id, _cw), do: [other]

  # an activity's own name (a lock's reason, a flag's comment, …), shown whenever a feed preloaded it (`:activity_name`), whatever it means for that verb
  defp component_maybe_activity_name(activity) do
    case e(activity, :named, :name, nil) do
      name when is_binary(name) and name != "" ->
        [{Bonfire.UI.Social.Activity.ActivityNameLive, %{name: name}}]

      _ ->
        []
    end
  end

  defp component_maybe_hashtags_footer(hashtags) do
    case hashtags do
      [_ | _] ->
        [{Bonfire.UI.Social.Activity.HashtagsFooterLive, %{hashtags: hashtags}}]

      _ ->
        []
    end
  end
end
