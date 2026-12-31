defmodule Bonfire.UI.Social.Activity.ActionsLive do
  use Bonfire.UI.Common.Web, :stateful_component

  alias Bonfire.Social.Feeds.LiveHandler

  prop activity, :any, default: nil
  prop creator, :any, default: nil
  prop subject_user, :any, default: nil
  prop object, :any, required: true
  prop thread_id, :string, required: true
  prop object_type, :any, required: true
  prop object_type_readable, :any, required: true
  prop verb, :string, required: true
  prop reply_count, :any, default: nil
  prop permalink, :string, required: true
  prop activity_component_id, :string, default: nil
  prop thread_title, :any, default: nil
  prop showing_within, :atom, default: nil
  prop feed_name, :any, default: nil
  prop feed_id, :any, default: nil
  prop hide_reply, :boolean, default: false
  prop viewing_main_object, :boolean, default: false
  prop flagged, :any, default: nil
  prop thread_mode, :any, default: nil
  prop object_boundary, :any, default: :skip_boundary_preload
  prop is_remote, :boolean, default: false
  prop hide_more_actions, :boolean, default: false
  prop parent_id, :any, default: nil
  prop published_in, :any, default: nil
  prop labelled, :any, default: nil
  prop hide_actions, :any, default: false
  prop is_answer, :boolean, default: false
  prop can_pin_in_thread, :boolean, default: false
  prop participants, :any, default: nil
  prop quotes, :list, default: []
  prop my_boost, :any, default: nil
  prop my_like, :any, default: nil
  prop my_bookmark, :any, default: nil
  # counts assigned by `update_many` batch preloads (when activity counts are enabled)
  prop boost_count, :any, default: nil
  prop like_count, :any, default: nil

  # the [:ui, :show_activity_counts] setting resolved once per `update_many` batch (nil = children look it up themselves)
  prop show_counts, :any, default: nil

  def update_many(assigns_sockets) do
    # so a boost made elsewhere on the page reaches these actions, as `ComponentID.send_updates` finds components by object id
    for {%{id: component_id, object: object}, _socket} <- assigns_sockets,
        object_id = id(object),
        do: ComponentID.register_alias(__MODULE__, object_id, component_id)

    assigns_sockets
    |> LiveHandler.actions_update_many(caller_module: __MODULE__)
    |> Enum.map(fn
      {assigns, socket} ->
        assign(socket, assigns)

      socket ->
        socket
    end)
  end

  @doc "Whether the object is a reply, going by what is loaded on the activity or the object."
  def reply?(activity, object),
    do:
      not is_nil(
        e(activity, :replied, :reply_to_id, nil) || e(object, :replied, :reply_to_id, nil)
      )

  def count(replied) do
    e(replied, :nested_replies_count, 0) + e(replied, :direct_replies_count, 0)
  end

  def the_activity(activity, object) do
    activity || e(object, :activity, nil) || object
  end
end
