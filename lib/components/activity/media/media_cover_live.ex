defmodule Bonfire.UI.Social.Activity.MediaCoverLive do
  @moduledoc """
  Keeps media closed until the viewer opens it, where no content warning (`Bonfire.UI.Social.Activity.CWLive`) does: the "Hide media" setting, a flagged post, a sensitive poll.

  The media is hidden, not drawn under the cover, so the keyboard and screen readers don't reach it either.
  """
  use Bonfire.UI.Common.Web, :stateless_component

  @doc "DOM id, unique per media item on the page"
  prop id, :string, required: true

  prop covered, :boolean, default: false

  @doc "Says why the media is closed"
  prop label, :string, default: nil

  @doc "Places the Hide button: over the media, unless that would cover its controls"
  prop hide_class, :css_class,
    default: "absolute top-3 left-3 z-50 bg-black/60 text-white border-none"

  slot default

  @doc "Swaps the cover and the media, and focuses the button that undoes it, since the one pressed is gone (`JS.focus` loses to the browser moving the focus first)."
  def js_swap(id, focus) do
    js_toggle(to: "##{id}_cover") <>
      "; " <>
      js_toggle(to: "##{id}_media") <>
      "; " <>
      js_stop_media("##{id}_media") <>
      "; requestAnimationFrame(() => document.getElementById('#{id}_#{focus}').focus())"
  end

  @doc """
  Stops what plays inside `selector`, since hidden media would keep sounding.

  An iframe can't be paused, so a fresh copy replaces it (setting its `src` again would add to the browser's history). GIFs shown as videos keep looping: they're silent, with no controls to restart them.
  """
  def js_stop_media(selector) do
    "document.querySelectorAll('#{selector}').forEach(el => { el.querySelectorAll('video:not(.gif-as-mp4), audio').forEach(m => m.pause()); el.querySelectorAll('iframe').forEach(f => f.replaceWith(f.cloneNode())) })"
  end
end
