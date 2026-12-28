defmodule Bonfire.UI.Social.FederationStatusCancelReasonsTest do
  @moduledoc """
  Federation Status says why a federation job was cancelled. A worker cancels with a code (`{:cancel, :not_public}`), or a code and a detail (`{:cancel, {:not_permitted, "..."}}`), and the page writes the code's message in the viewer's language. A reason stored as text (an older job, or a cancel written as text where it was made) is shown as it is.
  """
  use Bonfire.UI.Social.ConnCase, async: false

  @moduletag :ui

  setup do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, me} = Bonfire.Me.Users.make_admin(me, skip_boundary_check: true)

    {:ok, conn: conn(user: me, account: account)}
  end

  # a cancelled incoming job as Oban leaves it, with the reason it stores (`Oban.PerformError`'s message), written straight to the jobs table (tests may run Oban inline)
  defp cancelled_job(reason) do
    Oban.Job.new(
      %{
        "op" => "incoming_ap_doc",
        "params" => %{"id" => "https://remote.example/activities/1", "type" => "Announce"}
      },
      worker: "ActivityPub.Federator.Workers.ReceiverWorker",
      queue: "federator_incoming"
    )
    |> Ecto.Changeset.put_change(:state, "cancelled")
    |> Ecto.Changeset.put_change(:cancelled_at, DateTime.utc_now())
    |> Ecto.Changeset.put_change(:errors, [
      %{
        "at" => DateTime.utc_now(),
        "attempt" => 1,
        "error" => "ActivityPub.Federator.Workers.ReceiverWorker failed with #{inspect(reason)}"
      }
    ])
    |> Bonfire.Common.Repo.insert!()
  end

  defp status_page(conn) do
    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")
    assert html =~ "Receiving activity", "control: the job is listed"
    html
  end

  test "a job shows the id of the activity it is for", %{conn: conn} do
    cancelled_job({:cancel, :not_public})

    assert status_page(conn) =~ "https://remote.example/activities/1"
  end

  test "a job cancelled with a code shows the code's message", %{conn: conn} do
    cancelled_job({:cancel, :not_public})

    html = status_page(conn)

    assert html =~ "The boosted post is not public"
    refute html =~ ":not_public"
  end

  test "a job cancelled with a code and a detail shows the code's message and the detail", %{
    conn: conn
  } do
    cancelled_job({:cancel, {:not_permitted, "You do not have permission to react to this"}})

    html = status_page(conn)

    assert html =~ "Refused by the boundaries on this instance"
    assert html =~ "You do not have permission to react to this"
    refute html =~ ":not_permitted"
  end

  test "a job cancelled as rejected shows the message for the code and what refused it", %{
    conn: conn
  } do
    cancelled_job({:cancel, {:rejected, "activity from a blocked actor or instance"}})

    html = status_page(conn)

    assert html =~ "Refused by the federation rules of this instance"
    assert html =~ "activity from a blocked actor or instance"
    refute html =~ ":rejected"
  end

  test "a job cancelled as not allowed says the instance does not federate with the origin", %{
    conn: conn
  } do
    cancelled_job({:cancel, :not_allowed})

    html = status_page(conn)

    assert html =~ "This instance does not federate with the origin"
    refute html =~ ":not_allowed"
  end

  test "a job cancelled because a host has a private address says so", %{conn: conn} do
    cancelled_job({:cancel, :reserved_address})

    html = status_page(conn)

    assert html =~ "resolves to a private or reserved network address"
    refute html =~ "reserved_address"
  end

  test "a job cancelled for having no recipient here shows the refusal's message", %{conn: conn} do
    cancelled_job(
      {:cancel, {:recipient_not_found, Bonfire.Fail.get_error_msg(:recipient_not_found)}}
    )

    html = status_page(conn)

    assert html =~ "Could not find anyone here to send this to."
    refute html =~ ":recipient_not_found"
  end

  test "a job cancelled with a code that has no message here shows Bonfire.Fail's message for it",
       %{conn: conn} do
    cancelled_job({:cancel, :unknown_resource})

    html = status_page(conn)

    assert html =~ "Unknown resource."
  end

  test "a job cancelled with a code nothing knows shows the code", %{conn: conn} do
    cancelled_job({:cancel, :some_code_with_no_message})

    html = status_page(conn)

    assert html =~ "some_code_with_no_message"
  end

  test "a job cancelled with a reason stored as text shows the text", %{conn: conn} do
    cancelled_job({:cancel, "The Undo is not ours to apply"})

    html = status_page(conn)

    assert html =~ "The Undo is not ours to apply"
    refute html =~ ":cancel"
  end
end
