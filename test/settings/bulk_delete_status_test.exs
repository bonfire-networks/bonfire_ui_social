defmodule Bonfire.UI.Social.BulkDeleteStatusTest do
  @moduledoc """
  A queued bulk delete of a person's own data is listed on their federation status page, next to the deliveries it causes, and can be cancelled there while it waits. Nobody else sees it.
  """
  use Bonfire.UI.Social.ConnCase, async: false

  @moduletag :ui

  alias Bonfire.Common.Repo
  alias Bonfire.Social.BulkDelete

  setup do
    account = fake_account!()
    me = fake_user!(account)

    {:ok, conn: conn(user: me, account: account), me: me}
  end

  defp job_state(job_id), do: Repo.get!(Oban.Job, job_id).state

  test "my waiting bulk delete is listed on my federation status page", %{conn: conn, me: me} do
    assert {:ok, job} = BulkDelete.enqueue(:own, me, %{object_types: [:Event]})
    assert job_state(job.id) in ["available", "scheduled"], "control: the job waits in the queue"

    {:ok, _view, html} = live(conn, "/settings/user/federation_status")

    assert html =~ "Deleting some of your data"
  end

  test "an instance admin's remote prune is labelled \"Delete some data\", an own delete \"Delete some of my data\"",
       %{conn: conn, me: me} do
    assert {:ok, _} = BulkDelete.enqueue(:own, me, %{object_types: [:Event]})

    {:ok, _view, own_html} = live(conn, "/settings/user/federation_status")
    assert own_html =~ "Delete some of my data"
    assert own_html =~ "Deleting some of your data"
    refute own_html =~ "Delete some data"

    admin_account = fake_account!()
    admin = fake_admin!(admin_account)
    assert {:ok, job} = BulkDelete.enqueue(:remote, admin, %{})
    assert job.args["scope"] == "remote"

    {:ok, _view, html} =
      live(conn(user: admin, account: admin_account), "/settings/user/federation_status")

    assert html =~ "Delete some data"
    assert html =~ "Deleting some data"
    # the settings nav links a page of that name, so it is left out
    page =
      html
      |> Floki.parse_document!()
      |> Floki.filter_out("a[href='/settings/user/delete_data']")
      |> Floki.raw_html()

    refute page =~ "Delete some of my data"
    refute html =~ "Deleting some of your data"
  end

  test "another user does not see my bulk delete", %{me: me} do
    assert {:ok, _job} = BulkDelete.enqueue(:own, me, %{object_types: [:Event]})

    other_account = fake_account!()
    other = fake_user!(other_account)

    {:ok, _view, other_html} =
      live(conn(user: other, account: other_account), "/settings/user/federation_status")

    refute other_html =~ "Deleting some of your data"
  end

  test "cancelling it from the status page marks the job cancelled", %{conn: conn, me: me} do
    assert {:ok, job} = BulkDelete.enqueue(:own, me, %{object_types: [:Event]})

    {:ok, view, html} = live(conn, "/settings/user/federation_status")
    assert html =~ "Deleting some of your data", "control: the job is listed"

    view
    |> element("button[phx-click=cancel_jobs_by_type][phx-value-type=bulk_delete]")
    |> render_click()

    assert job_state(job.id) == "cancelled"
  end
end
