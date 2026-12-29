defmodule Bonfire.UI.Social.Feeds.PostBodyRenderBenchmarkTest do
  @moduledoc """
  How much of rendering a feed page goes to turning post bodies into HTML.

  The same 20 loaded posts are rendered with their bodies as markdown (as local posts are stored), as HTML (as remote posts are stored, and sanitised again at each view), and with no body at all. The last one is the most that could be saved on bodies, including the cost of putting them in the page.

  A long article is measured on its own, whole (as on its page) and as the excerpt a feed shows of it, with and without code blocks, which are highlighted.

  Excluded from the normal suite (`@moduletag :benchmark`). Run:

      just test extensions/bonfire_ui_social/test/components/feeds/post_body_render_benchmark_test.exs --only benchmark
  """
  use Bonfire.UI.Social.ConnCase, async: false
  use Bonfire.Common.E

  import Bonfire.UI.Common

  alias Bonfire.Common.Text
  alias Bonfire.Posts
  alias Bonfire.UI.Common.HtmlBodyLive

  @moduletag :ui
  @moduletag :benchmark
  @moduletag timeout: :infinity

  @feed_size 20

  @short "Good morning! Has anyone tried the *new* bakery on the corner? #food"

  @medium """
  We spent the weekend repairing bikes at the community workshop, and **eleven** of them are back on the road.

  Things we could use for next time:

  - inner tubes, any size
  - a decent chain tool
  - people who like cake

  More details at https://example.com/workshop/next and in [our notes](https://example.com/notes).

  #bikes #repair
  """

  @long String.duplicate(
          """
          ## What we learned

          Running a small server for friends is mostly *listening*. People tell you what is wrong, if you ask, and then you fix it together. See [the write-up](https://example.com/write-up) for the numbers.

          > It was slow on Tuesday, and then it wasn't.

          1. Measure first
          2. Change one thing
          3. Measure again

          """,
          5
        )

  # mostly short posts, as in a microblog feed
  @bodies List.duplicate(@short, 12) ++ List.duplicate(@medium, 7) ++ [@long]

  @section """
  ## Keeping a small server healthy

  Running a server for a few hundred people is mostly *patience*. The machine is rarely the problem, and when it is, the graphs show it **hours** before anyone writes to you. What takes time is the rest: explaining a change, waiting for the replies, and changing it again. We kept notes for a year, and this section is what we would have liked to read [before we started](https://example.com/before).

  The first thing we learned is that nobody reads an announcement twice. If the date matters, put it in the first line, and again in the last one. The second is that people forgive an outage much faster than a surprise, so a boring message sent early does more good than a clever one sent late.

  > We thought the disk was full. It wasn't, but by then we had deleted the old backups.

  ### What we check every week

  1. That a backup can be *restored*, not only that it exists
  2. The slowest ten queries, and whether they are the same as last week
  3. Accounts waiting for a reply
     - new ones first
     - then the ones that asked twice

  | What | How often | Who |
  |---|---|---|
  | Restore a backup | weekly | whoever is around |
  | Update the system | monthly | two people |
  | Read the logs | never enough | everyone |

  None of it is difficult, and all of it is easy to skip. The list only works because somebody asks about it at the start of every meeting, and because the answer "we didn't" is fine as long as it is said aloud. See [the full checklist](https://example.com/checklist) and `runbook.md` for the details.

  """

  @code """
  ```elixir
  defmodule Backup do
    @moduledoc "Restores the latest backup into a scratch database, and counts its rows."

    def check(path, opts \\\\ []) do
      with {:ok, db} <- restore(path, Keyword.get(opts, :timeout, 60_000)),
           count when count > 0 <- count_rows(db, "users") do
        {:ok, count}
      else
        0 -> {:error, :empty}
        {:error, reason} -> {:error, reason}
      end
    end
  end
  ```

  """

  # about 2,000 words each
  @articles %{
    "without code" => String.duplicate(@section, 7),
    "with 7 code blocks" => String.duplicate(@section <> @code, 7)
  }

  setup do
    level = Logger.level()
    Logger.configure(level: :error)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "rendering one long article, whole and as the excerpt a feed shows" do
    opts = HtmlBodyLive.rich_opts()

    for {name, markdown} <- @articles do
      html = rendered(markdown, opts)
      assert html =~ "<table"
      assert html =~ "<h2"

      # converting the whole body to show the start of it, which `Text.excerpt/4` avoids
      whole_excerpt = fn body ->
        body
        |> Text.maybe_markdown_to_html()
        |> Text.text_only()
        |> Text.sentence_truncate(280, "…")
      end

      assert whole_excerpt.(markdown) =~ "Keeping a small server healthy"
      assert Text.excerpt(markdown, 280, "…") == whole_excerpt.(markdown)

      words = markdown |> String.split() |> length()
      IO.puts("\n=== One article #{name} (#{words} words) ===")

      benchmark(%{
        "whole: from markdown" => fn -> rendered(markdown, opts) end,
        "whole: from HTML, sanitised at view" => fn -> rendered(html, opts) end,
        "whole: from HTML, as is" => fn -> rendered(html, HtmlBodyLive.rich_opts(true)) end,
        "excerpt: converting the whole markdown" => fn -> whole_excerpt.(markdown) end,
        "excerpt: converting the whole HTML" => fn -> whole_excerpt.(html) end,
        "excerpt: Text.excerpt/4 from markdown" => fn -> Text.excerpt(markdown, 280, "…") end,
        "excerpt: Text.excerpt/4 from remote HTML" => fn ->
          Text.excerpt(html, 280, "…", skip_markdown: true)
        end
      })
    end
  end

  # a feed page of `@bodies`, loaded for a viewer
  defp published_feed do
    Process.put([:bonfire, :default_pagination_limit], 50)
    Process.put([:bonfire, :feed_live_update_many_preload_mode], :inline)

    # no previews for the links: they would be rendered next to the body, not in it
    Tesla.Mock.mock_global(fn _ -> %Tesla.Env{status: 404, body: ""} end)

    viewer = fake_user!(fake_account!())
    author = fake_user!()

    for body <- @bodies do
      {:ok, _} =
        Posts.publish(
          current_user: author,
          post_attrs: %{post_content: %{html_body: body}},
          boundary: "public"
        )
    end

    feed =
      Bonfire.Social.FeedLoader.feed(
        :user_activities,
        %{subjects: [author.id]},
        current_user: viewer,
        limit: @feed_size,
        # loaded here, so that rendering uses the bodies it is given rather than loading them
        preload: [:feed, :with_object_more, :with_object_peered, :feed_postload]
      )

    {viewer, feed}
  end

  test "rendering a feed page with markdown, HTML and no bodies" do
    {viewer, feed} = published_feed()
    stored = Enum.map(feed.edges, &e(&1, :activity, :object, :post_content, :html_body, nil))
    assert length(stored) == @feed_size
    assert Enum.all?(stored, &is_binary/1)

    opts = HtmlBodyLive.rich_opts()
    html = Enum.map(stored, &rendered(&1, opts))
    assert Enum.all?(html, &String.starts_with?(&1, "<"))

    page = fn bodies ->
      feed = %{feed | edges: with_bodies(feed.edges, bodies)}
      fn -> render_feed(feed, viewer) end
    end

    markdown_page = page.(stored)
    html_page = page.(html)
    empty_page = page.(List.duplicate(nil, @feed_size))

    # the bodies are in the page, or not, as each case says
    assert markdown_page.() =~ "community workshop"
    assert html_page.() =~ "community workshop"
    refute empty_page.() =~ "community workshop"
    assert empty_page.() =~ ~s(data-id="activity")

    IO.puts("\n=== The feed page (#{@feed_size} posts, already loaded) ===")

    benchmark(%{
      "page: markdown bodies" => markdown_page,
      "page: HTML bodies, sanitised at view" => html_page,
      "page: no bodies" => empty_page
    })

    IO.puts("\n=== Only the #{@feed_size} bodies ===")

    benchmark(%{
      "bodies: from markdown" => fn -> Enum.each(stored, &rendered(&1, opts)) end,
      "bodies: from HTML, sanitised at view" => fn -> Enum.each(html, &rendered(&1, opts)) end,
      "bodies: from HTML, as is" => fn ->
        Enum.each(html, &rendered(&1, HtmlBodyLive.rich_opts(true)))
      end
    })
  end

  defp benchmark(scenarios) do
    Benchee.run(scenarios,
      time: 8,
      warmup: 2,
      memory_time: 1,
      percentiles: [50, 99],
      print: [fast_warning: false],
      formatters: [{Benchee.Formatters.Console, extended_statistics: true}]
    )
  end

  defp rendered(body, opts), do: body |> rich(opts) |> Phoenix.HTML.safe_to_string()

  defp with_bodies(edges, bodies) do
    Enum.zip_with(edges, bodies, fn edge, body ->
      update_in(edge.activity.object.post_content, &%{&1 | html_body: body})
    end)
  end

  defp render_feed(feed, viewer) do
    render_stateful(
      Bonfire.UI.Social.FeedLive,
      %{feed: feed.edges, page_info: feed.page_info},
      %{current_user: viewer}
    )
  end
end
