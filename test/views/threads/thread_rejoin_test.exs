defmodule Bonfire.UI.Social.Threads.RejoinTest do
  @moduledoc """
  LiveView clears streamed entries on every join, so after a reconnect a thread has to come back in the join itself, with the replies that were loaded and the one that was on screen. The browser sends both (`thread_rejoin`, see `thread_live.hooks.js`).
  """
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias Bonfire.Posts
  alias Bonfire.Social.Threads.LiveHandler
  alias Bonfire.UI.Social.ThreadLive

  setup do
    alice = fake_user!(fake_account!())

    {:ok, alice: alice, bob: fake_user!(fake_account!()), op: publish!(alice, "OP")}
  end

  defp publish!(user, body, reply_to \\ nil, boundary \\ "public") do
    attrs = %{post_content: %{html_body: "<p>#{body}</p>"}}
    attrs = if reply_to, do: Map.put(attrs, :reply_to_id, reply_to.id), else: attrs

    {:ok, post} = Posts.publish(current_user: user, post_attrs: attrs, boundary: boundary)
    post
  end

  # a thread too big to load whole, which loads one top-level reply at a time
  defp long_thread!(user, op, count) do
    Process.put([:bonfire, :thread_pagination_hard_limit], 1)
    Process.put([:bonfire, :thread_default_root_reply_limit], 1)

    for n <- 1..count, do: publish!(user, "reply #{n}", op)
  end

  # each reply answers the one before it
  defp chain!(user, op, depth) do
    Enum.scan(1..depth, op, fn n, parent -> publish!(user, "level #{n}", parent) end)
  end

  # The thread as rendered for what a browser sends when it connects. `mounts` counts this page's earlier joins, so above 0 it is a reconnect. LiveViewTest can't reconnect (it always sends `_mounts: 0`), so the page's mount hook gets the parameters directly, and the thread gets the context the hook makes of them.
  defp open(reader, op, thread_rejoin, opts \\ []) do
    connect_params = %{
      "_mounts" => opts[:mounts] || 1,
      "thread_rejoin" => thread_rejoin,
      "thread_rejoin_carried" => opts[:carried]
    }

    # read again, as the page does: its reply count decides whether the thread loads whole
    {:ok, op} =
      Bonfire.Social.Objects.read(op.id,
        current_user: reader,
        preload: Bonfire.Social.Objects.LiveHandler.default_preloads()
      )

    ThreadLive
    |> render_component(%{
      id: op.id,
      thread_id: op.id,
      object: op,
      # the page always passes one
      thread_mode: opts[:thread_mode] || :nested,
      __context__: connected_context(reader, connect_params)
    })
    |> Floki.parse_document!()
  end

  defp connected_context(reader, connect_params) do
    socket = %Phoenix.LiveView.Socket{
      view: Bonfire.UI.Social.DiscussionLive,
      endpoint: Bonfire.Web.Endpoint,
      transport_pid: self(),
      private: %{
        live_temp: %{},
        lifecycle: %Phoenix.LiveView.Lifecycle{},
        connect_params: connect_params
      },
      assigns: %{__changed__: %{}, __context__: %{current_user: reader}}
    }

    {:cont, socket} =
      Bonfire.UI.Common.LivePlugs.Helpers.on_mount([], :not_mounted_at_router, %{}, socket)

    socket.assigns.__context__
  end

  defp shown(doc) do
    doc
    |> Floki.find("[data-id=comment]")
    |> Floki.attribute("id")
    |> Enum.map(&String.replace_prefix(&1, "cc_", ""))
  end

  defp on_screen(reply, loaded), do: %{"reply" => reply, "loaded" => loaded}

  describe "after a reconnect" do
    test "a long thread comes back with as many top-level replies as were loaded", c do
      replies = long_thread!(c.alice, c.op, 4)

      doc = open(c.bob, c.op, %{c.op.id => on_screen("", 3)})

      assert shown(doc) == replies |> Enum.take(3) |> Enum.map(& &1.id)
    end

    # the browser goes to the thread's own page then, which is that page's first join
    test "so does one that was open in a preview", c do
      replies = long_thread!(c.alice, c.op, 4)

      doc = open(c.bob, c.op, %{c.op.id => on_screen("", 3)}, mounts: 0, carried: true)

      assert shown(doc) == replies |> Enum.take(3) |> Enum.map(& &1.id)
    end

    test "so does a flat one", c do
      long_thread!(c.alice, c.op, 5)

      doc = open(c.bob, c.op, %{c.op.id => on_screen("", 4)}, thread_mode: :flat)

      assert length(shown(doc)) == 4
    end

    test "never more than the limit, and then without the reply on screen, which would leave a gap",
         c do
      Process.put([:bonfire, :thread_rejoin_max_root_replies], 2)
      replies = long_thread!(c.alice, c.op, 4)
      last = List.last(replies)

      doc = open(c.bob, c.op, %{c.op.id => on_screen(last.id, 4)})

      assert shown(doc) == replies |> Enum.take(2) |> Enum.map(& &1.id)
      assert Floki.attribute(doc, "[data-role=thread]", "data-rejoined-reply") == []
    end

    test "a count that isn't a number is ignored", c do
      long_thread!(c.alice, c.op, 3)

      for loaded <- ["lots", nil, -5, %{"a" => "b"}] do
        assert length(shown(open(c.bob, c.op, %{c.op.id => on_screen("", loaded)}))) == 1
      end
    end

    test "a reply deeper than loads by default is there, with the ones above it", c do
      chain = chain!(c.alice, c.op, 6)
      deepest = List.last(chain)

      refute deepest.id in shown(open(c.bob, c.op, %{c.op.id => on_screen("", 1)}))

      doc = open(c.bob, c.op, %{c.op.id => on_screen(deepest.id, 1)})

      assert Enum.sort(shown(doc)) == chain |> Enum.map(& &1.id) |> Enum.sort()
      assert Floki.attribute(doc, "[data-role=thread]", "data-rejoined-reply") == [deepest.id]
    end

    test "a reply the reader may not see, or of another thread, isn't shown", c do
      visible = publish!(c.alice, "visible", c.op)
      private = publish!(c.alice, "private", c.op, "mentions")
      elsewhere = publish!(c.alice, "elsewhere", publish!(c.alice, "another OP"))

      for reply <- [private, elsewhere] do
        assert shown(open(c.bob, c.op, %{c.op.id => on_screen(reply.id, 1)})) == [visible.id]
      end
    end
  end

  describe "loads as usual" do
    test "on a first visit", c do
      long_thread!(c.alice, c.op, 3)

      doc = open(c.bob, c.op, %{c.op.id => on_screen("", 3)}, mounts: 0)

      assert length(shown(doc)) == 1
    end

    test "when the reconnect was of a page with another thread", c do
      long_thread!(c.alice, c.op, 3)
      other = publish!(c.alice, "another OP")

      assert length(shown(open(c.bob, c.op, %{other.id => on_screen("", 3)}))) == 1
    end
  end

  # in tests a thread always loads directly, so whether it does or in a task is asked of the function that decides
  describe "rejoin_load_opts/2" do
    setup c do
      context = %{client_threads_rejoined: %{c.op.id => %{reply_id: nil, loaded: 3}}}

      {:ok, assigns: %{thread_id: c.op.id, __context__: context}}
    end

    test "gives how to load a thread directly after a reconnect", %{assigns: assigns} do
      assert LiveHandler.rejoin_load_opts(assigns, false)[:root_limit] == 3
    end

    test "gives nothing on a first visit, for another thread, or once the reader changes the view",
         %{assigns: assigns, alice: alice} do
      # what the page's mount hook gives then (see "on a first visit" above)
      first_visit = put_in(assigns, [:__context__, :client_threads_rejoined], %{})
      other = %{assigns | thread_id: publish!(alice, "another OP").id}

      refute LiveHandler.rejoin_load_opts(first_visit, false)
      refute LiveHandler.rejoin_load_opts(other, false)
      refute LiveHandler.rejoin_load_opts(assigns, true)
    end
  end
end
