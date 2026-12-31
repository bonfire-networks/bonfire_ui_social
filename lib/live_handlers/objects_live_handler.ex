defmodule Bonfire.Social.Objects.LiveHandler do
  use Bonfire.UI.Common.Web, :live_handler
  import Untangle
  alias Bonfire.Social.Objects

  def handle_event("set_name", %{"thread_id" => _id, "name" => name} = params, socket) do
    with {:ok, _} <-
           Objects.set_name(e(params, "thread_id", nil) || e(assigns(socket), :object, nil), name,
             current_user: current_user_required!(socket)
           ) do
      Bonfire.UI.Common.OpenModalLive.close()

      {:noreply,
       socket
       |> assign(thread_title: name)
       |> assign_flash(:info, l("Name updated!"))}
    end
  end

  def handle_event("reset_boundary", %{"boundary" => boundary} = params, socket) do
    thing =
      params["object_id"] || ed(assigns(socket), params["object_assign"] || :object, nil)

    with {:ok, _} <-
           Objects.reset_preset_boundary(
             current_user_required!(socket),
             thing,
             e(assigns(socket), :boundary_preset, nil) ||
               e(params, "previous_boundary_preset", nil),
             to_boundaries: boundary,
             to_circles: params["to"]
           ) do
      {:noreply,
       socket
       |> assign_flash(:info, l("Boundary updated!"))
       |> maybe_redirect_to(
         e(params, "go", nil),
         fallback: current_url(socket)
       )}
    end
  end

  def handle_event("reset_boundary", %{"id" => acl_id} = params, socket) do
    handle_event("reset_boundary", Map.put(params, "boundary", acl_id), socket)
  end

  def handle_event("share", %{"boundary" => boundary} = params, socket) do
    # thin handler: resolve the object from socket assigns, delegate the permission + publish logic
    # to the context (Bonfire.Social.Objects.share/3), keep only the socket flash + redirect here.
    thing = ed(assigns(socket), params["object_assign"] || :object, nil)

    with {:ok, _} <-
           Objects.share(current_user(socket), thing,
             to_boundaries: boundary,
             to_circles: params["to"],
             notify_to_circles: true
           ) do
      {:noreply,
       socket
       |> assign_flash(:info, l("Shared!"))
       |> maybe_redirect_to(e(params, "go", nil), fallback: current_url(socket))}
    end
  end

  def handle_event("share", %{"id" => acl_id} = params, socket) do
    handle_event("share", Map.put(params, "boundary", acl_id), socket)
  end

  def handle_event("quote_accept", %{"id" => request_id} = _params, socket) do
    # debug(socket)

    with {:ok, quote_post} <-
           Bonfire.Social.Quotes.accept(request_id,
             current_user: current_user_required!(socket)
           ) do
      {:noreply,
       socket
       |> assign_flash(:info, l("Quote request accepted!"))
       |> redirect_to(path(quote_post), type: :maybe_external)}
    else
      {:error, e} when is_binary(e) ->
        {:error, e}

      e ->
        error(e, l("There was an error when trying to accept the quote request"))
    end
  end

  def handle_event("quote_reject", %{"id" => request_id} = _params, socket) do
    # debug(socket)

    with {:ok, quote_post} <-
           Bonfire.Social.Quotes.reject(request_id,
             current_user: current_user_required!(socket)
           ) do
      {:noreply,
       socket
       |> assign_flash(:info, l("Quote rejection sent."))
       |> redirect_to(path(quote_post), type: :maybe_external)}
    else
      {:error, e} when is_binary(e) ->
        {:error, e}

      e ->
        error(e, l("There was an error when trying to reject the quote request"))
    end
  end

  def handle_event(
        "quote_remove",
        %{"quoted_id" => quoted_id, "quote_id" => quote_id} = _params,
        socket
      ) do
    with {:ok, quote_post} <-
           Bonfire.Social.Quotes.reject_quote(quote_id, quoted_id,
             current_user: current_user_required!(socket)
           ) do
      {:noreply,
       socket
       |> assign_flash(:info, l("Quote removal sent."))
       |> redirect_to(path(quote_post), type: :maybe_external)}
    else
      {:error, e} when is_binary(e) ->
        {:error, e}

      e ->
        error(e, l("There was an error when trying to reject the quote request"))
    end
  end

  def handle_event(
        "quote_verify",
        %{"quote_post" => quote_post_id, "quoted_post" => quoted_post_id} = _params,
        socket
      ) do
    # TODO

    case Bonfire.Social.Quotes.verify_quote_authorization(quote_post_id, quoted_post_id,
           current_user: current_user_required!(socket)
         ) do
      {:ok, :authorization_verified} ->
        {:noreply,
         socket
         |> assign_flash(:info, l("This quote has been authorised by the original author."))}

      {:not_authorized, _reason} ->
        {:noreply,
         socket
         |> assign_flash(
           :error,
           l("This quote does not seem to be authorised by the original author.")
         )}

      {:error, e} when is_binary(e) ->
        {:error, e}

      e ->
        error(e, l("There was an error when trying to verify the quote authorisation."))
    end
  end

  def handle_event("delete", %{"id" => id} = _params, socket) do
    with {:ok, _} <-
           Objects.delete(id,
             current_user: current_user_required!(socket),
             socket_connected: true
           ) do
      Bonfire.UI.Common.OpenModalLive.close()

      {
        :noreply,
        socket
        |> assign_flash(:info, l("Deleted!"))
        #  |> redirect_to(
        #    e(params, "redirect_after", nil),
        #    fallback: current_url(socket)
        #  )
      }
    end
  end

  def maybe_redirect_to(socket, to, opts) when is_binary(to) and to != "" do
    redirect_to(
      socket,
      to,
      opts
    )
  end

  def maybe_redirect_to(socket, _path, _) do
    socket
  end

  defp init_object_assigns(object, socket) do
    current_user = current_user(socket)

    # TODO: less ugly

    {activity, object} = Map.pop(object, :activity)

    activity =
      activity
      |> Map.put(:object, object)
      # |> Bonfire.Social.Activities.activity_preloads(default_preloads(),
      #   current_user: current_user
      # )
      |> Bonfire.Social.Feeds.LiveHandler.preload_activity_and_object_assocs([:object],
        current_user: current_user,
        # keyword matches are shown as a placeholder when `ActivityLive` renders it (`Bonfire.Social.Feeds.LiveHandler.put_hide_content/2`), not rewritten in the data
        skip_keyword_filter: true,
        # TODO: use same logic as feeds preloads?
        preload:
          Bonfire.Social.Feeds.LiveHandler.feed_extra_preloads_list(
            assigns(socket)[:showing_within],
            assigns(socket)[:thread_mode]
          )
      )
      |> debug()

    {object, activity} = Map.pop(activity, :object)

    # root object's own `:peered` for more-actions locality (esp. Media roots, not covered by
    # the activity's `:with_object_peered`); no-op when already loaded
    object = repo().maybe_preload(object, :peered)

    case guest_redirect_to_origin(object, socket) do
      nil -> init_object_activity_assigns(object, activity, socket)
      url -> maybe_deferred_redirect(socket, url, type: :maybe_external)
    end
  end

  # A logged-out visitor (or a crawler) to a remote object goes to it at its origin, as for remote profiles, rather than have this instance render someone else's post for them (and its link-preview card); signed-in users see it here, where they can interact with it. Reads the preloaded `:peered`, so no query. Not when the canonical URI is this very page, which would redirect to itself.
  # Limit: a remote post whose origin is down is then a dead link for them; signing in shows it here.
  defp guest_redirect_to_origin(object, socket) do
    with nil <- current_user_id(socket),
         url when is_binary(url) <- e(object, :peered, :canonical_uri, nil),
         true <- url != normalised_current_url(socket) do
      url
    else
      _ -> nil
    end
  end

  defp normalised_current_url(socket) do
    current_url(socket)
    |> String.trim("#")
    |> String.replace_trailing("/index.html", "")
  end

  defp init_object_activity_assigns(object, activity, socket) do
    # current_user = current_user(socket)
    id = id(object)
    canonical_url = path(object)

    # debug(object, "the object")
    # debug(activity, "the activity")
    # following = if current_user && module_enabled?(Bonfire.Social.Graph.Follows, user) && Bonfire.Social.Graph.Follows.following?(current_user, object), do: [object.id]

    # |> debug("object author")
    author =
      (e(activity, :subject, nil) || e(object, :created, :creator, nil) ||
         e(activity, :created, :creator, nil))
      |> repo().maybe_preload(:settings)

    thread_id = e(activity, :replied, :thread, :id, nil) || id
    thread_title = e(activity, :replied, :thread_named, :name, nil)
    conversation? = conversation?(object)

    socket
    |> assign_generic(
      # a direct message's page: titled as a conversation, without boost and like counts; other pages keep the title their view set
      if(conversation?, do: [page_title: l("Conversation")], else: [])
    )
    |> assign_generic(
      conversation?: conversation?,
      hide_smart_input_btn: conversation?,
      object_id: id,
      object_loaded: true,
      object_not_permitted: nil,
      remote_interaction_url: nil,
      canonical_url: canonical_url,
      activity: activity,
      object: object,
      sidebar_widgets: [
        users: [
          secondary:
            if e(assigns(socket), :showing_within, nil) == :thread do
              []
            else
              [{Bonfire.Tag.Web.WidgetTagsLive, []}]
            end
        ],
        guests: [
          secondary: nil
        ]
      ],
      no_index:
        !Bonfire.Common.Extend.module_enabled?(Bonfire.Search.Indexer, author)
        |> debug("no_index"),
      thread_id: thread_id,
      thread_title: thread_title,
      page_title_context:
        Bonfire.UI.Social.Activity.PublishedInLive.page_title_context(
          Bonfire.UI.Social.ActivityLive.maybe_published_in(activity, nil) ||
            Bonfire.UI.Social.ActivityLive.maybe_published_in(object, nil)
        )
    )
    |> maybe_seo_assign(object, activity)

    # |> debug
  end

  @doc """
  Where to send a page that loaded a reply as if it started a thread: its place in the thread (`Bonfire.Social.Threads.permalink/2`), or nil for the start of a thread, anything not in one, or a page already showing a reply within its thread (`reply_id`).

  Without it, a reply's own page shows the reply as the start of a thread, and again below that.
  """
  def reply_in_thread(socket, nil = _reply_id) do
    assigns = assigns(socket)
    object = assigns[:object]
    replied = e(object, :replied, nil) || e(assigns[:activity], :replied, nil)

    # the loaded thread only: a root the viewer can't read isn't loaded, so the reply's page isn't sent to an address that names it
    thread_id = id(e(replied, :thread, nil))

    # only a reply, ie. in a thread started by something else: decided on the object rather than on the link's shape, since what starts a thread can have a `/discussion/` page of its own, which would redirect to itself
    if object && thread_id && thread_id != id(object),
      do: Bonfire.Social.Threads.permalink(object, replied)
  end

  def reply_in_thread(_socket, _reply_id), do: nil

  @doc "For a page opened with an invite link (`?link=`) to the object it loaded, eg. an event: assigns the `invitation` to show above it, or nil."
  def maybe_assign_invitation(socket, params) do
    maybe_apply(
      Bonfire.Invite.Links.LiveHandler,
      :assign_invitation,
      [socket, params["link"], id(e(assigns(socket), :object, nil))],
      fallback_return: socket
    )
  end

  def assign_thread_bell(socket) do
    thread_id = e(assigns(socket), :thread_id, nil) || e(assigns(socket), :object_id, nil)

    if thread_id && current_user_id(socket) &&
         thread_bell?(e(assigns(socket), :object, nil)) &&
         module_enabled?(Bonfire.Notify.Web.BellButtonLive, socket) do
      assign(socket, page_header_aside: thread_bell_aside(thread_id))
    else
      socket
    end
  end

  @doc """
  Whether a thread started by or containing this object offers a bell for its replies. Not a direct message's: its replies reach everyone in it by being addressed to them, which a bell doesn't change.

  TODO: a bell in a direct message could quiet the thread, or follow only one branch of it, once its replies notify through bells and a bell turned off quiets the replies addressed to you there.
  """
  def thread_bell?(object), do: Types.object_type(object) != Bonfire.Data.Social.Message

  @doc "Whether this object is a direct message, whose page reads as a private conversation rather than a public thread."
  def conversation?(object), do: Types.object_type(object) == Bonfire.Data.Social.Message

  def thread_bell_aside(thread_id, id_prefix \\ "thread_bell")

  def thread_bell_aside(thread_id, id_prefix) when is_binary(thread_id) do
    [
      {Bonfire.Notify.Web.BellButtonLive,
       [
         id: "#{id_prefix}_#{thread_id}",
         object: thread_id,
         label: l("Notify me about replies"),
         label_enabled: l("Stop notifying me about replies"),
         button_class: "btn btn-ghost btn-circle tooltip-left",
         button_class_enabled: "btn btn-ghost btn-circle tooltip-left text-primary"
       ]}
    ]
  end

  def thread_bell_aside(_, _), do: []

  defp maybe_seo_assign(socket, %{post_content: %{} = post_content} = object, activity) do
    post_content
    |> Map.put(:pointer, object |> Map.drop([:post_content]))
    |> maybe_seo_assign(socket, ..., activity)
  end

  defp maybe_seo_assign(socket, object, activity) do
    socket
    |> Bonfire.UI.Common.SEO.maybe_assign_seo(Map.put(object, :activity, activity))
  end

  # TODO: put in Social config like the rest
  def default_preloads(),
    do: [
      # :default,
      :with_creator,
      :with_post_content,
      # :with_reply_to,
      # the thread root, only when the viewer can read it: what the page links a reply into
      :with_thread,
      :with_thread_name,
      :with_parent,
      :with_media,
      :maybe_with_labelled,
      :quote_tags,
      :with_object_peered
    ]

  def load_object_assigns(%{assigns: assigns} = socket), do: load_object_assigns(assigns, socket)
  def load_object_assigns(%{} = assigns), do: load_object_assigns(assigns, assigns)

  def load_object_assigns(
        %{object_id: id, object: %{id: pre_loaded}, activity: _} = assigns,
        socket
      )
      when is_binary(id) and id == pre_loaded do
    debug(pre_loaded, "object pre_loaded")
    init_handed_over_assigns(assigns, socket)
  end

  def load_object_assigns(
        %{post_id: id, object: %{id: pre_loaded}, activity: _} = assigns,
        socket
      )
      when is_binary(id) and id == pre_loaded do
    debug(pre_loaded, "post pre_loaded")
    init_handed_over_assigns(assigns, socket)
  end

  def load_object_assigns(%{post_id: id} = assigns, socket) when is_binary(id) do
    current_user = current_user(assigns) || current_user(socket)
    read_opts = [current_user: current_user, preload: default_preloads()]

    with id when is_binary(id) <- uid(id),
         {:ok, object} <- read_post_or_object(id, read_opts) do
      init_object_assigns(object, socket)
    else
      _ ->
        read_with_link(id, current_user, assigns, socket) ||
          not_found_fallback(id, e(assigns, :params, nil), socket)
    end
  end

  def load_object_assigns(%{object_id: id} = assigns, socket) when is_binary(id) do
    current_user = current_user(assigns) || current_user(socket)

    with id when is_binary(id) <- uid(id),
         {:ok, object} <-
           Bonfire.Social.Objects.read(id,
             current_user: current_user,
             preload: default_preloads()
           ) do
      object
      |> apply_object_extension_preloads(current_user)
      |> init_object_assigns(socket)
    else
      _ ->
        read_with_link(id, current_user, assigns, socket) ||
          not_found_fallback(id, e(assigns, :params, nil), socket)
    end
  end

  # For someone who may not read the object, but opened its page with a working link to it (`?link=`, `Bonfire.Invite.Links`): it is loaded for this page only, and nobody is given permission. The rest of the page (replies, a quoted post, the actions) goes by their own permissions. A link with a limit on uses that this browser hasn't opened yet (`opened_links`, from the session) leads to where it can be. nil without such a link.
  defp read_with_link(id, current_user, assigns, socket) do
    with link when is_binary(link) <- assigns[:params]["link"],
         {:ok, object} <-
           maybe_apply(
             Bonfire.Invite.Links,
             :reading,
             [link, uid(id), [current_user: current_user, opened: assigns[:opened_links]]],
             fallback_return: nil
           ) do
      {activity, object} = Map.pop(object, :activity)

      %{object: object, activity: activity}
      |> init_handed_over_assigns(socket)
      |> assign_generic(
        no_index: true,
        object_boundary: Bonfire.Invite.Links.readable_boundary(id(object), current_user)
      )
    else
      {:error, :needs_use} -> redirect_to(socket, "/invitation/#{assigns[:params]["link"]}")
      _ -> nil
    end
  end

  # An object handed over by whoever listed it (a feed, a widget) may only have what that list shows, so what the preview renders besides is loaded here, when it opens. Already loaded associations are not queried again, so a list need not load anything for the preview's sake.
  defp init_handed_over_assigns(%{object: object, activity: activity} = assigns, socket) do
    current_user = current_user(assigns) || current_user(socket)

    # `prune: true`: any kind of object can be handed over, and not all have all of these
    object =
      object
      |> repo().maybe_preload(
        [:peered, :post_content, created: [creator: [character: [:peered], profile: [:icon]]]],
        prune: true
      )
      # without an activity there's no list of attachments either. With one, an empty `files` on the object would hide the activity's own media
      |> then(
        &if(is_nil(activity),
          do: repo().maybe_preload(&1, [files: [:media]], prune: true),
          else: &1
        )
      )
      |> apply_object_extension_preloads(current_user)

    activity =
      repo().maybe_preload(activity, [subject: [character: [:peered], profile: [:icon]]],
        prune: true
      )

    init_object_activity_assigns(object, activity, socket)
  end

  # For object types whose preview component declares extra preloads
  # (e.g. `Bonfire.Poll.Question` → `:choices`), apply them after the core
  # read so the preview renders fully. The feed already does this through
  # `preload_activity_and_object_assocs/3` using the same registry. We
  # preload directly on the merged object (preserving the `.activity`
  # injected by `Activities.activity_under_object/1`) rather than going
  # through `maybe_preloads_per_schema/3`, which would `Needles.follow!/1`
  # and discard the merged activity.
  defp apply_object_extension_preloads(object, current_user) do
    # the schema, which `object_preloads/0` is keyed by (a group is otherwise `:group` and gets none)
    object_type = Bonfire.Common.Types.object_type_schema(object)

    Bonfire.Social.Feeds.LiveHandler.object_preloads()
    |> Enum.find_value(object, fn
      {^object_type, preloads} when not is_nil(preloads) and preloads != [] ->
        # the page's main object also gets what its component asks for only here (`extra_preloads/0`)
        extra =
          Bonfire.Social.Feeds.LiveHandler.preview_extra_preloads(object_type) || []

        Bonfire.Common.Repo.maybe_preload(object, preloads ++ extra, current_user: current_user)

      _ ->
        nil
    end)
  end

  # `Posts.read` covers Post-shaped articles; `Objects.read` covers Media-shaped
  # articles (and any other Object). Originally written via
  # `maybe_apply(..., fallback_fun: ...)`, but that fallback only fires when the
  # function is unavailable, not on `{:error, _}` — so a `Posts.read` not_found
  # never fell through to `Objects.read`.
  defp read_post_or_object(id, opts) do
    case Bonfire.Posts.read(id, opts) do
      {:ok, _} = ok -> ok
      _ -> Bonfire.Social.Objects.read(id, opts)
    end
  end

  def not_found_fallback(id, params, socket) do
    debug(id, "not found")

    current_url =
      normalised_current_url(socket)
      |> debug("current_url")

    uid = uid(id)

    case uid && Bonfire.Common.URIs.remote_canonical_url(uid) do
      url when is_binary(url) and url != current_url ->
        debug(url, "remote object - redirect to canonical")

        socket
        |> maybe_deferred_redirect(url, type: :maybe_external)

      _ ->
        # TODO: this branch mixes URL canonicalization with error handling.
        # When load fails AND `current_url != canonical_path`, we redirect to
        # canonical_path. That works as a salvage path for wrong-URL-form cases,
        # but: (a) it duplicates browser history when current_url is a sub-path
        # of canonical_path (e.g. `/discussion/abc/reply/4/xyz` → `/discussion/abc`),
        # and (b) it can mask real load failures by silently bouncing the URL.
        # Cleaner architecture: do canonicalization explicitly in the route's
        # `handle_params` before attempting load, and keep this function purely
        # for error responses. Removed once and reverted because some callers
        # depend on the silent-canonicalize behavior — revisit when those are
        # audited.
        canonical_path =
          path(id)
          |> debug("canonical_path")

        if canonical_path && current_url && canonical_path != current_url do
          socket
          |> maybe_deferred_redirect(canonical_path)
        else
          case Bonfire.Common.Types.object_type(
                 maybe_to_atom(e(params, "type", nil) |> debug) |> debug || id
               )
               |> debug("object_type") do
            Bonfire.Data.Identity.User ->
              socket
              |> maybe_deferred_redirect("/user/#{id}")

            type when is_binary(type) or (is_atom(type) and not is_nil(type)) ->
              # Note: this leaks the existence and type of the object, a privacy
              # concern for some threat models.
              thing =
                Bonfire.Common.Types.object_type_display(type) ||
                  lc("object", "post", [], :bonfire_posts)

              msg = l("Sorry, you can't view this %{thing}", thing: thing)

              # only show the restricted-content screen when the object actually
              # exists (the type may also come from a `?type=` param or a stale
              # cache, e.g. for deleted objects)
              restricted_object =
                if Bonfire.Social.RestrictedContent.enabled?(
                     e(assigns(socket), :__context__, nil)
                   ) do
                  case Bonfire.Common.Needles.get(uid, skip_boundary_check: true) do
                    {:ok, object} -> object
                    _ -> nil
                  end
                end

              cond do
                restricted_object ->
                  socket
                  |> assign(
                    object_not_permitted: thing,
                    # worked out here, where the object is loaded, so nothing of it reaches the page but its address. Only for a visitor not signed in, the one it's shown to
                    remote_interaction_url:
                      if(is_nil(current_user_id(socket)),
                        do:
                          Bonfire.UI.Common.remote_interaction_url(
                            "read",
                            thing,
                            repo().maybe_preload(
                              restricted_object,
                              [:peered, character: [:peered]],
                              prune: true
                            ),
                            socket
                          )
                      )
                  )

                current_user_id(socket) ->
                  {:error, msg}

                true ->
                  # only the id is known here, and a visitor who can't see the object mustn't make us load it, so the remote interaction page looks it up when opened
                  url =
                    Bonfire.UI.Common.remote_interaction_url("read", thing, id, socket) ||
                      "/login"

                  socket
                  |> assign_error(msg)
                  |> maybe_deferred_redirect(url)
              end

            _ ->
              {:error, :not_found}
          end
        end
    end
  end

  # Phoenix LiveView forbids redirecting from a LiveComponent's `update/2`. When
  # `load_object_assigns` is invoked from a component update (as ObjectThreadLive
  # does), defer the redirect through `redirect_self/1` so it's processed in the
  # parent LV's `handle_info` instead.
  defp maybe_deferred_redirect(socket, url, opts \\ []) do
    if in_component?(socket) do
      redirect_self(url)
      socket
    else
      redirect_to(socket, url, opts)
    end
  end

  defp in_component?(socket), do: !is_nil(e(assigns(socket), :myself, nil))
end
