defmodule Bonfire.UI.Social.FeedFiltersTimeBeforeTest do
  @moduledoc """
  The filters editor's "Older than" row sets `time_limit_before` (in days). Only a host that lists it in its `sections` shows it: feeds, which list every section by default, do not.
  """
  use ExUnit.Case, async: true
  @moduletag :ui

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Bonfire.UI.Social.FeedFiltersModalContentLive, as: Editor

  defp editor(attrs \\ %{}) do
    Map.merge(
      %{id: "draft", feed_filters: %{}, context_key: :local, apply_to: :parent},
      attrs
    )
  end

  defp socket, do: %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}}}

  test "the sections an editor shows by default leave the row out" do
    refute :time_before in Editor.sections()

    {:ok, default} = Editor.update(editor(), socket())
    refute :time_before in default.assigns.sections
  end

  test "the row is shown only when the host lists it" do
    shown = render_component(Editor, editor(%{sections: [:time_range, :time_before]}))
    assert shown =~ "Older than"
    assert shown =~ "1 week"
    assert shown =~ "1 year"

    assert render_component(Editor, editor(%{sections: [:time_range]})) =~ "Posted",
           "control: the other rows are shown"

    refute render_component(Editor, editor(%{sections: [:time_range]})) =~ "Older than"
    refute render_component(Editor, editor()) =~ "Older than"
  end

  test "choosing a period sets time_limit_before in days, and Apply sends it" do
    attrs = editor(%{sections: [:time_before]})
    {:ok, socket} = Editor.update(attrs, socket())

    for {choice, days} <- [{"7", 7}, {"30", 30}, {"180", 180}, {"365", 365}] do
      {:noreply, chosen} =
        Editor.handle_event("set_filter", %{"time_limit_before" => choice}, socket)

      {:noreply, _} = Editor.handle_event("apply", %{}, chosen)
      assert_received {Editor, :apply, %{time_limit_before: ^days}}
    end
  end

  test "choosing any time clears it, and it stays cleared when applied over an applied one" do
    attrs = editor(%{sections: [:time_before], feed_filters: %{time_limit_before: 30}})
    {:ok, socket} = Editor.update(attrs, socket())

    {:noreply, cleared} = Editor.handle_event("set_filter", %{"time_limit_before" => ""}, socket)
    {:noreply, _} = Editor.handle_event("apply", %{}, cleared)
    assert_received {Editor, :apply, %{time_limit_before: nil}}

    assert %{time_limit_before: nil} = Editor.filters_to_apply(%{}, %{time_limit_before: 30})
  end

  test "Reset clears it when the host shows the row" do
    assert %{} == Editor.reset_filters(%{time_limit_before: 30}, [:time_before])
  end
end
