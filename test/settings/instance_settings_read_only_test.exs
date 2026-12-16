defmodule Bonfire.UI.Social.InstanceSettingsReadOnlyTest do
  @moduledoc """
  A role that may only look at an instance settings tab (`read:` in `Bonfire.UI.Me.InstanceSettings`) reaches the tab's component, so the component's own writes and reads check their verbs: importing instance-wide blocks needs `:block`, and everyone's jobs and the current config values need `:configure`.
  """
  # jobs are written straight to the jobs table
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  # the upload form, the only multipart one on the page (its `phx-submit` is a JS command, not the event name)
  @import_form "form[enctype='multipart/form-data']"
  @refused "You may not import blocks for the whole instance."
  # the component's notice for a queued upload, whether Oban runs inline or not
  @queued "1 items queued for import"

  setup do
    account = fake_account!()
    # the admin flag is on the account, so the admin gets an account of their own
    admin_account = fake_account!()

    {:ok,
     account: account,
     admin_account: admin_account,
     mediator: Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate),
     admin: fake_admin!(admin_account)}
  end

  # let `:mediate` look at `tab`, as a `declare_instance_tab` with a `read:` verb would, restored after the test
  defp readable_by_mediators(tab) do
    original = Bonfire.Common.ConfigSettingsRegistry.cached_data()
    access = [edit: :configure, read: :mediate]

    planted =
      Map.update(original, :instance_tab_access, %{tab => access}, &Map.put(&1, tab, access))

    :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, planted)
    on_exit(fn -> :persistent_term.put(Bonfire.Common.ConfigSettingsRegistry, original) end)
  end

  # a queued import job of `user`'s, waiting in the jobs table (tests may run Oban inline)
  defp queue_import_job(user, identifier) do
    Oban.Job.new(
      %{"op" => "test_labelled_import", "user_id" => user.id, "identifier" => identifier},
      worker: "Bonfire.Common.Import",
      queue: "import"
    )
    |> Bonfire.Common.Repo.insert!()
  end

  # submit an import of `type` on the instance blocks import tab, with a one-row CSV uploaded, and return the page after the component's flash
  defp import_instance_wide(conn, type) do
    {:ok, view, _html} = live(conn, "/settings/instance/blocks_import")

    view
    |> file_input(@import_form, :file, [
      %{
        name: "list.csv",
        content: "Account address\nzz-instance-wide@example.org\n",
        type: "text/csv"
      }
    ])
    |> render_upload("list.csv")

    # sent as params, not through `form/3`, so a type the select doesn't offer can still be submitted, as a crafted request would
    view |> element(@import_form) |> render_submit(%{"type" => type})
    render(view)
  end

  test "a mediator, who may look at blocks import, can't import instance-wide blocks", %{
    account: account,
    admin_account: admin_account,
    mediator: mediator,
    admin: admin
  } do
    {:ok, _view, html} =
      live(conn(user: mediator, account: account), "/settings/instance/blocks_import")

    assert html =~ ~r/<fieldset[^>]* disabled/, "control: the page is read-only"

    html = import_instance_wide(conn(user: mediator, account: account), "blocks")
    assert html =~ @refused
    refute html =~ @queued

    html = import_instance_wide(conn(user: admin, account: admin_account), "blocks")
    refute html =~ @refused
    assert html =~ @queued, "control: an admin's upload is queued"
  end

  test "a role holding :block imports only block lists for the whole instance", %{
    account: account
  } do
    blocker = Bonfire.Me.Fake.instance_role!(fake_user!(account), :block)

    html = import_instance_wide(conn(user: blocker, account: account), "following")
    assert html =~ @refused
    refute html =~ @queued

    html = import_instance_wide(conn(user: blocker, account: account), "blocks")
    assert html =~ @queued, "control: a block list is"
  end

  test "an instance-wide import links to the instance's import status, for whoever may see it", %{
    account: account,
    admin_account: admin_account,
    admin: admin
  } do
    conn(user: admin, account: admin_account)
    |> visit("/settings/instance/blocks_import")
    |> assert_has("#import-past a[href='/settings/instance/import_status']")

    # `:block` is enough to import, not to open that page
    blocker = Bonfire.Me.Fake.instance_role!(fake_user!(account), :block)

    conn(user: blocker, account: account)
    |> visit("/settings/instance/blocks_import")
    |> assert_has(@import_form)
    |> refute_has("#import-past")
  end

  test "the instance's block lists download from its export page", %{
    admin_account: admin_account,
    admin: admin
  } do
    session =
      conn(user: admin, account: admin_account) |> visit("/settings/instance/blocks_export")

    for type <- ["silenced", "ghosted"] do
      assert_has(
        session,
        "#export-blocks a[download][href='/settings/export/csv/#{type}?scope=instance_wide']"
      )
    end
  end

  test "a mediator looking at the import status sees only their own jobs", %{
    account: account,
    admin_account: admin_account,
    mediator: mediator,
    admin: admin
  } do
    readable_by_mediators(:import_status)
    queue_import_job(mediator, "zz-mine-1")
    queue_import_job(fake_user!(), "zz-theirs-1")

    {:ok, _view, html} =
      live(conn(user: mediator, account: account), "/settings/instance/import_status")

    assert html =~ "zz-mine-1", "control: their own job is listed"
    refute html =~ "zz-theirs-1"

    {:ok, _view, html} =
      live(conn(user: admin, account: admin_account), "/settings/instance/import_status")

    assert html =~ "zz-mine-1"
    assert html =~ "zz-theirs-1", "control: an admin sees everyone's"
  end

  test "a mediator looking at the config registry sees no current values", %{
    account: account,
    admin_account: admin_account,
    mediator: mediator,
    admin: admin
  } do
    readable_by_mediators(:config_settings_registry)

    {:ok, _view, html} =
      live(conn(user: mediator, account: account), "/settings/instance/config_settings_registry")

    assert html =~ "data-role=\"hidden_value\""

    {:ok, _view, html} =
      live(
        conn(user: admin, account: admin_account),
        "/settings/instance/config_settings_registry"
      )

    refute html =~ "data-role=\"hidden_value\"", "control: an admin sees them"
  end
end
