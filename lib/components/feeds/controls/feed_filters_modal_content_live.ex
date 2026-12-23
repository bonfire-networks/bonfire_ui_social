defmodule Bonfire.UI.Social.FeedFiltersModalContentLive do
  @moduledoc """
  Shared filter editor for feeds and search. Rows expand inline to edit their values; changes stay pending until Apply, unless the host sets `apply_on_change` (the customize-feed widget), where each applies at once.

  Extensions can add rows of their own for a filter they own (eg. geolocate's "Nearby"): a stateless component declared with `declare_feed_filter_control/2` (see `Bonfire.UI.Common.FeedFilterControlModule`), shown when the host's `sections` names it. Its events carry the extension's prefix and reach that extension's `LiveHandler` with this component's socket, which changes the draft through `put_pending/2`.

  Hosts supply available rows, type options, draft identity and an explicit Apply recipient. Component recipients receive `apply_filters` through `send_update`; the parent LiveView receives `{__MODULE__, :apply, filters}`.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  # the pending filters live in this component's state only until they are applied
  @guest_allowed_events ~w(apply set_filter any_media clear_media reset_pending set_tags set_instances)

  alias Bonfire.Social.FeedFilters

  @filter_fields [
    origin: [:origin],
    hide_own: [:exclude_subjects],
    from_people: [:subjects],
    not_people: [:exclude_subjects],
    hashtags: [:tags],
    time_range: [:time_limit],
    # only for hosts that list it (see `@host_only_sections`)
    time_before: [:time_limit_before],
    # also only for hosts that list them: who could see it, and which items to keep because of who took part
    visibility: [:visibility],
    exclude_interacted: [:exclude_interacted],
    exclude_threads: [:exclude_threads],
    exclude_followed_by: [:exclude_followed_by],
    # when things happen (eg. events), not when they were published
    happening: [:time_span, :happening_from, :happening_until],
    sort_order: [:sort_by, :sort_order],
    object_types: [:object_types, :exclude_object_types],
    activity_types: [:activity_types, :exclude_activity_types],
    media_types: [:media_types, :exclude_media_types],
    subject_types: [:subject_types, :exclude_subject_types],
    circles: [:subject_circles, :exclude_subject_circles],
    save_preset: []
  ]

  # rows a host only gets by listing them in its `sections`: `sections/0` leaves them out, so feeds don't show them. `time_before` ("Older than") narrows to old things, which suits deleting them but not browsing a feed
  @host_only_sections [
    :time_before,
    :visibility,
    :exclude_interacted,
    :exclude_threads,
    :exclude_followed_by
  ]

  @doc "Optional heading rendered above the rows (eg. \"Refine\"); the Reset action sits on the same line."
  prop title, :string, default: nil
  prop show_reset, :boolean, default: true
  prop event_target, :any, default: nil
  prop feed_id, :any, default: nil
  prop feed_name, :any, default: nil
  prop context_key, :any, default: nil
  prop apply_to, :any, default: :parent
  prop description, :string, default: nil
  prop object_types, :list, default: [:post, :article, "Edition", :Event]
  prop media_types, :list, default: [:link, :image, :video, :audio, :research]
  prop feed_filters, :any, default: nil

  @doc "The choices of the Origin row, from `:all` (anywhere), `:local` (this instance) and `:remote` (other instances), for a host that cannot offer them all (eg. a prune of remote posts has no use for `:local`). Limitation: it only hides choices; the host must still refuse the filters it cannot take."
  prop origin_choices, :list, default: [:all, :local, :remote]

  @doc "The choices of the \"Who could see it\" row that the host fixes (eg. `[:public]`): they stay shown and selected, the others are disabled, and `visibility_locked_reason` is shown as the reason. Limitation: it only locks the row; the host must still force the filter it fixes."
  prop visibility_locked, :list, default: nil
  prop visibility_locked_reason, :string, default: nil

  @doc "Whether the sort row offers sorting by when things happen even with no Happening filter, for a host that lists only things with dates (eg. the events page)."
  prop starts_sort, :boolean, default: false

  @doc "Whether each change applies at once, with no Apply button, as the sort and the switches of the customize-feed widget do, for the rows it shows above its \"Filters\"."
  prop apply_on_change, :boolean, default: false

  # prop sections, :list, default: Keyword.keys(@filter_fields)
  @doc "The rows to show; all of them (see `sections/0`) when not given, which includes the rows extensions declare."
  prop sections, :list, default: nil

  @doc """
  Available editor sections, so hosts can omit controls they already provide: the built-in rows, then the rows extensions declare (see `Bonfire.UI.Common.FeedFilterControlModule`).

  Limitations: the `:time_before` row ("Older than"), the `:visibility` row ("Who could see it") and the `:exclude_interacted`, `:exclude_threads` and `:exclude_followed_by` rows (what to keep because of who took part or who follows the author) are not in the list, so an editor given no `sections` doesn't show them. A host that wants them lists them in its own `sections`, eg. `sections() ++ [:time_before]`.
  """
  # def sections, do: Keyword.keys(@filter_fields)
  def sections(controls \\ Bonfire.UI.Common.FeedFilterControlModule.controls()) do
    Enum.uniq(
      (Keyword.keys(@filter_fields) -- @host_only_sections) ++ Enum.map(controls, & &1.name)
    )
  end

  data pending_filters, :map, default: nil
  # Applied filters and host context identify the draft.
  data init_state, :any, default: nil
  # lists of %{id: uid, name: name} maps, shown as LiveSelect tags
  data selected_authors, :list, default: []
  data selected_excluded_authors, :list, default: []
  # raw text inputs (parsed into pending_filters on change, kept raw so typing isn't janky)
  data pending_tags_text, :string, default: ""
  data pending_instances_text, :string, default: ""
  # the controls extensions declare (see `Bonfire.UI.Common.FeedFilterControlModule`)
  data controls, :list, default: []

  # what the controls extensions declare keep between events, by control name (written by that extension's LiveHandler); reset with the draft
  data control_state, :map, default: %{}

  def update(assigns, socket) do
    socket = assign(socket, assigns)
    context = assigns[:__context__] || socket.assigns[:__context__]
    sections = socket.assigns[:sections] || sections()

    filters =
      Enums.maybe_to_map(e(assigns, :feed_filters, nil) || socket.assigns[:feed_filters]) || %{}

    state = {filters, {socket.assigns.context_key, sections}}

    # Preserve drafts across parent re-renders, but not across applied-filter or context changes.
    socket =
      if socket.assigns[:init_state] == state do
        socket
      else
        my_circles =
          if :circles in sections and context do
            Bonfire.UI.Boundaries.SetBoundariesLive.circles_for_multiselect(
              context,
              :subject_circles
            ) || []
          else
            []
          end

        assign(socket,
          init_state: state,
          pending_filters: filters,
          control_state: %{},
          my_circles: my_circles,
          selected_authors: load_authors(filters[:subjects]),
          selected_excluded_authors: load_authors(filters[:exclude_subjects]),
          pending_tags_text:
            filters[:tags] |> List.wrap() |> Enum.map_join(" ", &("#" <> to_string(&1))),
          pending_instances_text:
            case filters[:origin] do
              domains when is_list(domains) and domains not in [[:local], [:remote]] ->
                Enum.join(domains, ", ")

              _ ->
                ""
            end
        )
      end

    {:ok,
     socket
     |> assign(sections: sections, controls: Bonfire.UI.Common.FeedFilterControlModule.controls())
     |> assign_derived()}
  end

  # Apply reads pending state rather than a phx-value snapshot from the last render.
  def handle_event("apply", _params, socket) do
    {:noreply, apply_pending(socket)}
  end

  # --- Feed-style filters ---

  def handle_event("set_filter", %{"time_limit" => time_limit} = _attrs, socket) do
    {:noreply, update_pending(socket, :time_limit, Types.maybe_to_integer(time_limit))}
  end

  # an empty or unknown choice means any age, which is no filter
  def handle_event("set_filter", %{"time_limit_before" => days}, socket) do
    {:noreply, update_pending(socket, :time_limit_before, Types.maybe_to_integer(days, nil))}
  end

  # a host that fixes the choices (`visibility_locked`) takes no change of them
  def handle_event(
        "set_filter",
        %{"visibility" => _},
        %{assigns: %{visibility_locked: [_ | _]}} = socket
      ),
      do: {:noreply, socket}

  # each choice adds to or removes from the list, so several can be on at once; an unknown value changes nothing
  def handle_event("set_filter", %{"visibility" => value}, socket) do
    case Enum.find(visibility_options(), fn {v, _} -> to_string(v) == value end) do
      nil ->
        {:noreply, socket}

      {choice, _} ->
        {:noreply,
         update_pending_fn(socket, fn filters ->
           chosen = filters |> e(:visibility, []) |> List.wrap() |> Enum.map(&maybe_to_atom/1)

           case Enum.reject(chosen, &(&1 == choice)) do
             ^chosen -> Map.put(filters, :visibility, chosen ++ [choice])
             [] -> Map.delete(filters, :visibility)
             rest -> Map.put(filters, :visibility, rest)
           end
         end)}
    end
  end

  # one choice of which people count; none (the "Nobody" button sends "none", as a button with an empty value sends no value at all) or an unknown one lifts the rule
  def handle_event("set_filter", %{"exclude_interacted" => value}, socket),
    do: {:noreply, put_keep_rule(socket, :exclude_interacted, value)}

  def handle_event("set_filter", %{"exclude_threads" => value}, socket),
    do: {:noreply, put_keep_rule(socket, :exclude_threads, value)}

  def handle_event("set_filter", %{"exclude_followed_by" => value}, socket),
    do: {:noreply, put_keep_rule(socket, :exclude_followed_by, value)}

  # by when things happen (eg. events start), earliest first, or latest first when the draft is about past things
  def handle_event("set_filter", %{"sort_by" => "starts_at"}, socket) do
    {:noreply,
     update_pending_fn(socket, fn filters ->
       filters
       |> Map.put(:sort_by, :starts_at)
       |> Map.put(
         :sort_order,
         if(e(filters, :time_span, nil) in [:past, :past_and_current], do: :desc, else: :asc)
       )
     end)}
  end

  # Newest or oldest first is about when things were published, so it replaces a sort by when they happen
  def handle_event("set_filter", %{"sort_order" => sort_order}, socket) do
    {:noreply,
     update_pending_fn(socket, fn filters ->
       filters
       |> then(&if(&1[:sort_by] == :starts_at, do: Map.delete(&1, :sort_by), else: &1))
       |> Map.put(:sort_order, maybe_to_atom(sort_order))
     end)}
  end

  def handle_event("set_filter", %{"origin" => "all"}, socket) do
    {:noreply,
     socket
     |> assign(pending_instances_text: "")
     |> update_pending_fn(&Map.delete(&1, :origin))}
  end

  def handle_event("set_filter", %{"origin" => origin}, socket) do
    {:noreply,
     socket
     |> assign(pending_instances_text: "")
     |> update_pending(:origin, maybe_to_atom(origin))}
  end

  # NB: also drives the "Hide my own activities" checkbox (toggle=subjects with the current
  # user's id as toggle_type), so there's a single write path for include/exclude lists
  def handle_event(
        "set_filter",
        %{"toggle" => field, "toggle_type" => type} = params,
        socket
      ) do
    include_field = maybe_to_atom(field)
    exclude_field = maybe_to_atom("exclude_#{field}")
    type_atom = Types.maybe_to_atom(type)
    value = params["toggle_value"]

    socket =
      update_pending_fn(socket, fn filters ->
        already_selected = List.wrap(e(filters, include_field, []))
        already_excluded = List.wrap(e(filters, exclude_field, []))

        case value do
          "true" ->
            filters
            |> Map.put(include_field, Enum.uniq(already_selected ++ [type_atom]))
            |> Map.put(exclude_field, Enum.reject(already_excluded, &same_type?(&1, type_atom)))

          "false" ->
            filters
            |> Map.put(include_field, Enum.reject(already_selected, &same_type?(&1, type_atom)))
            |> Map.put(exclude_field, Enum.uniq(already_excluded ++ [type_atom]))

          _ ->
            filters
            |> Map.put(include_field, Enum.reject(already_selected, &same_type?(&1, type_atom)))
            |> Map.put(exclude_field, Enum.reject(already_excluded, &same_type?(&1, type_atom)))
        end
      end)

    socket =
      if include_field == :subjects do
        assign(socket,
          selected_authors: load_authors(socket.assigns.pending_filters[:subjects]),
          selected_excluded_authors:
            load_authors(socket.assigns.pending_filters[:exclude_subjects])
        )
      else
        socket
      end

    {:noreply, socket}
  end

  # "When": which side of now, or a period (a preset, in the viewer's time zone); each replaces the other, cleared explicitly as the host merges what's applied
  def handle_event("set_filter", %{"happening" => happening}, socket) do
    {:noreply, update_pending_fn(socket, &Map.merge(&1, happening_filters(happening, socket)))}
  end

  # "When", in advanced mode: from the start of one day to the end of another
  def handle_event("set_filter", %{"happening_from_date" => _} = attrs, socket) do
    period =
      FeedFilters.happening_dates(
        attrs["happening_from_date"],
        attrs["happening_until_date"],
        viewer_time_zone(socket)
      )

    {:noreply, update_pending_fn(socket, &Map.merge(&1, Map.put(period, :time_span, nil)))}
  end

  def handle_event("set_filter", attrs, socket) do
    {:noreply,
     update_pending_fn(socket, fn filters ->
       Enums.merge_as_map(filters, Enums.input_to_atoms(attrs, discard_unknown_keys: true))
     end)}
  end

  # media quick actions: "Any media" = every media type set to only; "No preference" clears
  # TODO: these two know what the media filters mean, so they belong with them in `Bonfire.Files.FeedFilters`: a quick action is a named set of filter values, which the owning module can offer
  def handle_event("any_media", _params, socket) do
    {:noreply,
     update_pending_fn(socket, fn filters ->
       filters
       |> Map.put(:media_types, socket.assigns.media_types)
       |> Map.put(:exclude_media_types, [])
     end)}
  end

  def handle_event("clear_media", _params, socket) do
    {:noreply,
     update_pending_fn(socket, fn filters ->
       filters |> Map.put(:media_types, []) |> Map.put(:exclude_media_types, [])
     end)}
  end

  def handle_event("reset_pending", _params, socket) do
    {:noreply,
     socket
     |> assign(
       pending_filters: reset_filters(socket.assigns.pending_filters, socket.assigns.sections),
       selected_authors: [],
       selected_excluded_authors: [],
       pending_tags_text: "",
       pending_instances_text: ""
     )
     |> assign_derived()}
  end

  # --- People: include / exclude authors (tags-mode LiveSelect pickers) ---

  def handle_event("live_select_change", %{"id" => ls_id, "text" => search}, socket)
      when is_binary(search) and byte_size(search) >= 2 do
    options =
      maybe_apply(Bonfire.Me.Users, :search, [search], fallback_return: [])
      |> Enum.map(fn
        %Needle.Pointer{activity: %{object: user}} -> user
        other -> other
      end)
      # Keep the display label with each selection so the picker need not reload it.
      |> Enum.map(fn user ->
        {author_label(user),
         %{
           id: id(user),
           name: author_label(user),
           username: e(user, :character, :username, nil),
           type: "user"
         }}
      end)

    maybe_send_update(LiveSelect.Component, ls_id, options: options)

    {:noreply, socket}
  end

  def handle_event("live_select_change", _params, socket), do: {:noreply, socket}

  # tags-mode LiveSelect: every selection change sends the whole current tag list
  # in the form params, so just resync the authors + the subjects filter from it
  def handle_event("multi_select", params, socket) do
    {:noreply, sync_authors(socket, params, "include_people", :selected_authors, :subjects)}
  end

  def handle_event("multi_select_exclude", params, socket) do
    {:noreply,
     sync_authors(socket, params, "exclude_people", :selected_excluded_authors, :exclude_subjects)}
  end

  # --- Hashtags & specific instances (free-text, comma/space separated) ---

  # TODO: turning typed text into filter values belongs to the filter, not to this component: `StringList.cast/1` wraps a bare string in a list and splits nothing, so the same input through an API would become one bogus value. Move the splitting into the list types and the per-filter cleaning into the module that owns each filter (`Bonfire.Tag.FeedFilters` for this one), then this handler hands over raw text and stops being per-filter
  def handle_event("set_tags", params, socket) do
    text = e(params, "tags_text", "")

    # the tags filter is `bonfire_tag`'s, and that extension is optional here: without it nothing normalises, the list comes back empty and the filter is left unset
    tags =
      text
      |> split_words()
      |> normalise_list(
        &maybe_apply(Bonfire.Tag.FeedFilters, :normalise_tag, [&1], fallback_return: nil)
      )

    {:noreply,
     socket
     |> assign(pending_tags_text: text || "")
     |> update_pending_fn(fn filters ->
       if tags == [], do: Map.delete(filters, :tags), else: Map.put(filters, :tags, tags)
     end)}
  end

  # TODO: same as above, and `normalise_instance_domain/1` travels with the `origin` filter it prepares input for, which is federation's vocabulary rather than this component's
  def handle_event("set_instances", params, socket) do
    text = e(params, "instances_text", "")
    domains = text |> split_words() |> normalise_list(&FeedFilters.normalise_instance_domain/1)

    {:noreply,
     socket
     |> assign(pending_instances_text: text || "")
     |> update_pending_fn(fn filters ->
       cond do
         domains != [] -> Map.put(filters, :origin, domains)
         # emptied the input: fall back to "other instances" (the input only shows there)
         is_list(filters[:origin]) -> Map.put(filters, :origin, :remote)
         true -> filters
       end
     end)}
  end

  @doc """
  Includes explicit removals because feed hosts merge partial updates. Scalar resets use the same values as the editor's All time and default-order controls.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.filters_to_apply(%{}, %{time_limit: 1, sort_by: :like_count, sort_order: :asc, subjects: ["alice"], origin: :remote})
      %{time_limit: 0, sort_by: false, sort_order: :desc, subjects: [], origin: :all}
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.filters_to_apply(%{time_limit: 30}, %{time_limit: 1})
      %{time_limit: 30}
  """
  def filters_to_apply(
        pending,
        applied,
        controls \\ Bonfire.UI.Common.FeedFilterControlModule.controls()
      ) do
    # the keys a declared control owns, each with the value that means "off"
    off_values = controls |> Enum.flat_map(&(&1[:filters] || [])) |> Map.new()

    (Map.keys(applied) -- Map.keys(pending))
    |> Enum.reduce(pending, fn
      key, acc when is_map_key(off_values, key) -> Map.put(acc, key, off_values[key])
      :origin, acc -> Map.put(acc, :origin, :all)
      :time_limit, acc -> Map.put(acc, :time_limit, 0)
      :time_limit_before, acc -> Map.put(acc, :time_limit_before, nil)
      :sort_by, acc -> Map.put(acc, :sort_by, false)
      :sort_order, acc -> Map.put(acc, :sort_order, :desc)
      key, acc -> if is_list(applied[key]), do: Map.put(acc, key, []), else: acc
    end)
  end

  # list entries may be atoms, strings, ids, or loaded objects (e.g. exclude_subjects can
  # hold user structs from a saved feed) — compare their normalized string forms
  defp same_type?(entry, type) do
    to_string(Enums.id(entry) || entry) == to_string(Enums.id(type) || type)
  end

  @doc """
  Clears editable rows while retaining the host's other scope constraints.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.reset_filters(%{subjects: ["owner"], in_feeds: ["notifications"], time_limit: 7, media_types: [:image]}, [:time_range, :media_types])
      %{subjects: ["owner"], in_feeds: ["notifications"]}
  """
  # def reset_filters(filters, sections) do
  #   keys = sections |> Enum.flat_map(&Keyword.get(@filter_fields, &1, []))
  #   Map.drop(filters, keys)
  # end
  def reset_filters(
        filters,
        sections,
        controls \\ Bonfire.UI.Common.FeedFilterControlModule.controls()
      ) do
    declared = controls |> Map.new(&{&1.name, Keyword.keys(&1[:filters] || [])})

    keys =
      sections
      |> Enum.flat_map(&(Keyword.get(@filter_fields, &1) || Map.get(declared, &1, [])))

    Map.drop(filters, keys)
  end

  defp sync_authors(socket, params, field, assign_key, filter_key) do
    authors = extract_selected_authors(params, "#{socket.assigns.id}_#{field}")

    socket
    |> assign(assign_key, authors)
    |> update_pending_fn(fn filters ->
      case Enum.map(authors, & &1.id) do
        [] -> Map.delete(filters, filter_key)
        ids -> Map.put(filters, filter_key, ids)
      end
    end)
  end

  @doc """
  Reads the named UserSelectorLive field, ignoring text-input and unrelated form values.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.extract_selected_authors(%{"multi_select" => %{"other" => ["ignored"]}}, "people")
      []
  """
  def extract_selected_authors(params, field) do
    params
    |> get_in(["multi_select", field])
    |> List.wrap()
    |> Enum.flat_map(&normalise_author/1)
    |> Enum.filter(&Types.is_uid?(&1.id))
    |> Enum.uniq_by(& &1.id)
  end

  defp normalise_author(%{} = m) do
    case e(m, :id, nil) || e(m, "id", nil) do
      nil -> []
      author_id -> [%{id: author_id, name: e(m, :name, nil) || e(m, "name", nil) || author_id}]
    end
  end

  defp normalise_author("{" <> _ = json) do
    case Jason.decode(json) do
      {:ok, %{} = m} -> normalise_author(m)
      _ -> []
    end
  end

  defp normalise_author(author_id) when is_binary(author_id),
    do: [%{id: author_id, name: author_id}]

  defp normalise_author(_), do: []

  defp load_authors(nil), do: []

  defp load_authors(entries) do
    case Enums.ids(List.wrap(entries)) do
      [] ->
        []

      ids ->
        maybe_apply(Bonfire.Me.Users, :by_ids, [ids], fallback_return: [])
        |> Enum.map(&%{id: id(&1), name: author_label(&1)})
    end
  end

  defp author_label(user) do
    e(user, :profile, :name, nil) || e(user, :character, :username, nil) || id(user)
  end

  defp split_words(text), do: String.split(text || "", [",", " ", "\n"], trim: true)

  defp normalise_list(values, fun),
    do: values |> Enum.map(fun) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  # --- Row value summaries (the collapsed state of each row) ---

  @doc """
  Whether a row narrows the feed, which its value shows (`Bonfire.UI.Common.FeedFilterRowLive`'s `active`). Rows that extensions declare are not known here, so they count as not narrowing. `viewer_id` keeps "Hide my own activities" out of "Not from people", as it is the same `exclude_subjects` list.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:hashtags, %{tags: ["art"]})
      true
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:happening, %{time_span: :upcoming})
      true
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:not_people, %{exclude_subjects: ["me"]}, "me")
      false
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:hide_own, %{exclude_subjects: ["me"]}, "me")
      true
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:nearby, %{nearby: 10})
      false
  """
  def section_active?(section, filters, viewer_id \\ nil)
  def section_active?(:origin, filters, _), do: !origin_matches?(filters, :all)
  def section_active?(:from_people, filters, _), do: List.wrap(e(filters, :subjects, [])) != []

  def section_active?(:not_people, filters, viewer_id),
    do: List.wrap(e(filters, :exclude_subjects, [])) -- [viewer_id, to_string(viewer_id)] != []

  def section_active?(:hide_own, filters, viewer_id),
    do:
      not is_nil(viewer_id) and
        to_string(viewer_id) in Enum.map(
          List.wrap(e(filters, :exclude_subjects, [])),
          &to_string/1
        )

  def section_active?(:circles, filters, _), do: List.wrap(e(filters, :subject_circles, [])) != []
  def section_active?(:hashtags, filters, _), do: List.wrap(e(filters, :tags, [])) != []
  def section_active?(:time_range, filters, _), do: e(filters, :time_limit, 0) not in [nil, 0]

  def section_active?(:happening, filters, _),
    do: Enum.any?([:time_span, :happening_from, :happening_until], &e(filters, &1, nil))

  def section_active?(:sort_order, filters, _),
    do: e(filters, :sort_order, nil) == :asc or e(filters, :sort_by, nil) == :starts_at

  def section_active?(types, filters, _)
      when types in [:object_types, :activity_types, :media_types],
      do: types_filtered?(filters, types)

  def section_active?(_, _, _), do: false

  @doc """
  The filter keys a row edits, eg. to tell whether it differs from a feed's defaults. Rows that extensions declare are not known here, so they have none.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_fields(:happening)
      [:time_span, :happening_from, :happening_until]
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.section_fields(:nearby)
      []
  """
  def section_fields(section), do: Keyword.get(@filter_fields, section, [])

  @doc "True when the current :origin filter matches the given option (`:all`, `:local`, `:remote`)."
  def origin_matches?(filters, :all), do: e(filters, :origin, nil) in [nil, :all]
  def origin_matches?(filters, origin), do: e(filters, :origin, nil) in [origin, [origin]]

  @doc "The specific-instances input is only offered once 'Other instances' is chosen."
  def show_instances?(filters) do
    case e(filters, :origin, nil) do
      :remote -> true
      [:remote] -> true
      [local] when local in [:local, "local"] -> false
      domains when is_list(domains) and domains != [] -> true
      _ -> false
    end
  end

  @doc "Collapsed value for the origin row. With `:local` not among the `choices` (a host that only deals with other instances), \"anywhere\" reads \"All other instances\"."
  def origin_summary(filters, choices \\ [:all, :local, :remote]) do
    case e(filters, :origin, nil) do
      origin when origin in [nil, :all] -> origin_all_label(choices)
      origin when origin in [:local, [:local]] -> l("This instance")
      origin when origin in [:remote, [:remote]] -> l("Other instances")
      domains when is_list(domains) -> summarise_list(domains, &to_string/1, 1)
      _ -> origin_all_label(choices)
    end
  end

  @doc "The label of the origin choice that means every instance: \"Anywhere\", or \"All other instances\" when `:local` is not offered."
  def origin_all_label(choices \\ [:all, :local, :remote]),
    do: if(:local in choices, do: l("Anywhere"), else: l("All other instances"))

  @doc "Collapsed value for the people rows: first names, two shown then +N; or a count for exclusions."
  def people_summary(authors, :include) do
    case authors do
      [] -> l("Anyone")
      list -> summarise_list(list, &first_name(&1.name), 2)
    end
  end

  def people_summary(authors, :exclude) do
    case length(authors) do
      0 -> l("No one")
      n -> l("%{count} excluded", count: n)
    end
  end

  defp first_name(name) do
    name |> to_string() |> String.split() |> List.first() || ""
  end

  @doc "Collapsed value for the hashtags row."
  def hashtags_summary(filters) do
    case List.wrap(e(filters, :tags, [])) do
      [] -> l("Any")
      tags -> summarise_list(tags, &("#" <> to_string(&1)), 2)
    end
  end

  # "a, b +N"
  defp summarise_list(list, fmt, max) do
    shown = list |> Enum.take(max) |> Enum.map_join(", ", fmt)
    rest = length(list) - max
    if rest > 0, do: "#{shown} +#{rest}", else: shown
  end

  @doc "Human-readable summary shown in the collapsed Time range section header."
  def time_range_summary(filters) do
    case e(filters, :time_limit, nil) do
      days when days in [nil, 0] ->
        l("All time")

      days ->
        Enum.find_value(
          Bonfire.UI.Social.TimeControlLive.default_options(),
          fn {v, name} -> if v == days, do: name end
        ) || "#{days}d"
    end
  end

  @doc "A choice of the \"Posted\" row in one word, as the five share one line (screen readers get `TimeControlLive.default_options/0`'s label)."
  def time_range_short_label(1), do: l("Today")
  def time_range_short_label(7), do: l("Week")
  def time_range_short_label(30), do: l("Month")
  def time_range_short_label(365), do: l("Year")
  def time_range_short_label(0), do: l("All")

  @doc "The choices of the \"Older than\" row, as `{days, label}`, with `nil` for any age. Limitations: fixed periods only; for another number of days set `time_limit_before` in the filters directly."
  def time_before_options,
    do: [
      {nil, l("Any time")},
      {7, l("1 week")},
      {30, l("1 month")},
      {180, l("6 months")},
      {365, l("1 year")}
    ]

  @doc "Human-readable summary shown in the collapsed \"Older than\" section header."
  def time_before_summary(filters) do
    days = e(filters, :time_limit_before, nil)

    Enum.find_value(time_before_options(), fn {v, name} -> if v == days, do: name end) ||
      l("%{count} days", count: days)
  end

  @doc "The choices of the \"Who could see it\" row, as `{value, label}`. Limitations: several can be chosen at once, and none means any."
  def visibility_options,
    do: [
      {:public, l("Public")},
      {:local_instance_only, l("Local instance only")},
      {:custom_boundaries, l("Other boundaries")}
    ]

  @doc "Whether a visibility choice is on in the filters."
  def visibility_chosen?(filters, choice),
    do: choice in (filters |> e(:visibility, []) |> List.wrap() |> Enum.map(&maybe_to_atom/1))

  @doc "Human-readable summary shown in the collapsed \"Who could see it\" section header."
  def visibility_summary(filters) do
    case Enum.filter(visibility_options(), fn {v, _} -> visibility_chosen?(filters, v) end) do
      [] -> l("Anyone")
      chosen -> summarise_list(chosen, &elem(&1, 1), 1)
    end
  end

  @doc "The choices of the \"keep\" rows, as `{value, label}`: whose part in an item keeps it. `nil` lifts the rule. Limitations: one choice only; \"Anyone\" is local and remote people together."
  def keep_options,
    do: [
      {nil, l("Nobody")},
      {:local, l("Local")},
      {:remote, l("Remote")},
      {:any, l("Anyone")}
    ]

  @doc "The choice a \"keep\" rule is on in the filters, or `nil` for none."
  def keep_choice(filters, key),
    do: filters |> e(key, nil) |> Bonfire.Social.Activities.origin_scope()

  @doc "Human-readable summary shown in the collapsed header of a \"keep\" row."
  def keep_summary(filters, key) do
    choice = keep_choice(filters, key)
    Enum.find_value(keep_options(), fn {v, name} -> if v == choice, do: name end)
  end

  defp put_keep_rule(socket, key, value) do
    case Enum.find(keep_options(), fn {v, _} -> v && to_string(v) == value end) do
      nil -> update_pending_fn(socket, &Map.delete(&1, key))
      {choice, _} -> update_pending(socket, key, [choice])
    end
  end

  @doc "Human-readable summary shown in the collapsed Sort order section header."
  def sort_order_summary(filters) do
    cond do
      e(filters, :sort_by, nil) == :starts_at ->
        Bonfire.UI.Social.SortItemsDropdownLive.starts_sort_label(filters)

      e(filters, :sort_order, nil) == :asc ->
        l("Oldest first")

      true ->
        l("Newest first")
    end
  end

  @doc "Whether the sort row offers sorting by when things happen (the `time_span` mixin): when the host says so (`starts_sort`), or the draft has a Happening filter."
  def starts_sort?(filters, host_offers? \\ false) do
    host_offers? == true or Bonfire.UI.Social.SortItemsDropdownLive.starts_sort?(filters)
  end

  @doc """
  Whether a type dimension has an include or exclude selection, independent of its translated label.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.types_filtered?(%{exclude_media_types: [:image]}, :media_types)
      true
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.types_filtered?(%{}, :media_types)
      false
  """
  def types_filtered?(filters, field) do
    List.wrap(e(filters, field, [])) != [] or
      List.wrap(e(filters, maybe_to_atom("exclude_#{field}"), [])) != []
  end

  @doc """
  Whether the selected types exactly match the host's available media types, with no exclusions.

      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.any_media?(%{media_types: ["image", "research"]}, [:image, :research])
      true
      iex> Bonfire.UI.Social.FeedFiltersModalContentLive.any_media?(%{media_types: [:image]}, [:image, :research])
      false
  """
  def any_media?(filters, media_types) do
    only = filters |> e(:media_types, []) |> List.wrap() |> MapSet.new(&to_string/1)
    available = MapSet.new(media_types, &to_string/1)

    media_types != [] and only == available and
      List.wrap(e(filters, :exclude_media_types, [])) == []
  end

  @doc "Short summary for a type field, e.g. 'All', '2 only', '1 hidden', '2 only · 1 hidden'."
  def types_summary(filters, field) do
    include = length(List.wrap(e(filters, field, [])))
    exclude = length(List.wrap(e(filters, maybe_to_atom("exclude_#{field}"), [])))

    case {include, exclude} do
      {0, 0} -> l("All")
      {n, 0} -> l("%{count} only", count: n)
      {0, n} -> l("%{count} hidden", count: n)
      {a, b} -> l("%{a} only · %{b} hidden", a: a, b: b)
    end
  end

  @doc "Collapsed value for the media row: 'Any media' when every type is isolated, else names."
  def media_summary(filters, media_types) do
    only = List.wrap(e(filters, :media_types, [])) |> Enum.map(&to_string/1)
    hide = List.wrap(e(filters, :exclude_media_types, [])) |> Enum.map(&to_string/1)

    cond do
      any_media?(filters, media_types) ->
        l("Any media")

      only == [] and hide == [] ->
        l("Any")

      true ->
        [
          if(only != [], do: Enum.map_join(only, ", ", &String.capitalize/1)),
          if(hide != [], do: l("no %{types}", types: Enum.join(hide, ", ")))
        ]
        |> Enum.reject(&is_nil/1)
        |> Enum.join(" · ")
    end
  end

  @doc "Short summary for the circles section: 'None' or 'N selected'."
  def circles_summary(filters) do
    case List.wrap(e(filters, :subject_circles, [])) do
      [] -> l("None")
      list -> l("%{count} selected", count: length(list))
    end
  end

  @happening_sides ~w(upcoming current past past_and_current current_and_upcoming)

  @doc "The \"When\" choices, in the order the menu offers them: which side of now, then periods (`Bonfire.Social.FeedFilters.happening_presets/0`)."
  def happening_options do
    [
      {"current_and_upcoming", l("Now and upcoming")},
      {"upcoming", l("Upcoming")},
      {"current", l("Happening now")},
      {"past", l("Past")},
      {"today", l("Today")},
      {"tomorrow", l("Tomorrow")},
      {"this_weekend", l("This weekend")},
      {"this_week", l("This week")},
      {"next_week", l("Next week")},
      {"this_month", l("This month")},
      {"next_month", l("Next month")}
    ]
  end

  defp happening_filters(side, _socket) when side in @happening_sides,
    do: %{time_span: String.to_existing_atom(side), happening_from: nil, happening_until: nil}

  defp happening_filters(preset, socket) when is_binary(preset) and preset != "" do
    case Enum.find(FeedFilters.happening_presets(), &(to_string(&1) == preset)) do
      nil ->
        happening_filters("", socket)

      preset ->
        FeedFilters.happening_range(preset, DateTime.utc_now(), viewer_time_zone(socket))
        |> Map.put(:time_span, nil)
    end
  end

  # anything, any time
  defp happening_filters(_, _socket),
    do: %{time_span: nil, happening_from: nil, happening_until: nil}

  @doc "The viewer's time zone: the browser's (sent when the socket connects), else UTC. Public for the events page's calendar (`Bonfire.Gatherings.Web.WidgetEventsCalendarLive`), so a day there is the same day as here."
  # TODO: a saved time zone setting (instance default and user choice) as a fallback, or to override the browser's; nothing stores one yet
  def viewer_time_zone(socket) do
    e(socket.assigns, :__context__, :client_timezone, nil) ||
      e(socket.assigns, :client_timezone, nil) ||
      "Etc/UTC"
  end

  @doc "Human-readable summary shown in the collapsed \"When\" section header."
  def happening_summary(filters) do
    cond do
      side = e(filters, :time_span, nil) ->
        Enum.find_value(happening_options(), fn {v, label} ->
          if v == to_string(side), do: label
        end)

      e(filters, :happening_from, nil) || e(filters, :happening_until, nil) ->
        l("Dates")

      true ->
        l("Any time")
    end
  end

  @doc """
  Merges a map of filters into the draft and recomputes what is derived from it, for the handler of a control an extension declared (see `Bonfire.UI.Common.FeedFilterControlModule`), which receives this editor's socket. A `nil` value is kept as an explicit `nil`, which Apply sends so the host drops that filter.
  """
  def put_pending(socket, patch) when is_map(patch) do
    update_pending_fn(socket, &Map.merge(&1, patch))
  end

  defp update_pending(socket, key, value) do
    update_pending_fn(socket, &Map.put(&1, key, value))
  end

  defp update_pending_fn(socket, fun) do
    pending = socket.assigns[:pending_filters] || %{}
    updated = fun.(pending)

    socket =
      socket
      |> assign(:pending_filters, updated)
      |> assign_derived()

    # the people pickers send their empty selection as they mount: applying it would reload the feed whenever "Filters" opens
    if socket.assigns[:apply_on_change] and updated != pending,
      do: apply_pending(socket),
      else: socket
  end

  defp apply_pending(socket) do
    assigns = assigns(socket)
    {applied, _context} = assigns[:init_state]
    pending = assigns[:pending_filters]

    filters = filters_to_apply(pending, applied)

    case assigns[:apply_to] do
      {module, host_id} ->
        Phoenix.LiveView.send_update(module, id: host_id, apply_filters: filters)

      %Phoenix.LiveComponent.CID{} = cid ->
        Phoenix.LiveView.send_update(cid, apply_filters: filters)

      :parent ->
        send(self(), {__MODULE__, :apply, filters})
    end

    socket
  end

  defp assign_derived(socket) do
    filters = socket.assigns[:pending_filters] || %{}
    context = socket.assigns[:__context__]

    assign(socket,
      active_filters: Bonfire.UI.Social.FeedControlsLive.active_filters(filters, context),
      user_activities_excluded?:
        Bonfire.UI.Social.FeedExtraControlsLive.user_activities_excluded?(filters, context),
      preset_origin_info:
        Bonfire.UI.Social.FeedExtraControlsLive.get_preset_origin_info(filters, context)
    )
  end
end
