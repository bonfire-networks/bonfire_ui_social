defmodule Bonfire.UI.Social.Activity.CWLive do
  use Bonfire.UI.Common.Web, :stateless_component

  alias Bonfire.UI.Social.Activity.MediaCoverLive

  prop summary, :string, default: nil
  prop cw, :boolean, default: nil
  prop activity_component_id, :string, default: nil

  @doc "Replaces \"Content Warning\" when the author isn't who closed the post (eg. \"Hidden by filters\")"
  prop label, :string, default: nil

  @doc "How many media files Show opens along with the text"
  prop media_count, :integer, default: nil

  @doc "Shows the warning without a button, for the post above a reply"
  prop caption, :boolean, default: false

  defp closed_parts(id), do: "#content_#{id}, #cw_quotes_#{id}, #cw_media_#{id}"
end
