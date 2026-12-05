defmodule Bonfire.UI.Social.Activity.DateAgoLive do
  use Bonfire.UI.Common.Web, :stateless_component

  prop date_ago, :any, default: nil
  prop object_id, :any, default: nil
  prop activity_id, :any, default: nil
  prop parent_id, :any, default: nil

  # logs the unknown format setting, and formats with the default one
  def format_with_default(date_time, format) do
    error(format, "invalid format in settings")
    Bonfire.Common.DatesTimes.format(date_time)
  end
end
