defmodule Bonfire.UI.Social.ImportSuccessRateTest do
  @moduledoc """
  The import status "Success Rate" counts only the jobs that have finished: successful out of successful plus failed. Jobs still queued or running don't lower it, and it is empty when nothing has finished yet.
  """
  use Bonfire.UI.Social.ConnCase, async: false

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)

    {:ok, conn: conn(user: me, account: account), me: me}
  end

  # `count` import jobs of the person's in the given state, written straight to the jobs table so they wait there rather than running (tests may run Oban inline)
  defp insert_jobs(me, state, count) do
    for n <- 1..count do
      Oban.Job.new(
        %{
          "op" => "follows_import",
          "user_id" => me.id,
          "identifier" => "someone#{n}@example.local"
        },
        worker: "Bonfire.Common.Import",
        queue: "import",
        state: state
      )
      |> Bonfire.Common.Repo.insert!()
    end
  end

  defp success_rate(conn) do
    {:ok, view, _html} = live(conn, "/settings/user/import_status")

    view
    |> element("[data-role=success_rate]")
    |> render()
    |> Floki.parse_fragment!()
    |> Floki.text()
    |> String.trim()
  end

  test "queued jobs don't lower the success rate", %{conn: conn, me: me} do
    insert_jobs(me, "completed", 10)
    insert_jobs(me, "available", 90)

    assert success_rate(conn) == "100.0%"
  end

  test "failed jobs count against the success rate", %{conn: conn, me: me} do
    insert_jobs(me, "completed", 3)
    insert_jobs(me, "discarded", 1)
    insert_jobs(me, "available", 50)

    assert success_rate(conn) == "75.0%"
  end

  # a control: with nothing queued the rate is the same whether or not queued jobs are counted, so this shows the selector reads the real rate element
  test "failed jobs with nothing queued give the plain rate", %{conn: conn, me: me} do
    insert_jobs(me, "completed", 3)
    insert_jobs(me, "discarded", 1)

    assert success_rate(conn) == "75.0%"
  end

  test "no success rate when nothing has finished", %{conn: conn, me: me} do
    insert_jobs(me, "available", 5)

    assert success_rate(conn) == "-"
  end
end
