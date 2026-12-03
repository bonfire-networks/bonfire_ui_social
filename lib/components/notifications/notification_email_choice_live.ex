defmodule Bonfire.UI.Social.NotificationEmailChoiceLive do
  @moduledoc """
  When one kind of notification is emailed, as a chip opening a menu: Instant (stored `true`), Digest (no setting: whatever applies without a choice, which `Bonfire.Notify.Preferences.email_timing/2` reads as the digest) or Off (stored `false`).

  Saves as `Bonfire.UI.Common.SettingsToggleThroupleLive` did in the same cell: Instant and Off through `Bonfire.Common.Settings:set` with the key's input name, Digest by deleting the key, so choosing it again stores nothing rather than a blank that would count as a choice. Quietly, since a grid of choices that each flashed "Settings saved" would bury the page.
  """
  use Bonfire.UI.Common.Web, :stateless_component

  prop id, :string, required: true

  @doc "The settings key, `Bonfire.UI.Social.NotificationPreferencesLive.email_key/1`"
  prop keys, :any, default: []

  prop scope, :any, default: nil

  @doc "The kind's name, for the menu's accessible label"
  prop label, :string, default: nil

  @doc "How often the digest goes out (`[:notifications, :email_digest]`), so Digest can say it is paused while that is `:never`"
  prop digest, :any, default: nil

  prop current_value, :any, default: :load_from_settings
  prop input, :string, default: nil

  def render(assigns) do
    assigns
    |> Bonfire.Common.Settings.LiveHandler.maybe_assign_input_value_from_keys()
    |> then(fn assigns ->
      assigns
      |> assign(:choice, choice(assigns[:current_value]))
      |> assign(:paused?, paused?(assigns[:digest]))
      # as `SettingsToggleThroupleLive.maybe_assign_phx_values/1` names them: the input name as one flat key, which the settings handler unflattens
      |> assign(:phx_instant, %{"phx-value-#{assigns[:input]}" => "true"})
      |> assign(:phx_off, %{"phx-value-#{assigns[:input]}" => "false"})
    end)
    |> render_sface()
  end

  @doc "The stored value as a choice: `true` Instant, `false` Off, anything else (unset) Digest"
  def choice(value) when value in [true, "true"], do: :instant
  def choice(value) when value in [false, "false"], do: :off
  def choice(_), do: :digest

  @doc "Whether the digest is not going out at all, so a kind left to it is not emailed"
  def paused?(digest), do: digest in [nil, :never, "never"]

  @doc "What the chip says for a choice"
  def choice_label(:instant), do: l("Instant")
  def choice_label(:off), do: l("Off")
  def choice_label(:digest), do: l("Digest")
end
