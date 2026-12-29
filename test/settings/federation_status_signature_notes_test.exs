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

    {:ok, conn: conn(user: me, account: account), me: me}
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

  test "a remote media job is listed on the federation tab with the file's origin", %{
    conn: conn,
    me: me
  } do
    url = "https://media-origin.example.com/files/cat.png"

    {:ok, media} =
      Bonfire.Files.save_url_as_media(
        me,
        url,
        %{media_type: "image/png", client_name: url},
        Bonfire.Files.ImageUploader
      )

    Bonfire.Files.RemoteMediaWorker.new(%{"media_id" => media.id})
    |> Bonfire.Common.Repo.insert!()

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")

    assert html =~ "Fetching remote file"
    assert html =~ "media-origin.example.com"
  end

  test "a remote media job of a row that has been filled shows the origin, not our storage path",
       %{conn: conn, me: me} do
    origin = "https://media-origin-filled.example.com/files/fox.png"

    # a row as the job leaves it: a local file in `path`, the origin only in `metadata["urls"]`
    media = Bonfire.Social.Fake.upload_media(:images, me, "filled")

    assert is_binary(media.path) and media.path != "",
           "control: the row has a local path"

    media =
      media
      |> Ecto.Changeset.change(metadata: Map.put(media.metadata || %{}, "urls", [origin]))
      |> Bonfire.Common.Repo.update!()

    Bonfire.Files.RemoteMediaWorker.new(%{"media_id" => media.id})
    |> Bonfire.Common.Repo.insert!()

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")

    assert html =~ "Fetching remote file", "control: the job is listed"
    assert html =~ "media-origin-filled.example.com"

    refute html =~ "/data/uploads",
           "our storage path is on the page: #{inspect(Regex.scan(~r/.{0,200}\/data\/uploads.{0,100}/s, html))}"
  end

  test "the federation tab lists the queues of the configured federation group", %{
    conn: conn,
    me: me
  } do
    alias Bonfire.Common.{Config, ObanPresets}
    require Config

    original = Config.get([ObanPresets, :queue_type_groups], nil)
    on_exit(fn -> Config.put([ObanPresets, :queue_type_groups], original) end)

    url = "https://media-origin-group.example.com/files/bird.png"

    {:ok, media} =
      Bonfire.Files.save_url_as_media(
        me,
        url,
        %{media_type: "image/png", client_name: url},
        Bonfire.Files.ImageUploader
      )

    Bonfire.Files.RemoteMediaWorker.new(%{"media_id" => media.id})
    |> Bonfire.Common.Repo.insert!()

    incoming_job(%{})

    Config.put([ObanPresets, :queue_type_groups],
      federation: [:remote_media, :federator_incoming],
      import: [:import]
    )

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")
    assert html =~ "media-origin-group.example.com", "control: the configured queue is listed"
    assert html =~ "Receiving activity", "control: the configured queue is listed"

    # the group is what decides: a queue taken out of it is no longer on the tab
    Config.put([ObanPresets, :queue_type_groups],
      federation: [:federator_incoming],
      import: [:import]
    )

    {:ok, _view, html} = live(conn, "/settings/instance/federation_status")
    assert html =~ "Receiving activity"
    refute html =~ "media-origin-group.example.com"
  end

  test "a remote media job that names a user shows on that user's own page, and not on another user's",
       %{conn: conn, me: me} do
    url = "https://media-origin-own.example.com/files/dog.png"

    {:ok, media} =
      Bonfire.Files.save_url_as_media(
        me,
        url,
        %{media_type: "image/png", client_name: url},
        Bonfire.Files.ImageUploader
      )

    Bonfire.Files.RemoteMediaWorker.new(%{"media_id" => media.id, "user_id" => me.id})
    |> Bonfire.Common.Repo.insert!()

    {:ok, _view, html} = live(conn, "/settings/user/federation_status")

    assert html =~ "Fetching remote file"
    assert html =~ "media-origin-own.example.com"

    other_account = fake_account!()
    other = fake_user!(other_account)

    {:ok, _view, other_html} =
      live(conn(user: other, account: other_account), "/settings/user/federation_status")

    refute other_html =~ "media-origin-own.example.com"
  end
end
