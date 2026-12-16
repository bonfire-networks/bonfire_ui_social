defmodule Bonfire.UI.Social.ExportLive do
  use Bonfire.UI.Common.Web, :stateless_component

  Bonfire.Common.Settings.declare_settings_category(:data_export,
    name: l("Export"),
    parent: :your_data,
    link: "/settings/user/export",
    scopes: [:user],
    order: 1
  )

  prop selected_tab, :any
  # prop scope, :atom, default: nil

  @doc "The files a person can download, by group: `{id, title, [{name, format, path}]}`, each path under `/settings/export/`."
  def file_groups do
    [
      {"content", l("Content"),
       [
         {l("Posts"), "CSV", "csv/posts"},
         {l("Messages"), "CSV", "csv/messages"},
         {l("Bookmarks"), "CSV", "csv/bookmarks"},
         {l("Likes"), "CSV", "csv/likes"},
         {l("Boosts"), "CSV", "csv/boosts"},
         {l("My activities"), "JSON", "json/outbox"}
       ]},
      {"people", l("People"),
       [
         {l("Following"), "CSV", "csv/following"},
         {l("Follow requests"), "CSV", "csv/requests"},
         {l("Followers"), "CSV", "csv/followers"},
         {l("Circles"), "CSV", "csv/circles"},
         {l("Silenced"), "CSV", "csv/silenced"},
         {l("Ghosted"), "CSV", "csv/ghosted"}
       ]},
      {"profile", l("Profile"),
       [
         {l("My profile"), "JSON", "json/actor"},
         {l("My public & private keys"), "PEM", "binary/keys/asc"}
       ]}
    ]
  end
end
