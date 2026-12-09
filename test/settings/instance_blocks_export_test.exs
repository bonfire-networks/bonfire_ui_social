defmodule Bonfire.UI.Social.InstanceBlocksExportTest do
  @moduledoc "Downloading the instance-wide block lists (`/settings/export/csv/<type>?scope=instance_wide`) needs the access of the instance blocks export tab (`Bonfire.UI.Social.InstanceExportLive`), not only being signed in. See `team-docs/plans/settings-bug-batch-1.md` (S1)."
  use Bonfire.UI.Social.ConnCase, async: false
  @moduletag :ui

  alias Bonfire.Boundaries.Blocks

  setup do
    admin_account = fake_account!()
    admin = fake_admin!(admin_account)
    silenced = fake_user!(fake_account!())

    assert {:ok, _} = Blocks.block(silenced, :silence, current_user: admin, scope: :instance_wide)

    {:ok, admin: admin, admin_account: admin_account, silenced: silenced}
  end

  defp download(user, account, type) do
    conn(user: user, account: account)
    |> get("/settings/export/csv/#{type}?scope=instance_wide")
  end

  # refused before anything is sent, as other controllers' tests see a `Bonfire.Fail`
  test "a plain user doesn't get the instance's silenced list" do
    account = fake_account!()
    user = fake_user!(account)

    assert_raise Bonfire.Fail, fn -> download(user, account, "silenced") end
  end

  # a list param is not the binary `check_instance_wide!` matches, so the reader must not take it as instance-wide either
  test "a plain user doesn't get it through `scope[]=instance_wide`", %{silenced: silenced} do
    account = fake_account!()
    user = fake_user!(account)

    conn =
      conn(user: user, account: account)
      |> get("/settings/export/csv/silenced?scope[]=instance_wide")

    refute conn.resp_body =~ silenced.character.username
  end

  test "an admin gets it", %{admin: admin, admin_account: admin_account, silenced: silenced} do
    conn = download(admin, admin_account, "silenced")

    assert conn.status == 200
    assert conn.resp_body =~ silenced.character.username
  end

  # the tab's `read:` verb; follows the frame's decision on read vs edit
  test "a mediator, who may look at the instance block lists, gets it", %{silenced: silenced} do
    account = fake_account!()
    mediator = Bonfire.Me.Fake.instance_role!(fake_user!(account), :mediate)
    conn = download(mediator, account, "silenced")

    assert conn.status == 200
    assert conn.resp_body =~ silenced.character.username
  end
end
