defmodule Bonfire.UI.Social.Activity.MediaLive do
  use Bonfire.UI.Common.Web, :stateless_component

  # a row of the Safety page; read in `media_live.sface`
  Bonfire.Common.Settings.declare_key([Bonfire.UI.Social.Activity.MediaLive, :hide],
    category: :safety_wellbeing,
    order: 2,
    name: l("Hide media"),
    description: l("Cover all media in feeds and discussions (and click to reveal)"),
    scopes: [:user, :instance],
    type: :boolean,
    default: false
  )

  alias Bonfire.Files

  prop media, :any, default: nil
  prop label, :string, default: nil

  prop showing_within, :atom, default: nil
  prop viewing_main_object, :boolean, default: false
  prop activity_inception, :boolean, default: false
  prop parent_id, :any, default: nil

  # the media is the activity's object rather than an attachment, so also show its title and body above it (not only in the modal)
  prop media_text_up_font?, :boolean, default: false

  prop cw, :any, default: nil

  # the content warning's Show opens this media, so `cw` adds no cover ("Hide media" and flags still do)
  prop behind_warning, :boolean, default: false

  prop muted, :boolean, default: false
  prop autoplay, :any, default: nil

  prop css_borders, :css_class, default: "border border-hair border-divider rounded-box"
  prop small_icon, :boolean, default: false
  prop disable_lazy, :boolean, default: false

  # show the alt button on an image even when it has no alt text, marked as missing it (eg. for its author to notice)
  prop mark_missing_alt, :boolean, default: false

  # media keeps its own `creator` rather than the `created` mixin, so the feed's `:with_creator` preload doesn't reach it
  def preloads(),
    do: [
      creator: [character: [:peered], profile: :icon]
    ]

  # TODO: move all these to config (and move to Bonfire.Files)
  @image_types ["image", "photo"]
  @image_formats ["jpg", "jpeg", "png", "gif", "webp", "svg", "apng", "ico"]
  @image_exts Enum.map(@image_formats, &".#{&1}")

  @audio_types ["audio", "song"]
  @audio_formats ["m4a", "oga", "ogg", "mp3", "flac", "mpa", "mpeg", "aac", "caf", "wav"]
  @audio_exts Enum.map(@audio_formats, &".#{&1}")

  @video_types ["video"]
  @video_formats ["mp4", "mkv", "ogv", "ogg", "webm", "mov", "mpeg"]
  @video_exts Enum.map(@video_formats, &".#{&1}")

  @multimedia_formats @audio_formats ++ @video_formats
  @multimedia_exts @audio_exts ++ @video_exts
  @multimedia_types @audio_types ++ @video_types ++ ["embed"]

  prop multimedia_exts, :list, default: @multimedia_exts
  prop multimedia_types, :list, default: @multimedia_types

  def render(assigns) do
    # media of another server that is to be stored here and isn't yet shows as a link to its origin, so the viewer's browser doesn't request it (see `Bonfire.Files.RemoteMedia.mark_pending/2`)
    {link_to_origin_list, media} =
      assigns[:media]
      |> the_medias()
      |> Enum.split_with(&Bonfire.Files.RemoteMedia.pending?/1)

    # Split media into categories: images, videos, gifs, audio/embeds, links
    {image_list, video_list, gif_list, audio_embed_list, link_list} =
      media
      |> Enum.reduce({[], [], [], [], []}, fn m,
                                              {image_list, video_list, gif_list, audio_embed_list,
                                               link_list} ->
        cond do
          is_gif?(m.path, m.media_type, m) ->
            {image_list, video_list, [m | gif_list], audio_embed_list, link_list}

          String.starts_with?(m.media_type || "", @image_types) or
              Files.has_extension?(m.path || "", @image_exts) ->
            {[m | image_list], video_list, gif_list, audio_embed_list, link_list}

          # Embeds (YouTube, Vimeo, PeerTube, etc.) - check BEFORE video files since embeds
          # may have video/* media_type but should render with 16:9 aspect ratio
          has_embed_player?(m) or Bonfire.Files.Media.embed_type?(m) ->
            {image_list, video_list, gif_list, [m | audio_embed_list], link_list}

          # Direct video files + HLS streams go to video_list (for carousel with images)
          is_video?(m.path, m.media_type) ->
            {image_list, [m | video_list], gif_list, audio_embed_list, link_list}

          # Audio files
          String.starts_with?(m.media_type || "", @audio_types) or
              Files.has_extension?(m.path || "", @audio_exts) ->
            {image_list, video_list, gif_list, [m | audio_embed_list], link_list}

          true ->
            {image_list, video_list, gif_list, audio_embed_list, [m | link_list]}
        end
      end)

    # Combine images, videos, and GIFs into visual_list for the carousel
    visual_list = Enum.reverse(image_list) ++ Enum.reverse(video_list) ++ Enum.reverse(gif_list)

    # Keep multimedia_list for backwards compatibility (audio + embeds)
    multimedia_list = audio_embed_list

    multimedia_count = Enum.count(multimedia_list)
    image_count = Enum.count(image_list)
    video_count = Enum.count(video_list)
    gif_count = Enum.count(gif_list)
    visual_count = Enum.count(visual_list)
    link_count = Enum.count(link_list)
    visible_link_count = visible_link_count(link_count, assigns[:showing_within])
    visible_link_list = Enum.take(link_list, visible_link_count)
    link_preview_count = Enum.count(visible_link_list, &is_binary(preview_img(&1)))

    case assigns[:parent_id] do
      nil ->
        nil

      id ->
        Bonfire.Common.Cache.put("num_media:#{id}", %{
          multimedia_count: multimedia_count,
          image_count: image_count,
          video_count: video_count,
          gif_count: gif_count,
          visual_count: visual_count,
          link_count: link_count,
          visible_link_count: visible_link_count,
          link_preview_count: link_preview_count,
          no_cover_links?: link_count > 1 and !assigns[:small_icon],
          small_icon_links?: assigns[:small_icon] || link_count > 1
        })
    end

    # Determine autoplay value based on prop and settings
    autoplay =
      case assigns[:autoplay] do
        nil ->
          case assigns[:viewing_main_object] &&
                 Settings.declare_and_get(
                   [
                     category: :appearance_media,
                     order: 1,
                     name: l("Autoplay media attachments"),
                     description: l("Choose when to autoplay video or audio attachments"),
                     scopes: [:user, :instance],
                     type: {:enum, [true, false]},
                     # `nil` is not a stored value: picking it removes the scope's own choice
                     labels: %{
                       true => l("When viewing a post directly"),
                       nil => l("Only when clicking on a post in a feed"),
                       false => l("Never")
                     }
                   ],
                   [Bonfire.UI.Social.Activity.MediaLive, :autoplay],
                   nil,
                   assigns[:__context__]
                 ) do
            true -> true
            _ -> false
          end

        other ->
          other
      end

    cw = assigns[:cw]
    sensitive? = (!!cw and !assigns[:behind_warning]) or assigns[:showing_within] == :flags

    covered? =
      sensitive? or
        !!Settings.get(
          [Bonfire.UI.Social.Activity.MediaLive, :hide],
          false,
          assigns[:__context__]
        )

    _assigns =
      assigns
      # closed media must not be heard
      |> assign(:autoplay, !cw && !covered? && autoplay)
      |> assign(:covered?, covered?)
      |> assign(
        :cover_label,
        if(sensitive?, do: l("Sensitive content"), else: l("Media Hidden"))
      )
      |> assign(:media, media)
      |> assign(:visual_list, visual_list)
      |> assign(:visual_count, visual_count)
      |> assign(:image_list, image_list)
      |> assign(:video_list, video_list)
      |> assign(:gif_list, gif_list)
      |> assign(:multimedia_exts, @multimedia_exts)
      |> assign(:multimedia_types, @multimedia_types)
      |> assign(:multimedia_list, multimedia_list)
      |> assign(:link_list, link_list)
      |> assign(:link_to_origin_list, link_to_origin_list)
      |> assign(:multimedia_count, multimedia_count)
      |> assign(:image_count, image_count)
      |> assign(:video_count, video_count)
      |> assign(:gif_count, gif_count)
      |> assign(:link_count, link_count)
      |> render_sface()
  end

  defp visible_link_count(link_count, showing_within) when showing_within in [:feed, :profile],
    do: min(link_count, 1)

  defp visible_link_count(link_count, _showing_within), do: link_count

  def the_medias(medias) when is_list(medias) do
    medias
    |> Enum.flat_map(&the_medias/1)
  end

  def the_medias(%{media: %{id: _} = media}) do
    the_medias(media)
  end

  def the_medias(%struct{} = media) when struct in [Bonfire.Files.Media] do
    # {e(m, :media_type, nil), media}
    [media]
  end

  def the_medias(media) do
    error(media, "no valid Media assigned")
    []
  end

  @doc """
  How many of these are media files (image, video, audio or a player), rather than links shown as a card.

      iex> count_files([%Bonfire.Files.Media{path: "a.png", media_type: "image/png"}, %Bonfire.Files.Media{path: "https://example.com/page", media_type: "link"}])
      1

      iex> count_files(nil)
      0
  """
  def count_files(medias) do
    medias
    |> List.wrap()
    |> the_medias()
    |> Enum.count(
      &(is_image?(&1.path, &1.media_type) or is_multimedia?(&1.path, &1.media_type) or
          has_embed_player?(&1) or Files.Media.embed_type?(&1))
    )
  end

  def is_image?(url), do: Files.has_extension?(url || "", @image_exts)

  def is_image?(url, media_type),
    do: is_image?(url) or String.starts_with?(media_type || "", @image_types)

  def is_multimedia?(url), do: Files.has_extension?(url || "", @multimedia_exts)

  def is_multimedia?(url, media_type),
    do: is_multimedia?(url) or String.starts_with?(media_type || "", @multimedia_types)

  def is_supported_multimedia_format?(url, media_type) do
    is_multimedia?(url, media_type) and String.ends_with?(media_type || "", @multimedia_formats)
  end

  def is_playable_multimedia_format?(url, media_type, oembed \\ nil) do
    # Handle embedded content (YouTube, Vimeo, etc.) + video or audio formats that can be played in the browser
    is_embeddable?(media_type, oembed) || is_supported_multimedia_format?(url, media_type)
  end

  def is_embeddable?(media_type, oembed \\ nil) do
    e(oembed, "html", nil) || e(oembed, "url", nil) ||
      String.starts_with?(media_type || "", "embed") ||
      Bonfire.Files.Media.embed_type?(media_type)
  end

  @doc """
  Checks if a media item is a video page link (rather than a raw video file),
  based on oEmbed/OG metadata or a federated PeerTube video object.
  """
  # a `rich` oEmbed with an iframe (SoundCloud, Spotify, Bandcamp…: oEmbed has no `audio` type, but it's taken too) plays in place as a `video` one does, from our own iframe of its `src`
  def has_embed_player?(%{metadata: metadata} = media) when is_map(metadata) do
    (e(metadata, "oembed", "type", nil) in ["video", "rich", "audio"] and
       Bonfire.Files.Media.embed_iframe?(metadata)) or
      Bonfire.Files.Media.og_video_player?(metadata) or
      is_binary(peertube_embed_url(media))
  end

  def has_embed_player?(_), do: false

  @doc "The `src` of a link's oEmbed player iframe, or nil when its oEmbed gives no player (see `Bonfire.Files.Media.embed_iframe?/1`)."
  def oembed_player_url(%{metadata: metadata}) when is_map(metadata) do
    if Bonfire.Files.Media.embed_iframe?(metadata),
      do: extract_oembed_url(e(metadata, "oembed", "html", nil))
  end

  def oembed_player_url(_), do: nil

  @doc """
  Returns the PeerTube embed-player URL for a federated PeerTube video, or nil.

  Detected from the ActivityPub object stored in `metadata.json_ld`: a `Video`
  whose canonical id matches PeerTube's `/videos/watch/<id>` or `/w/<id>`
  routes. The origin instance serves its own player at `/videos/embed/<id>`,
  which we embed (like Mastodon does) so viewers get the full upstream player
  (quality selection, captions, chapters, P2P) instead of our generic one.
  """
  def peertube_embed_url(%{metadata: metadata}) when is_map(metadata) do
    json_ld = e(metadata, "json_ld", nil)

    with "Video" <- e(json_ld, "type", nil),
         page_url when is_binary(page_url) <- e(json_ld, "id", nil),
         %URI{host: host, path: path} = uri when is_binary(host) and is_binary(path) <-
           URI.parse(page_url),
         [_, video_id] <- Regex.run(~r{^/(?:videos/watch|w)/([\w-]+)/?$}, path) do
      URI.to_string(%{uri | path: "/videos/embed/#{video_id}", query: nil, fragment: nil})
    else
      _ -> nil
    end
  end

  def peertube_embed_url(_), do: nil

  @doc """
  Extract the embed URL from oEmbed HTML iframe src attribute.
  Returns nil if no iframe or src attribute is found.

  The `src` of the iframe in an oEmbed's `html`, if it's an https URL: what we put in our own iframe, never the provider's HTML (which may hold scripts, or a `javascript:` URL).
  """
  def extract_oembed_url(nil), do: nil

  def extract_oembed_url(html) when is_binary(html) do
    with [_, url] <- Regex.run(~r/<iframe\b[^>]*\bsrc=["']([^"']+)["']/i, html),
         %URI{scheme: "https"} <- URI.parse(url) do
      url
    else
      _ -> nil
    end
  end

  def is_video?(url), do: Files.has_extension?(url || "", @video_exts)

  def is_video?(url, media_type),
    do:
      not Bonfire.Files.Media.embed_type?(media_type) and
        (is_video?(url) or String.starts_with?(media_type || "", @video_types) or
           is_hls?(url, media_type))

  @doc "Whether the URL/media_type is an HLS stream (m3u8), which needs an HLS-capable player."
  def is_hls?(url, media_type) do
    String.ends_with?(String.downcase(url || ""), ".m3u8") or
      String.downcase(media_type || "") in [
        "application/x-mpegurl",
        "application/vnd.apple.mpegurl"
      ]
  end

  def is_supported_video_format?(url, media_type),
    do: is_video?(url, media_type) and String.ends_with?(media_type || "", @video_formats)

  def is_audio?(url), do: Files.has_extension?(url, @audio_exts)

  def is_audio?(url, media_type),
    do:
      not Bonfire.Files.Media.embed_type?(media_type) and
        (is_audio?(url) or String.starts_with?(media_type || "", @audio_types))

  def is_supported_audio_format?(url, media_type),
    do: is_audio?(url, media_type) and String.ends_with?(media_type || "", @audio_formats)

  def is_gif?(url), do: Files.has_extension?(url || "", [".gif"])

  def is_gif?(url, media_type),
    do: is_gif?(url) or String.starts_with?(media_type || "", "image/gif")

  def is_gif?(url, media_type, media) do
    # Basic file extension/type check first
    basic_gif_check = is_gif?(url, media_type)

    if basic_gif_check do
      true
    else
      # Simple converted GIF detection
      is_likely_converted_gif?(url, media_type, media)
    end
  end

  @doc """
  Detects videos that were likely originally GIFs but converted to MP4.
  Uses common conversion rules: GIFs up to 1MP (1280x720) are typically converted to soundless MP4s.
  """
  def is_converted_gif?(url, media_type, media) do
    is_likely_converted_gif?(url, media_type, media)
  end

  defp is_likely_converted_gif?(url, media_type, media) do
    # Only treat a video as a (converted) GIF when it is *explicitly* marked as one
    String.starts_with?(media_type || "", "video/") and
      not Bonfire.Files.Media.embed_type?(media_type) and gif_explicitly_mentioned?(media, url)
  end

  # Check if GIF is explicitly mentioned in metadata or filename
  defp gif_explicitly_mentioned?(media, url) do
    gif_in_metadata?(media) or gif_in_filename?(url)
  end

  # Check if metadata contains GIF-related information
  defp gif_in_metadata?(media) do
    metadata = media.metadata || %{}
    label = get_in(metadata, ["label"]) || ""
    description = get_in(metadata, ["description"]) || ""

    # Check various metadata fields for GIF indicators
    String.contains?(String.downcase(label), "gif") or
      String.contains?(String.downcase(description), "gif") or
      get_in(metadata, ["original_type"]) == "image/gif" or
      get_in(metadata, ["converted_from"]) == "gif"
  end

  # Check if filename suggests it was originally a GIF
  defp gif_in_filename?(url) when is_binary(url) do
    # Extract filename from URL
    filename = Path.basename(url)

    # Check for explicit GIF indicators in filename
    String.contains?(String.downcase(filename), "gif")
  end

  defp gif_in_filename?(_), do: false

  def provider(%{} = media) do
    (e(media.metadata, "facebook", "site_name", nil) ||
       e(media.metadata, "oembed", "provider_url", nil))
    |> unwrap()
  end

  def author(%{} = media) do
    (fediverse_creator(media) ||
       e(media, :metadata, "oembed", "author_name", nil) ||
       e(media, :metadata, "twitter", "creator", nil) ||
       e(media, :metadata, "other", "author", nil))
    |> unwrap()
  end

  def fediverse_creator_names(media, article_url \\ nil)

  def fediverse_creator_names(%{} = media, article_url) do
    media
    |> fediverse_creators()
    # TODO: fetch these once when link metadata is fetched rather than checking every time
    |> Enum.map(&fetch_creator_profile(&1, article_url))
    |> Enum.filter(&(&1 != nil))
  end

  def fediverse_creator_names(_, _), do: []

  defp fediverse_creators(%{} = media) do
    # Handle multiple fediverse:creator tags
    creators = fediverse_creator(media)

    cond do
      is_list(creators) -> creators
      is_binary(creators) -> [creators]
      true -> []
    end
  end

  defp fediverse_creators(_), do: []

  defp fediverse_creator(%{} = media) do
    e(media, :metadata, "twitter", "fediverse:creator", nil) ||
      e(media, :metadata, "other", "fediverse:creator", nil)
  end

  # TODO: move to federation extension
  defp fetch_creator_profile("@" <> normalized_handle, article_url),
    do: fetch_creator_profile(normalized_handle, article_url)

  defp fetch_creator_profile(handle, article_url) when is_binary(handle) do
    case ActivityPub.Actor.get_cached_or_fetch(username: handle) do
      {:ok, actor} ->
        # Check domain verification if article_url is provided
        if article_url && !is_domain_verified?(actor, article_url) do
          nil
        else
          [username, instance] = String.split(handle, "@", parts: 2)

          %{
            username: actor.username,
            display_name: actor.data["name"] || actor.data["preferredUsername"] || username,
            avatar_url: get_in(actor.data, ["icon", "url"]),
            profile_url: actor.data["url"] || "https://#{instance}/@#{username}"
          }
        end

      {:error, _reason} ->
        nil
    end
  end

  defp fetch_creator_profile(_, _), do: nil

  defp is_domain_verified?(actor, article_url) do
    article_domain = URI.parse(article_url).host
    allowed_domains = attribution_domains(actor.data["attributionDomains"])

    cond do
      # If user has configured allowlist, check it
      length(allowed_domains) > 0 ->
        article_domain in allowed_domains

      # Fallback: if no allowlist, only allow same-domain attribution
      true ->
        creator_domain = String.split(actor.username, "@") |> List.last()
        article_domain == creator_domain
    end
  end

  # a remote actor may publish a single domain as a string rather than a list
  defp attribution_domains(domains) when is_list(domains), do: Enum.filter(domains, &is_binary/1)
  defp attribution_domains(domain) when is_binary(domain), do: [domain]
  defp attribution_domains(_), do: []

  def author_url(%{} = media) do
    (e(media, :metadata, "oembed", "author_url", nil) ||
       e(media, :metadata, "twitter", "creator_url", nil))
    |> unwrap()
  end

  def preview_img(%{media: %{id: _} = media}), do: preview_img(media)

  def preview_img(%{} = media) do
    # Only fall back to media_img if we have a proper image media type
    # Never use video URLs as poster images
    preview =
      Files.Media.metadata_image_url(media) ||
        if is_image_media_type?(e(media, :media_type, nil)), do: media_img(media), else: nil

    preview
    |> unwrap()
    |> Files.Media.reject_site_icon(media)
  end

  # Helper to check if media type is actually an image
  defp is_image_media_type?(media_type) do
    String.starts_with?(media_type || "", @image_types)
  end

  def media_img(%{} = media) do
    Media.image_url(media)
    |> unwrap()
  end

  def media_img(_), do: nil

  def unwrap(list) when is_list(list) do
    List.first(list)
    # |> unwrap()
  end

  def unwrap(other) do
    other
    # |> to_string()
  end
end
