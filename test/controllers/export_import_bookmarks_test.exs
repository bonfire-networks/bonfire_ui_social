defmodule Bonfire.UI.Social.ExportImportBookmarksTest do
  # async: false — see export_test.exs: export preloads race under the concurrent ui battery
  use Bonfire.UI.Social.ConnCase, async: false

  alias Bonfire.Common.URIs
  alias Bonfire.Common.Import

  setup do
    account = fake_account!()
    me = fake_user!(account)

    conn = conn(user: me, account: account)

    {:ok, conn: conn, account: account, user: me}
  end

  test "export and then import bookmarks with valid CSV data works", %{user: user, conn: conn} do
    # Create users and posts to bookmark
    other_user1 = fake_user!("OtherUser1")
    other_user2 = fake_user!("OtherUser2")

    assert {:ok, post1} =
             Bonfire.Posts.publish(
               current_user: other_user1,
               boundary: "public",
               post_attrs: %{post_content: %{html_body: "Bookmarkable post 1"}}
             )

    assert {:ok, post2} =
             Bonfire.Posts.publish(
               current_user: other_user2,
               boundary: "public",
               post_attrs: %{post_content: %{html_body: "Bookmarkable post 2"}}
             )

    # Create initial bookmarks
    assert {:ok, _bookmark1} = Bonfire.Social.Bookmarks.bookmark(user, post1)
    assert {:ok, _bookmark2} = Bonfire.Social.Bookmarks.bookmark(user, post2)

    # Verify bookmarks exist
    assert Bonfire.Social.Bookmarks.bookmarked?(user, post1)
    assert Bonfire.Social.Bookmarks.bookmarked?(user, post2)

    # Test export via controller
    Logger.metadata(action: info("export bookmarks via controller"))

    conn =
      conn
      |> assign(:current_user, user)
      |> get("/settings/export/csv/bookmarks")

    assert conn.status == 200
    assert get_resp_header(conn, "content-type") == ["text/csv; charset=utf-8"]

    # Verify exported CSV contains the expected URLs
    exported_content = conn.resp_body
    assert String.contains?(exported_content, URIs.canonical_url(post1, preload_if_needed: true))
    assert String.contains?(exported_content, URIs.canonical_url(post2, preload_if_needed: true))

    # Write exported CSV to file
    csv_path = "/tmp/test_exported_bookmarks.csv"
    File.write!(csv_path, conn.resp_body)

    # Create a new user to test import
    import_user = fake_user!("ImportUser")

    # Verify new user has no bookmarks initially
    refute Bonfire.Social.Bookmarks.bookmarked?(import_user, post1)
    refute Bonfire.Social.Bookmarks.bookmarked?(import_user, post2)

    Logger.metadata(action: info("import exported CSV"))

    # Import the exported CSV
    assert %{ok: 2} = Import.import_from_csv_file(:bookmarks, import_user.id, csv_path)

    assert %{success: 2} = Oban.drain_queue(queue: :import)

    # Verify bookmarks were imported correctly
    assert Bonfire.Social.Bookmarks.bookmarked?(import_user, post1)
    assert Bonfire.Social.Bookmarks.bookmarked?(import_user, post2)

    File.rm(csv_path)
  end

  test "import bookmarks handles invalid CSV data gracefully", %{user: user} do
    # Create invalid CSV file
    csv_path = "/tmp/test_invalid_bookmarks.csv"
    invalid_content = "invalid_url\nnot_a_url_at_all\n"
    File.write!(csv_path, invalid_content)

    Logger.metadata(action: info("import invalid CSV"))

    # Import should handle errors gracefully
    Import.import_from_csv_file(:bookmarks, user.id, csv_path)

    # not web addresses, so they are not found, which cancels the job
    assert %{cancelled: 2} = Oban.drain_queue(queue: :import)

    File.rm(csv_path)
  end

  test "import bookmarks with mixed valid/invalid CSV data", %{user: user} do
    # Create user and post to bookmark
    other_user = fake_user!("OtherUser")

    assert {:ok, post} =
             Bonfire.Posts.publish(
               current_user: other_user,
               boundary: "public",
               post_attrs: %{post_content: %{html_body: "Valid bookmarkable post"}}
             )

    # Create CSV with mixed valid and invalid data
    csv_path = "/tmp/test_mixed_bookmarks.csv"

    mixed_content = """
    #{URIs.canonical_url(post, preload_if_needed: true)}
    invalid_url
    not_a_url
    """

    File.write!(csv_path, mixed_content)

    Logger.metadata(action: info("import mixed CSV"))

    # Verify no bookmarks exist initially
    refute Bonfire.Social.Bookmarks.bookmarked?(user, post)

    # Import should handle partial success
    Import.import_from_csv_file(:bookmarks, user.id, csv_path)

    assert %{success: 1, cancelled: 2} = Oban.drain_queue(queue: :import)

    # Valid entry should be imported
    assert Bonfire.Social.Bookmarks.bookmarked?(user, post)

    File.rm(csv_path)
  end
end
