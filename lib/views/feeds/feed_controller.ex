# SPDX-License-Identifier: AGPL-3.0-only
defmodule Bonfire.UI.Social.FeedController do
  use Bonfire.UI.Common.Web, :controller

  alias Bonfire.Social.Feeds
  alias Bonfire.Social.FeedLoader
  alias Bonfire.UI.Social.FeedView
  alias Bonfire.Common.Config

  # the feed's events as a calendar to subscribe to, made by `bonfire_gatherings`, so a 404 when that is missing or disabled. The viewer is the user the route's plug loaded, none for a guest
  def feed(conn, %{"feed_name" => feed_name, "format" => "ics"} = params) do
    opts =
      build_feed_opts(params)
      |> Keyword.put(:current_user, current_user(conn))

    with calendar_feed when not is_nil(calendar_feed) <-
           maybe_module(Bonfire.Gatherings.CalendarFeed),
         {:ok, _preset} <- Feeds.feed_preset_if_permitted(feed_name, opts),
         {:ok, ics} <-
           calendar_feed.feed(
             feed_name,
             param_filters(feed_name, opts),
             opts
             |> Enums.maybe_put(:category, params["category"])
             |> Enums.maybe_put(:tag, params["tag"])
           ) do
      conn
      |> put_resp_content_type("text/calendar")
      |> send_resp(200, ics)
    else
      e ->
        debug(e, "no such calendar feed, or feed not permitted")
        raise Bonfire.Fail, :not_found
    end
  end

  # Generic feed handler
  def feed(conn, %{"feed_name" => feed_name} = params) do
    format = params["format"] || get_format(conn)

    with {:ok, feed_data} <- fetch_feed_data(feed_name, params, conn) do
      render_feed(conn, format, feed_data)
    else
      e ->
        debug(e, "no such feed, or feed not permitted")
        # renders a 404 via Bonfire.Fail's Plug.Exception 
        raise Bonfire.Fail, :not_found
    end
  end

  def feed(conn, params) do
    feed(conn, params |> Map.put("feed_name", "local"))
  end

  # Private helper functions
  defp fetch_feed_data(feed_name, params, conn) do
    # Build context based on available params; the viewer is the user the route's plug loaded (from a feed token or the session), none for a guest
    opts =
      build_feed_opts(params)
      |> Keyword.put(:current_user, current_user(conn))

    # |> debug("oopts")

    # the preset is looked up here only for the permission check and its `assigns`: `FeedLoader` looks it up again by name and merges its filters itself. Merging them in here handed it a `%FeedFilters{}`, which it takes as already prepared, so the URL's `by:` never became a subject filter and every feed showed everything
    with {:ok, preset} <- Feeds.feed_preset_if_permitted(feed_name, opts),
         %{edges: activities, page_info: page_info} <-
           load_feed(feed_name, opts) do
      # the atom/rss views call `URIs.canonical_url/1` on the object and author, which needs
      # :peered (locality) and :shared_user (org vs person actor URL) — batch-preload here
      # (one query per assoc per page) rather than lazily per entry
      author_assocs = [:shared_user, character: [:peered]]

      # `prune: true` because a subject is not always a person: a group's feed carries the group's own boosts of what was posted in it, and a group has no `:shared_user`
      activities =
        repo().maybe_preload(
          activities,
          [
            activity: [
              subject: author_assocs,
              object: [:peered, created: [creator: author_assocs]]
            ]
          ],
          prune: true
        )

      feed_data =
        %{
          activities: activities,
          feed_name: feed_name,
          page_info: page_info,
          tag: opts[:tags],
          subject_user: opts[:subject_user],
          # the feed's title and description in a feed reader
          name: preset[:name],
          description: preset[:description]
        }
        |> Enum.into(preset[:assigns] || %{})

      {:ok, feed_data}
    end

    # |> debug("result")
  end

  # an `after` cursor from the URL can be made under another sort, or be garbage from a crawler, and Paginator raises `ArgumentError` on both: that is the client's bad input, so a 400 rather than a 500. Only with a cursor, so any other `ArgumentError` still surfaces
  defp load_feed(feed_name, opts) do
    if cursor = opts[:after] do
      try do
        FeedLoader.feed(feed_name, param_filters(feed_name, opts), opts)
      rescue
        e in ArgumentError ->
          warn(
            cursor,
            "could not paginate the feed with this `after` cursor: #{Exception.message(e)}"
          )

          raise Bonfire.Fail, :bad_request
      end
    else
      FeedLoader.feed(feed_name, param_filters(feed_name, opts), opts)
    end
  end

  defp build_feed_opts(params) do
    [
      limit: 20,
      preload_context: :all
    ]
    |> maybe_add_pagination(params)
    |> maybe_add_sort(params)
    |> maybe_add_user_context(params)
    |> maybe_add_tag_context(params)
  end

  # only what a URL is meant to filter by, rather than every request param ("param", "format", "feed_name"...) passed through as a filter. The tag and cursor go in `opts` instead
  defp param_filters(feed_name, opts) do
    %{}
    |> Map.merge(display_filters(feed_name, opts))
    # never applied: `:object_type` is not a `FeedFilters` field (`:object_types` is), so it was dropped. Setting `object_types` instead would start limiting these feeds to posts, which is a change to decide on rather than a fix
    # |> Map.put(:object_type, Bonfire.Data.Social.Post)
    |> maybe_add_by_filter(opts)
    # the sort the UI's feed links carry along with `after` (see `feed_path/3`), since the cursor only fits the sort it was made under. `FeedFilters` casts and checks the values
    |> Enums.maybe_put(:sort_by, opts[:sort_by])
    |> Enums.maybe_put(:sort_order, opts[:sort_order])
  end

  # the reader's display switches that change what the notifications feed holds (eg. grouping), from the same function the page asks, so a subscribed feed matches the page. The URL's own filters are merged after, so they win
  defp display_filters(feed_name, opts) do
    if to_string(feed_name) == "notifications" and not is_nil(opts[:current_user]) do
      {filters, _assigns} =
        Bonfire.UI.Social.NotificationPreferencesLive.display_overrides(opts)

      filters
    else
      %{}
    end
  end

  # any character, not only users, since a group page offers this feed too, and a username that resolved to nothing left the feed unscoped. Not boundary-checked, matching the `Users.by_username/1` it replaces: the feed itself is served to anyone, and it is `FeedLoader` that keeps each post to those allowed to read it
  defp maybe_add_user_context(opts, %{"param" => username}) do
    case Bonfire.Common.Needles.get(username, skip_boundary_check: true) do
      {:ok, character} ->
        # what the feed's author header needs for its URL, the same as each entry's author below (`Users.by_username/1` used to load it). `prune: true` because a group has no `:shared_user`
        Keyword.put(
          opts,
          :subject_user,
          repo().maybe_preload(character, [:shared_user, character: [:peered]], prune: true)
        )

      _ ->
        opts
    end
  end

  defp maybe_add_user_context(feed_data, _), do: feed_data

  defp maybe_add_by_filter(filters, opts), do: Enums.maybe_put(filters, :by, opts[:subject_user])

  defp maybe_add_tag_context(opts, %{"tag" => tag}) do
    Keyword.put(opts, :tags, tag)
  end

  defp maybe_add_tag_context(feed_data, _), do: feed_data

  defp maybe_add_pagination(opts, %{"after" => cursor}) when is_binary(cursor) do
    Keyword.put(opts, :after, cursor)
  end

  defp maybe_add_pagination(opts, _), do: opts

  defp maybe_add_sort(opts, params) do
    opts
    |> Enums.maybe_put(:sort_by, params["sort_by"])
    |> Enums.maybe_put(:sort_order, params["sort_order"])
  end

  defp render_feed(conn, format, assigns) do
    format = normalize_format(format)
    # |> debug("fformat")
    template = "feed_view." <> format

    conn
    |> put_resp_content_type("application/#{format}+xml")
    |> put_view(FeedView)
    |> render(
      template,
      Enum.into(assigns, %{
        format: format,
        feed_config: Config.get([:feeds], %{}),
        view_module: FeedView
      })
    )
  end

  defp normalize_format(format) when format in ["atom", :atom], do: "atom"
  defp normalize_format(format) when format in ["rss", :rss], do: "rss"
  defp normalize_format(format) when format in ["ics", :ics], do: "ics"
  defp normalize_format(_), do: "atom"

  @doc "Feed redirect for other views who may want to redirect to the right feed format"
  def feed_redirect(conn_or_socket, format \\ "atom", feed_name \\ nil, params) do
    redirect_to(conn_or_socket, feed_path(format, feed_name, params))
  end

  @doc """
  The path of a feed in a format (`"atom"`, `"rss"` or `"ics"`; anything else is Atom), with the other `params` as its query.

  With a `current_user` in `opts`, the query also carries a `token` that signs that user in on this feed's URL (`Bonfire.Me.Auth.URIAuthToken`, for the feed's name and its `param` or `username`), as feed readers and calendar apps send no cookie, so the URL gives them what the user may read. Without one, or when `bonfire_me` is not available, the URL is the guest's.

  Limitations: a URL with a token is a credential, so it is for the user alone to keep (`URIAuthToken.rotate/2` ends it). Cost: one HMAC signature per call with a user, no query. For the same feed in several formats, use `feed_paths/4`, which signs once.
  """
  def feed_path(format \\ "atom", feed_name \\ nil, params, opts \\ []) do
    [path] = feed_paths([format], feed_name, params, opts)
    path
  end

  @doc "The paths of one feed in several formats, in the order given, as `feed_path/4` builds each: with a `current_user` in `opts`, they all carry the same token, so the viewer sees one credential, not one per format. Cost: one HMAC signature with a user, whatever the number of formats, no query."
  def feed_paths(formats, feed_name, params, opts) do
    # || params["tag"]
    param =
      params["param"] ||
        params["username"]

    # Optionally add query string for extra params
    query =
      params
      # , "tag"
      |> Map.drop(["feed_name", "param", "username"])
      |> Enums.maybe_put("token", feed_token(current_user(opts), feed_name, param))
      |> URI.encode_query()

    for format <- formats do
      format = normalize_format(format)

      path =
        if param do
          "/feed/#{feed_name || "local"}/#{param}/feed.#{format}"
        else
          "/feed/#{feed_name || "local"}/feed.#{format}"
        end

      if query == "" do
        path
      else
        path <> "?" <> query
      end
    end
  end

  # the name and scope are those the route's plug reads: the feed's name (`local` for a route with none) and its `:param`
  defp feed_token(nil, _feed_name, _param), do: nil

  defp feed_token(user, feed_name, param),
    do:
      maybe_apply(Bonfire.Me.Auth.URIAuthToken, :sign, [user, feed_name || "local", param],
        fallback_return: nil
      )
end
