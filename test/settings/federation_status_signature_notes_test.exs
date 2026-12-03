defmodule Bonfire.UI.Social.FederationStatusSignatureNotesTest do
  @moduledoc """
  Federation Status shows what a job noted as worth a look though it went on (`meta["notes"]`, see `ActivityPub.Federator.Worker.note/3`): for an incoming activity, what its receiver found about its signatures (accepted with a proof or signature that does not hold or cannot be checked, signed in part only, or accepted anyway by config). A job with nothing noted shows nothing of the kind.
  """
  use Bonfire.UI.Social.ConnCase, async: false

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, me} = Bonfire.Me.Users.make_admin(me, skip_boundary_check: true)

    {:ok, conn: conn(user: me, account: account)}
  end

  # an incoming activity's job as the receiver leaves it, written straight to the jobs table (tests may run Oban inline)
  defp incoming_job(meta) do
    Oban.Job.new(
      %{
        "op" => "incoming_ap_doc",
        "params" => %{"id" => "https://remote.example/activities/1", "type" => "Create"}
      },
      worker: "ActivityPub.Federator.Workers.ReceiverWorker",
      queue: "federator_incoming",
      meta: meta
    )
    |> Ecto.Changeset.put_change(:state, "completed")
    |> Ecto.Changeset.put_change(:completed_at, DateTime.utc_now())
    |> Bonfire.Common.Repo.insert!()
  end

  test "what the receiver noted about an activity's signatures is shown with its job", %{
    conn: conn
  } do
    incoming_job(%{"notes" => ["signature: {:error, :partially_unsigned}"]})

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")

    assert html =~ "Receiving activity", "control: the job is listed"
    assert html =~ "Show notes"
    assert html =~ "signature: {:error, :partially_unsigned}"
  end

  test "a job with nothing noted shows no notes", %{conn: conn} do
    incoming_job(%{})

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")

    assert html =~ "Receiving activity", "control: the job is listed"
    refute html =~ "Show notes"
  end
end
