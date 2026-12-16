defmodule Bonfire.UI.Social.InstanceExportLive do
  use Bonfire.UI.Common.Web, :stateless_component

  Bonfire.Common.Settings.declare_settings_category(:privacy_instance_blocks_export,
    name: l("Export block lists"),
    parent: :privacy_safety,
    link: "/settings/instance/blocks_export",
    scopes: [:instance],
    order: 8,
    access: [edit: :block, read: :mediate]
  )

  Settings.declare_instance_tab(:blocks_export, access: [edit: :block, read: :mediate])

  prop selected_tab, :any
  prop scope, :atom, default: :instance_wide
end
