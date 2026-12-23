defmodule Bonfire.UI.Social.WidgetCustomizeFeedLive do
  @moduledoc """
  Feed preferences separate ordering from content inclusion. Detailed filters are mounted only when expanded; all changes are handled by the owning FeedLive component.
  """
  use Bonfire.UI.Common.Web, :stateful_component

  alias Bonfire.UI.Social.FeedExtraControlsLive

  @doc "DOM selector of the feed component (e.g. `\"#feed_component_id\"`) that filter events are sent to."
  prop event_target, :any, default: nil
  prop feed_id, :any, default: nil
  prop feed_name, :any, default: nil
  prop feed_filters, :any, default: nil

  @doc "Keys of the controls not to show: the sort row (`:sort_by`, eg. on a map, whose markers have no order), the content switches (`override_rows/2`), eg. `[:group_activity]` on a feed that is only group activities, as `FeedExtraControlsLive`'s `hide_filters` does for its own, and the sections of the \"Filters\" editor (`FeedFiltersModalContentLive.sections/0`), eg. `:activity_types`. A key that is neither is ignored"
  prop hide_filters, :list, default: []

  @doc "Sections of the \"Filters\" editor (`FeedFiltersModalContentLive.sections/0`) to show above it instead, as the same rows, eg. `[:happening, :nearby]` on a page of events. They apply as soon as they change, as the sort and the switches do, and are not in \"Filters\" too. Keys in `hide_filters` stay hidden"
  prop top_sections, :list, default: []

  @doc "The filters the feed starts with, when the host knows them (eg. a page of events, whose `feed_filters` change with each apply), for the count on \"Filters\" (`changed_count/4`). Without it, the first filters the feed sends (`default_preferences`), as its first props are only a stub."
  prop default_filters, :any, default: nil

  @doc "The media types the media row offers (see `Bonfire.UI.Social.FeedFiltersModalContentLive`'s `media_types`), eg. `[:image, :video, :audio, :document]` for a list of one's own files, where links don't apply; its default when not given"
  prop media_types, :list, default: nil

  @doc "Whether the feed can be saved as a custom feed: false for a preset with its own query (`base_query_fun`), as only filters carry over to a saved feed"
  prop can_save, :boolean, default: true

  @doc "Whether to end with a link to the feed's own row in the feed settings, for a feed that has one"
  prop manage_link, :boolean, default: false

  data initial_preferences, :any, default: nil
  data default_preferences, :any, default: nil
  data reset_revision, :integer, default: 0

  @doc "Renders the feed's preferences, and the ways to undo or save them once they differ from its defaults."
  def render(assigns) do
    defaults = assigns.default_filters || assigns.default_preferences

    assigns
    |> assign(defaults: defaults, changed?: preferences_changed?(assigns.feed_filters, defaults))
    |> render_sface()
  end

  def handle_event("reset_preferences", _, %{assigns: %{event_target: "#" <> feed_id}} = socket) do
    Phoenix.LiveView.send_update(Bonfire.UI.Social.FeedLive, id: feed_id, reset_preferences: true)

    # what the feed now loads can differ from its first load, eg. reopened at a saved reading position it has no time limit
    {:noreply,
     assign(socket,
       reset_revision: socket.assigns.reset_revision + 1,
       default_preferences: nil
     )}
  end

  # a host that is a LiveView, not a feed component (no `event_target`), gets the reset as a message, as it gets the filters applied from the editor
  def handle_event("reset_preferences", _, %{assigns: %{event_target: nil}} = socket) do
    send(self(), {__MODULE__, :reset})
    {:noreply, assign(socket, reset_revision: socket.assigns.reset_revision + 1)}
  end

  def update(%{preferences: preferences}, socket) do
    {:ok,
     socket
     |> assign(preferences)
     |> assign(
       default_preferences: socket.assigns[:default_preferences] || preferences[:feed_filters]
     )}
  end

  def update(assigns, socket) do
    initial_preferences = Map.take(assigns, [:event_target, :feed_name, :feed_filters])

    # A parent re-render carries the original props; only a new page selection resets live values.
    if socket.assigns.initial_preferences == initial_preferences do
      {:ok, assign(socket, Map.drop(assigns, [:feed_name, :feed_filters]))}
    else
      {:ok,
       socket
       |> assign(assigns)
       |> assign(initial_preferences: initial_preferences, default_preferences: nil)}
    end
  end

  @doc """
  Whether preferences differ from their initial values, ignoring equivalent filter representations. Not before those are known (`nil`).

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{sort_order: :asc}, nil)
      false

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{sort_by: :date_created, sort_order: :desc}, %{})
      false

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{sort_order: :asc}, %{})
      true

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{exclude_activity_types: [:reply]}, %{})
      true

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{sort_by: :like_count, sort_order: :asc}, %{sort_by: :like_count, sort_order: :desc})
      true

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.preferences_changed?(%{sort_by: :like_count, sort_order: "desc"}, %{sort_by: :like_count})
      false
  """
  def preferences_changed?(_filters, nil), do: false

  def preferences_changed?(filters, defaults) do
    current_order(filters) != current_order(defaults) or
      not Bonfire.Social.Feeds.LiveHandler.filter_value_matches?(
        e(filters, :sort_order, :desc),
        e(defaults, :sort_order, :desc)
      ) or
      Enum.any?(
        Bonfire.Social.FeedFilters.supported_filters() -- [:feed_name, :sort_by, :sort_order],
        fn key ->
          not Bonfire.Social.Feeds.LiveHandler.filter_value_matches?(
            e(filters, key, nil),
            e(defaults, key, nil)
          )
        end
      )
  end

  @doc "The editor rows under \"Filters\": all but the order (the Sort row above) and saving, those the host hides, and those it shows above (`top_sections`). One list for the expander and the count on its toggle."
  def more_sections(hide_filters, top_sections) do
    ((Bonfire.UI.Social.FeedFiltersModalContentLive.sections() -- [:sort_order, :save_preset]) --
       List.wrap(hide_filters)) -- List.wrap(top_sections)
  end

  @doc """
  The rows under "Filters" by what they are about, less the empty groups. A row that is in neither of the other two, eg. one an extension declares, is under "What".

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.section_groups([:hashtags, :origin, :media_types])
      [{:who, "Who", [:origin]}, {:what, "What", [:hashtags, :media_types]}]
  """
  def section_groups(sections) do
    who = [:origin, :hide_own, :from_people, :not_people, :subject_types, :circles]
    whenwhere = [:time_range, :happening, :nearby]

    [
      {:who, l("Who"), Enum.filter(sections, &(&1 in who))},
      {:what, l("What"), sections -- (who ++ whenwhere)},
      {:when, l("When and where"), Enum.filter(sections, &(&1 in whenwhere))}
    ]
    |> Enum.reject(fn {_, _, rows} -> rows == [] end)
  end

  @doc """
  How many of these rows differ from the feed's defaults, for the count on "Filters" (changed rows, not lit ones, so a feed's own default, eg. its time window, does not count). "Hide my own activities" and "Not from people" share `exclude_subjects`, so they are told apart by the viewer's id.

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.changed_count(%{time_limit: 30, tags: ["art"]}, %{time_limit: 30}, [:time_range, :hashtags])
      1
      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.changed_count(%{exclude_subjects: ["me"]}, %{}, [:hide_own, :not_people], "me")
      1
      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.changed_count(%{origin: :all}, %{}, [:origin])
      0
      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.changed_count(%{tags: ["art"]}, nil, [:hashtags])
      0
  """
  def changed_count(filters, defaults, sections, viewer_id \\ nil)

  def changed_count(_filters, nil, _sections, _viewer_id), do: 0

  def changed_count(filters, defaults, sections, viewer_id),
    do: Enum.count(sections, &section_changed?(&1, filters, defaults, viewer_id))

  defp section_changed?(:hide_own, filters, defaults, viewer_id) do
    active? =
      &Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(:hide_own, &1, viewer_id)

    active?.(filters) != active?.(defaults)
  end

  defp section_changed?(:not_people, filters, defaults, viewer_id) do
    others = &(List.wrap(e(&1, :exclude_subjects, [])) -- [viewer_id, to_string(viewer_id)])

    not Bonfire.Social.Feeds.LiveHandler.filter_value_matches?(
      others.(filters),
      others.(defaults)
    )
  end

  # a row off in both counts as unchanged whatever it stores, eg. "Anywhere" is `origin: :all` where the default has none
  defp section_changed?(section, filters, defaults, viewer_id) do
    active? =
      &Bonfire.UI.Social.FeedFiltersModalContentLive.section_active?(section, &1, viewer_id)

    case {active?.(filters), active?.(defaults)} do
      {false, false} ->
        false

      {same, same} ->
        section
        |> Bonfire.UI.Social.FeedFiltersModalContentLive.section_fields()
        |> Enum.any?(fn key ->
          not Bonfire.Social.Feeds.LiveHandler.filter_value_matches?(
            e(filters, key, nil),
            e(defaults, key, nil)
          )
        end)

      _ ->
        true
    end
  end

  @doc "Order choices supported by the feed loader, independent of content filters. With the feed's `filters`, it also offers the order of the dates things happen on (eg. events) when there is a Happening filter or the feed is of events only: things without dates have no start to sort by."
  def order_options(filters \\ nil) do
    [
      {"newest", l("Newest first")},
      {"oldest", l("Oldest first")}
    ] ++
      if(starts_sort_offered?(filters),
        do: [{"starts_at", Bonfire.UI.Social.SortItemsDropdownLive.starts_sort_label(filters)}],
        else: []
      ) ++
      [
        {"reply_count", l("Most replied")},
        {"boost_count", l("Most boosted")},
        {"like_count", l("Most liked")},
        {"latest_reply", l("Latest reply")}
      ] ++
      if(media_feed?(filters), do: [{"popularity_score", l("Popularity")}], else: [])
  end

  # the popularity score can't be indexed: media feeds page their ranked aggregate, activity feeds get popularity through the cached `trending` preset instead
  defp media_feed?(filters), do: List.wrap(e(filters, :media_types, nil)) != []

  defp starts_sort_offered?(filters) do
    Bonfire.UI.Social.SortItemsDropdownLive.starts_sort?(filters) or events_only?(filters)
  end

  defp events_only?(filters) do
    case List.wrap(e(filters, :object_types, nil) || []) do
      [] -> false
      types -> Enum.all?(types, &(to_string(&1) in ["Event", "event"]))
    end
  end

  @doc "The selected order, including ordering configured through the detailed editor."
  def current_order(filters) do
    case e(filters, :sort_by, nil) do
      sort when sort in [nil, false, :date_created, "date_created", "false"] ->
        if e(filters, :sort_order, :desc) in [:asc, "asc"], do: "oldest", else: "newest"

      sort ->
        to_string(sort)
    end
  end

  @doc "The name of the selected order."
  def order_label(filters) do
    current = current_order(filters)

    Enum.find_value(order_options(filters), fn {value, label} ->
      if value == current, do: label
    end)
  end

  @doc "Applies an order and closes the Sort row. The one already selected only closes it, as applying it would reload the feed."
  def choose_order(id, current?) do
    summary = "##{id}_sort_section > summary"

    if(current?, do: %JS{}, else: JS.push("set_feed_order"))
    |> JS.dispatch("click", to: summary)
    |> JS.focus(to: summary)
  end

  @doc """
  Updates only ordering, adding a one-week window for ranking when no range is set.

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.order_filters("newest", %{})
      %{sort_by: :date_created, sort_order: :desc}

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.order_filters("reply_count", %{time_limit: 30})
      %{sort_by: :reply_count, sort_order: :desc}

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.order_filters("boost_count", %{})
      %{sort_by: :boost_count, sort_order: :desc, time_limit: 7}

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.order_filters("unknown", %{})
      nil
  """
  def order_filters("newest", _filters), do: %{sort_by: :date_created, sort_order: :desc}
  def order_filters("oldest", _filters), do: %{sort_by: :date_created, sort_order: :asc}

  # earliest start first, or latest first when looking at what has passed
  def order_filters("starts_at", filters),
    do: %{
      sort_by: :starts_at,
      sort_order: if(e(filters, :time_span, nil) in [:past, "past"], do: :desc, else: :asc)
    }

  def order_filters(value, filters) do
    case Enum.find(
           [:reply_count, :boost_count, :like_count, :latest_reply, :popularity_score],
           &(to_string(&1) == value)
         ) do
      nil ->
        nil

      sort ->
        attrs = %{sort_by: sort, sort_order: :desc}

        if sort != :latest_reply and e(filters, :time_limit, nil) == nil,
          do: Map.put(attrs, :time_limit, 7),
          else: attrs
    end
  end

  @doc "Common content inclusion controls, independent of ordering and source, less the keys in `hide_filters`."
  def override_rows(feed_filters, hide_filters \\ []) do
    hidden = Enum.map(List.wrap(hide_filters), &to_string/1)

    [
      %{
        key: :replies,
        name: l("Replies"),
        hidden_label: l("No replies"),
        on: not FeedExtraControlsLive.replies_excluded?(feed_filters)
      },
      %{
        key: :boosts,
        name: l("Boosts"),
        hidden_label: l("No boosts"),
        on: not FeedExtraControlsLive.boosts_excluded?(feed_filters)
      },
      %{
        key: :group_activity,
        name: l("Groups"),
        hidden_label: l("No groups"),
        on: group_activities_included?(feed_filters)
      }
    ]
    |> Enum.reject(&(to_string(&1.key) in hidden))
  end

  @doc """
  What the "Show" row says of its rows (`override_rows/2`), whose number can grow.

      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.shown_summary([%{on: true, hidden_label: "No boosts"}])
      "Everything"
      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.shown_summary([%{on: true, hidden_label: "No replies"}, %{on: false, hidden_label: "No boosts"}])
      "No boosts"
      iex> Bonfire.UI.Social.WidgetCustomizeFeedLive.shown_summary([%{on: false, hidden_label: "No replies"}, %{on: false, hidden_label: "No boosts"}])
      "2 hidden"
  """
  def shown_summary(rows) do
    case Enum.reject(rows, & &1.on) do
      [] -> l("Everything")
      [row] -> row.hidden_label
      hidden -> l("%{count} hidden", count: length(hidden))
    end
  end

  # spellings under which a group/category subject-type exclusion may be stored
  # (we store `:group`; the modal or saved feeds may carry other aliases)
  @group_subject_types [
    "group",
    "groups",
    "category",
    "categories",
    "Group",
    "Category",
    "Elixir.Bonfire.Classify.Category",
    "2AGSCANBECATEG0RY0RHASHTAG"
  ]

  @doc "Whether group/category-authored activities and objects published in a category context are included (the default is true). The switch writes the compound `exclude_group_activities` flag; the other keys are legacy per-dimension spellings from saved feeds or the advanced modal."
  def group_activities_included?(feed_filters) do
    not e(feed_filters, :exclude_group_activities, false) and
      not e(feed_filters, :exclude_category_contexts, false) and
      List.wrap(e(feed_filters, :exclude_subject_types, []) || [])
      |> Enum.all?(&(to_string(&1) not in @group_subject_types))
  end

  @doc """
  The filter updates for switching Group activities on or off — the single place that knows
  which keys the exclusion involves (pair of `group_activities_included?/1`).

  OFF stores just the compound `exclude_group_activities` flag (expanded at query time by
  `FeedLoader.prepare_filters_and_opts`, so no other filter surface can half-clear it);
  ON clears the flag and also sweeps any legacy per-dimension spellings.
  """
  def group_activities_toggle_filters(_feed_filters, false),
    do: %{exclude_group_activities: true}

  def group_activities_toggle_filters(feed_filters, true) do
    %{
      exclude_group_activities: false,
      exclude_subject_types:
        List.wrap(e(feed_filters, :exclude_subject_types, []) || [])
        |> Enum.reject(&(to_string(&1) in @group_subject_types)),
      exclude_category_contexts: false
    }
  end
end
