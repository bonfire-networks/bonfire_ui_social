defmodule Bonfire.UI.Social.Activity.DateAgoLive do
  use Bonfire.UI.Common.Web, :stateless_component

  prop date_ago, :any, default: nil
  prop object_id, :any, default: nil
  prop activity_id, :any, default: nil
  prop parent_id, :any, default: nil

  @doc "How the viewer chose to show the date of activities: `:relative`, or one of `date_format_options/1`."
  def date_format(context) do
    Settings.declare_and_get(
      [
        category: :appearance,
        name: l("Date format"),
        description: l("Select how to display the date/time of activities"),
        scopes: [:user, :instance],
        type: {:enum_from_fun, {__MODULE__, :date_format_options}},
        # the formats are atoms (`{#match :relative}` in the template), which a select posts as text
        stored_as: :atom
      ],
      [:ui, :date_time_format],
      :relative,
      context: context
    )
  end

  @doc "The date formats to choose from, as `{format, label}` options: relative, then those of CLDR for the current locale (`Bonfire.Common.DatesTimes.available_formats/2`), which are only known at runtime."
  def date_format_options(_context \\ nil),
    do: Keyword.merge([relative: l("Relative")], Bonfire.Common.DatesTimes.available_formats())

  # logs the unknown format setting, and formats with the default one
  def format_with_default(date_time, format) do
    error(format, "invalid format in settings")
    Bonfire.Common.DatesTimes.format(date_time)
  end
end
