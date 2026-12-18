defmodule Bonfire.UI.Social.CSVLinkImportTest do
  @moduledoc """
  A CSV list (follows, a blocklist…) is imported as an archive is: once uploaded, or fetched from a pasted link, the page lists what it holds with counts, and the person picks what to import. A person's blocklist from a link can be kept in sync. An admin imports a blocklist for the whole instance the same way, without keeping it in sync yet.
  """
  use Bonfire.UI.Social.ConnCase, async: false
  use Oban.Testing, repo: Bonfire.Common.Repo

  @moduletag :ui

  alias Bonfire.Common.Import

  # the upload form, the only multipart one on the page
  @import_form "form[enctype='multipart/form-data']"
  @archive_form "#archive_import_form"
  @link "https://lists.example.local/blocklist.csv"

  @blocklist """
  #domain,#severity,#reject_media,#reject_reports,#public_comment,#obfuscate
  suspended.example.local,suspend,true,true,,false
  silenced.example.local,silence,false,false,,false
  """

  setup do
    # the import types other than block lists are offered only when federating
    Process.put(:federating, true)

    # the staging runs in the page's own process, so the mock is global
    Tesla.Mock.mock_global(fn
      %{url: @link} ->
        %Tesla.Env{status: 200, headers: [{"content-type", "text/csv"}], body: @blocklist}

      _ ->
        %Tesla.Env{status: 404, body: ""}
    end)

    :ok
  end

  defp run_jobs(op),
    do: for(job <- all_enqueued(worker: Import), job.args["op"] == op, do: Import.perform(job))

  defp queued_ops,
    do:
      for(job <- all_enqueued(worker: Import), job.args["op"] != "archive_cleanup", do: job.args)

  defp paste_blocklist_link(view) do
    view |> form(@import_form, %{"type" => "blocks"}) |> render_change()
    assert has_element?(view, "#{@import_form} input[name=link]")

    view |> form(@import_form, %{"type" => "blocks", "link" => @link}) |> render_submit()
    assert render_async(view) =~ "What to import"
  end

  test "a list of profiles to follow is staged once uploaded, listed with its count, then imported",
       %{} do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, view, _html} = live(conn(user: me, account: account), "/settings/user/import")

    view |> form(@import_form, %{"type" => "following"}) |> render_change()

    view
    |> file_input(@import_form, :file, [
      %{
        name: "follows.csv",
        content:
          "Account address,Show boosts\none@a.example.local,true\ntwo@b.example.local,true\nthree@c.example.local,true\n",
        type: "text/csv"
      }
    ])
    |> render_upload("follows.csv")

    assert render_async(view) =~ "What to import"
    assert has_element?(view, "#{@archive_form} label", "Follows (3)")

    view |> form(@archive_form) |> render_submit(%{"keys" => ["following"]})
    run_jobs("import_materialize")

    assert Enum.count(queued_ops(), &(&1["op"] == "follows_import")) == 3
  end

  test "a person's blocklist from a link is listed by severity, and kept in sync when ticked" do
    account = fake_account!()
    me = fake_user!(account)
    conn = conn(user: me, account: account)
    {:ok, view, _html} = live(conn, "/settings/user/blocks_import")

    paste_blocklist_link(view)
    assert has_element?(view, "#{@archive_form} label", "Blocks (1)")
    assert has_element?(view, "#{@archive_form} label", "Silences (1)")
    assert has_element?(view, "#{@archive_form} label", "Regularly check and import updates")
    # how often, daily unless the list says otherwise
    assert has_element?(
             view,
             "#{@archive_form} select[name='interval[0]'] option[value='1440'][selected]"
           )

    view
    |> form(@archive_form)
    |> render_submit(%{
      "keys" => ["blocks", "silences"],
      "options" => ["keep_importing"],
      "interval" => %{"0" => "60"}
    })

    run_jobs("import_materialize")

    assert Enum.all?(
             for(
               %{"op" => op} = args <- queued_ops(),
               op in ["blocks_import", "silences_import"],
               do: args
             ),
             &(&1["user_id"] == me.id)
           )

    {:ok, view, _html} = live(conn, "/settings/user/blocks_import")
    assert has_element?(view, "[data-role=kept]", @link)
    # kept with the frequency picked
    assert has_element?(view, "[data-role=kept_interval] option[value='60'][selected]")
  end

  test "an admin imports a blocklist from a link for the whole instance, and keeps it in sync there" do
    account = fake_account!()
    admin = fake_admin!(account)
    conn = conn(user: admin, account: account)

    {:ok, view, _html} = live(conn, "/settings/instance/blocks_import")

    paste_blocklist_link(view)
    assert has_element?(view, "#{@archive_form} label", "Blocks (1)")
    assert has_element?(view, "#{@archive_form} label", "Regularly check and import updates")

    assert view
           |> form(@archive_form)
           |> render_submit(%{"keys" => ["blocks", "silences"], "options" => ["keep_importing"]}) =~
             "Import started"

    run_jobs("import_materialize")

    blocks =
      for %{"op" => op} = args <- queued_ops(),
          op in ["blocks_import", "silences_import"],
          do: args

    assert [_, _] = blocks
    assert Enum.all?(blocks, &(&1["user_id"] == "instance_wide"))

    # listed on the instance page for every admin, not on the admin's own
    other_account = fake_account!()
    other_admin = fake_admin!(other_account)

    {:ok, view, _html} =
      live(conn(user: other_admin, account: other_account), "/settings/instance/blocks_import")

    assert has_element?(view, "[data-role=kept]", @link)

    {:ok, view, _html} = live(conn, "/settings/user/blocks_import")
    refute has_element?(view, "[data-role=kept]")
  end

  # each suggested list with a CSV link has a button that fills in its link, on a person's page and the instance's; one with none (eg. Fediseer) is only linked
  for path <- ["/settings/user/blocks_import", "/settings/instance/blocks_import"] do
    test "a suggested blocklist's button on #{path} fills in its link, to import from it" do
      account = fake_account!()
      admin = fake_admin!(account)
      {:ok, view, _html} = live(conn(user: admin, account: account), unquote(path))

      lists = Bonfire.UI.Social.ImportLive.suggested_blocklists()
      [%{csv: csv} | _] = with_csv = Enum.filter(lists, & &1[:csv])
      assert length(with_csv) < length(lists), "control: a list with no CSV link is suggested too"

      assert has_element?(view, "[data-role=use_blocklist]")
      refute has_element?(view, "#{@import_form} input[name=link][value='#{csv}']")

      view |> element("[data-role=use_blocklist][phx-value-link='#{csv}']") |> render_click()

      assert has_element?(view, "#{@import_form} input[name=link][value='#{csv}']")

      assert Enum.count(with_csv) ==
               view
               |> render()
               |> Floki.parse_document!()
               |> Floki.find("[data-role=use_blocklist]")
               |> length()
    end
  end

  test "a person's block list import offers no instance-wide list" do
    account = fake_account!()
    me = fake_user!(account)
    {:ok, view, _html} = live(conn(user: me, account: account), "/settings/user/blocks_import")

    assert has_element?(view, "#{@import_form} select option[value=blocks]")
    refute render(view) =~ "instance-wide"
  end
end
