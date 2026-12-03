defmodule Bonfire.UI.Social.NotificationPreferencesLive do
  @moduledoc """
  Notification preferences.

  Sections whose backend isn't built yet render only when the app-wide `:show_unimplemented` flag
  is on, and each drops its check as it is wired up.
  """
  use Bonfire.UI.Common.Web, :stateless_component

  alias Bonfire.Social.Notifications

  @doc """
  Where this panel is being shown: `:feed` next to the feed it configures, otherwise on its own (settings).

  Two things differ for `:feed`. It starts collapsed, since the Preferences button is what opens it, and it offers to re-query the feed once switches have been saved. On its own there is no feed to catch up and nothing to expand, so it is open and the offer is not made. Everything else, including every switch, is the same panel.
  """
  prop showing_within, :any, default: nil

  @doc "The shown feed's filters, so the panel can tell whether saved switches have been applied."
  prop feed_filters, :any, default: %{}

  @doc "The shown feed's display assigns, for the same comparison."
  prop feed_assigns, :any, default: %{}

  @doc "Which settings scope the panel is being shown for, when it is shown in settings."
  prop scope, :any, default: nil

  @doc """
  The settings key holding whether a category is pushed to this person's devices.

  The same shape as the key beside it in each row (`Notifications.show_in_centre_key/1`), and the same grain: one switch per category per channel, which is what `Bonfire.Notify.Preferences` reads when it decides whether to deliver.
  """
  def push_key(key), do: [:notifications, :push, key]

  @doc """
  Whether to offer the push column at all, which is whether anything would read it.

  Asked of the module that does the reading, since this panel lives with the feed it configures and the delivery side is a separate extension an instance can do without. Offering a switch nothing honours is the same fault as the rows whose own switch is not wired yet.
  """
  def push_available?(context), do: module_enabled?(Bonfire.Notify.Preferences, context)

  @doc "Whether to offer turning notifications off in bulk: signed in, with the notify extension's component available."
  def unsubscribe_available?(context) do
    not is_nil(current_user_id(context)) and
      module_enabled?(Bonfire.Notify.Web.UnsubscribeLive, context)
  end

  @doc """
  The settings key holding when a category is emailed: `true` as it happens, `false` never, unset in the digest.

  One key per category, like `push_key/1`, read by `Bonfire.Notify.Preferences`. How often the digest goes out is a separate setting.
  """
  def email_key(key), do: [:notifications, :email, key]

  @doc "Whether to offer the Email column, which is whether this instance can send notification email at all."
  def email_available?(context),
    do:
      push_available?(context) and
        maybe_apply(Bonfire.Notify.Email, :configured?, [], fallback_return: false) == true

  @doc "The row grid for the columns shown. Written out in full, since Tailwind finds classes by reading the source"
  def grid_cols(push?, email?)

  def grid_cols(true, true),
    do:
      "gap-2 grid-cols-[minmax(5rem,1fr)_2.25rem_2.25rem_5.25rem] sm:gap-3 sm:grid-cols-[minmax(9rem,1fr)_4.5rem_4.5rem_7rem]"

  def grid_cols(true, _),
    do:
      "gap-2 grid-cols-[minmax(5rem,1fr)_2.25rem_2.25rem] sm:gap-3 sm:grid-cols-[minmax(9rem,1fr)_4.5rem_4.5rem]"

  def grid_cols(_, true),
    do:
      "gap-2 grid-cols-[minmax(5rem,1fr)_2.25rem_5.25rem] sm:gap-3 sm:grid-cols-[minmax(9rem,1fr)_4.5rem_7rem]"

  def grid_cols(_, _),
    do: "gap-2 grid-cols-[minmax(5rem,1fr)_2.25rem] sm:gap-3 sm:grid-cols-[minmax(9rem,1fr)_4.5rem]"

  @doc "Display switches to offer, in display order, from config."
  def extra_toggles do
    Config.get([__MODULE__, :extra_toggles], [],
      name: l("Notification display options"),
      description: l("Which display switches to offer on the notifications feed.")
    )
  end

  @doc "Whether a display switch is on for this user, falling back to the switch's own default."
  def display_on?(key, context) do
    Settings.get(display_setting_key(key), default_for(key), context)
  end

  defp default_for(key), do: extra_toggles() |> e(key, :default, false)

  @doc "The settings key a display switch writes to, so the UI and whatever reads it use the same place: its own `keys:` where the switch declares them (one read outside this UI, like `[:notifications, :notify_any_replies]` when a post is written), else one under this module."
  def display_setting_key(key),
    do: extra_toggles() |> e(key, :keys, nil) || [__MODULE__, :display, key]

  @doc """
  What a display switch controls: `{:filter, key}` for a feed filter, `{:assign, key}` for a feed
  assign, or `{:controls, key}` for something this UI handles itself (eg. the chip bar).
  """
  def display_target(key) do
    toggle = extra_toggles() |> e(key, nil)

    cond do
      filter = e(toggle, :filter, nil) -> {:filter, filter}
      assign = e(toggle, :assign, nil) -> {:assign, assign}
      controls = e(toggle, :controls, nil) -> {:controls, controls}
      true -> nil
    end
  end

  @doc """
  Whether the shown feed is out of date with this user's saved display switches.

  Derived rather than tracked: the switches save immediately, and the feed only catches up when
  something reloads it, so compare what the settings now say against what the feed is showing.
  Switches that only control this UI (the chip bar) apply instantly and never count as pending.
  """
  def display_pending?(context, feed_filters, feed_assigns) do
    # against what the shown feed asked for, so a category's own chip doesn't read as out of date for showing it
    {filters, assigns} = display_overrides(context, e(feed_filters, :activity_types, []))

    Enum.any?(filters, fn {key, wanted} -> !same_value?(e(feed_filters, key, nil), wanted) end) or
      Enum.any?(assigns, fn {key, wanted} -> !same_value?(e(feed_assigns, key, nil), wanted) end)
  end

  defp same_value?(shown, wanted), do: comparable(shown) == comparable(wanted)

  # a list filter can come back from the feed in another order or as strings, and `false`, `[]` and an unset key all mean the same to the query
  defp comparable(value) when value in [nil, [], false], do: false
  defp comparable(value) when is_list(value), do: value |> Enum.map(&to_string/1) |> Enum.sort()
  defp comparable(value), do: value

  @doc """
  Feed filters and assigns implied by this user's display switches and "Notify me about" switches.

  The "Notify me about" exclusions are applied in one place, `FeedLoader`, on every notifications read, where they are added to whatever the view excludes itself (the Other chip excludes every other chip's category through the same field). So they are not a filter from here, which would overwrite that field rather than add to it. What this page needs is to know whether the feed it shows is out of date, so they come back as the `hidden_notification_categories` assign, recording what the feed was loaded with, which is what the Apply button compares.

  `showing` is the activity types the view asks for, which outrank a "Notify me about" switch.
  """
  def display_overrides(context, showing \\ []) do
    {filters, assigns} =
      Enum.reduce(extra_toggles(), {%{}, []}, fn {key, _toggle}, {filters, assigns} ->
        on? = display_on?(key, context)

        case display_target(key) do
          {:filter, filter} -> {Map.put(filters, filter, on?), assigns}
          {:assign, assign} -> {filters, Keyword.put(assigns, assign, on?)}
          _ -> {filters, assigns}
        end
      end)

    # the "Hide notifications from" switches likewise, applied in `FeedLoader` and recorded here only so the Apply button sees them change
    {filters,
     assigns
     |> Keyword.put(
       :hidden_notification_categories,
       Notifications.hidden_categories(context, showing)
     )
     |> Keyword.put(:hidden_notification_audiences, Notifications.hidden_audiences(context))}
  end

  @doc """
  Rows of the "Notify me about" table: `{key, label, whether its switch is wired, whether it has a "Show in Latest" switch, its description or nil}`, in config order. Each category is read once, from the list `categories_shown/1` returns. A category that never reaches the notifications feed (messages) declares `centre: false`, and its row has no such switch.

  The categories, their order and their labels come from `Bonfire.Social.Notifications`, the same
  declaration the chips read, so a switch can't hide something other than what its chip shows.
  """
  def notification_rows do
    Notifications.categories_shown(:row)
    |> Enum.map(fn {key, category} = key_and_category ->
      {key, Notifications.label_for(key_and_category),
       Notifications.implemented?(key_and_category, :row), e(category, :centre, true) != false,
       Notifications.description_for(key_and_category)}
    end)
  end

  @doc """
  The rows of the table under their headings: `{group_key, group_name, [{row, icon}]}`, in the order `Notifications.row_groups/0` declares the headings, each `row` as `notification_rows/0` gives it. A category naming no declared heading goes under the last one, so a kind added to config still shows. Headings with no rows are left out.
  """
  def grouped_rows do
    # with no headings configured, one heading holds every row, as the table did before it had headings; else every row would fall under a heading that doesn't exist and the table would be empty
    groups =
      case Notifications.row_groups() do
        empty when empty in [nil, []] -> [everything: %{name: l("Everything")}]
        groups -> groups
      end

    declared = Enum.map(groups, fn {key, _} -> key end)
    fallback = List.last(declared)

    rows =
      Notifications.categories_shown(:row)
      |> Enum.zip(notification_rows())
      |> Enum.map(fn {{key, category}, row} ->
        group = e(category, :group, nil)
        {if(group in declared, do: group, else: fallback), {row, Notifications.icon_for(key)}}
      end)

    for {key, group} <- groups,
        group_rows = for({^key, row} <- rows, do: row),
        group_rows != [] do
      {key, localise_dynamic(e(group, :name, nil) || to_string(key), Notifications),
       group_rows}
    end
  end

  @doc "The settings key of a row's switch in a column (`:latest` or `:push`), or nil where that row has no live switch there."
  def channel_key({key, _label, wired?, centre?, _description}, :latest),
    do: if(wired? and centre?, do: Notifications.show_in_centre_key(key))

  def channel_key({key, _label, wired?, _centre?, _description}, :push),
    do: if(wired?, do: push_key(key))

  @doc """
  Whether a heading's rows are on in a column: `"true"`, `"false"` or `"mixed"`, as its master check shows it, or nil when none of them has a switch there. Read as each row's own switch reads it, on unless switched off.
  """
  def group_state(rows, channel, context) do
    case for({row, _icon} <- rows, keys = channel_key(row, channel), do: keys) do
      [] ->
        nil

      keys ->
        case Enum.count(keys, &(Settings.get(&1, true, context) not in [false, "false"])) do
          0 -> "false"
          on when on == length(keys) -> "true"
          _ -> "mixed"
        end
    end
  end

  @doc """
  What a heading's master check sends: every row's switch in that column, all on, or all off when all are on already. As phx-values named like each switch's own input (`SettingsToggleThroupleLive` names them so), which `Bonfire.Common.Settings:set` unflattens into one save.
  """
  def group_values(rows, channel, state) do
    value = to_string(state != "true")

    for {row, _icon} <- rows, keys = channel_key(row, channel), into: %{} do
      {"phx-value-#{Bonfire.Common.Settings.LiveHandler.input_name(keys)}", value}
    end
  end

  @doc "How often the digest goes out (`[:notifications, :email_digest]`, `:never` until chosen), so a kind left to it can say whether it is emailed at all. At the scope the page shows, as the select beside it does: the instance default on the instance page, rather than the admin's own."
  def email_digest(context, scope \\ nil)

  def email_digest(_context, scope) when scope in [:instance, "instance"],
    do: Settings.get([:notifications, :email_digest], :never, :instance)

  def email_digest(context, _scope),
    do: Settings.get([:notifications, :email_digest], :never, context)

  @doc "Whether that digest doesn't go out at all, as the Email column's chips read it."
  defdelegate digest_paused?(digest), to: Bonfire.UI.Social.NotificationEmailChoiceLive, as: :paused?

  @doc "The digest select's input name, as the settings handler unflattens it."
  def email_digest_input,
    do:
      IO.iodata_to_binary(
        Bonfire.Common.Settings.LiveHandler.input_name([:notifications, :email_digest])
      )

  @doc "The digest select's options, each saying the whole state. For one account a digest that never goes out is a paused one; as the instance's default it is plainly none."
  def email_digest_options(scope) do
    [
      daily: l("Daily digest"),
      weekly: l("Weekly digest"),
      monthly: l("Monthly digest"),
      never:
        if(scope in [:instance, "instance"], do: l("No digest"), else: l("Digest paused"))
    ]
  end

  @doc "Audience options shown as a design preview, not implemented policies."
  # replaced by `Bonfire.Social.Notifications.audiences/0`, declared in config beside the categories, where each audience is also what it selects. This preview list offered "moderated accounts" (out of scope: no such state exists) and private mentions (messages, which go to the inbox)
  # def audience_types do
  #   [
  #     {"not_followed", l("People you don’t follow"),
  #      l("Accounts outside the people you follow.")},
  #     {"not_following", l("People not following you"), l("Accounts that don’t follow you.")},
  #     {"new", l("New accounts"), l("Accounts created in the past 30 days.")},
  #     {"private", l("Unsolicited private mentions"),
  #      l("Private mentions outside an existing conversation.")},
  #     {"moderated", l("Moderated accounts"), l("Accounts limited by instance moderators.")},
  #     {"bots", l("Bots"), l("Accounts marked as automated.")}
  #   ]
  # end
end
