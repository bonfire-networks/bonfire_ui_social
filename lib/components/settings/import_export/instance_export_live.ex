defmodule Bonfire.UI.Social.InstanceExportLive do
  use Bonfire.UI.Common.Web, :stateless_component

  Settings.declare_instance_tab(:blocks_export, access: [edit: :block, read: :mediate])

  prop selected_tab, :any
  prop scope, :atom, default: :instance_wide
end
