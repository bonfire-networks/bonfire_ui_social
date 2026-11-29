defmodule Bonfire.UI.Social.Activity.ThreadStatsLive do
  use Bonfire.UI.Common.Web, :stateless_component
  # alias Bonfire.Common.Text

  prop object, :any, default: nil
  prop thread_boost_count, :any, default: nil
  prop thread_like_count, :any, default: nil
  prop thread_quote_count, :any, default: nil
  prop thread_id, :string, default: nil
  prop last_reply_id, :any, default: nil
  prop showing_within, :any, default: nil
  # boosts and likes don't apply to a direct message
  prop hide_counts, :boolean, default: false

  slot default
end
