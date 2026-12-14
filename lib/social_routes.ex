defmodule Bonfire.UI.Social.Routes do
  @behaviour Bonfire.UI.Common.RoutesModule

  defmacro __using__(_) do
    quote do
      # downloads anyone can get: controllers, which don't load the user, so the locale comes from the browser. Before the scope below, since `/discussion/markdown/:id` must come before `/discussion/:type/:id`, which would otherwise shadow it
      scope "/", Bonfire.UI.Social do
        pipe_through([:browser_guest, :load_current_user_or_uri_token])

        # Atom/RSS feeds with optional param (username, tag, etc.)
        get "/feed/:feed_name/:param/feed.:format", FeedController, :feed
        get "/feed/:feed_name/feed.:format", FeedController, :feed
        get "/feed.:format", FeedController, :feed
      end

      # markdown download of any object with a post content (a Post, an Article, etc), as the viewer may read it: so the user is loaded. Before `/discussion/:type/:id`, which would otherwise shadow the first
      scope "/", Bonfire.UI.Social do
        pipe_through([:browser_guest, :load_current_user_or_markdown_uri_token])

        get("/discussion/markdown/:id", MarkdownController, :download_markdown)
        get("/post/markdown/:id", MarkdownController, :download_markdown)
      end

      # pages anyone can view
      scope "/", Bonfire.UI.Social do
        pipe_through(:browser)

        live("/feed", FeedsLive, as: :feed)
        live("/feed/local", FeedsLive, :local, as: :feed)

        # `/events` moved to `bonfire_gatherings` (`Bonfire.Gatherings.Web.EventsLive`), which lists native events
        # live("/events", EventsLive, as: :events)

        # # the events tagged with a category, named by its username or, if it has no character, its id
        # live("/events/category/:category_ref", EventsLive, as: :events)

        live("/bookmarks", FeedsLive, :bookmarks, as: :bookmarks)

        live("/discussion/:id/history", PostHistoryLive)
        live("/post/:id/history", PostHistoryLive)

        live("/discussion/:id", DiscussionLive, as: Needle.Pointer)

        # never matched (the line above is), but gives a message's path, `path(message)`, so a message is read in its discussion. A route takes one `as:`, and the line above keeps `Needle.Pointer`, the fallback for types without a route of their own
        live("/discussion/:id", DiscussionLive, as: Bonfire.Data.Social.Message)
        live("/discussion/as/:id", DiscussionLive, as: Bonfire.Data.Social.APActivity)
        live("/discussion/:type/:id", DiscussionLive, as: Needle.Pointer)
        live("/discussion/:id/reply/:reply_id", DiscussionLive, as: Needle.Pointer)
        live("/discussion/:id/reply/:reply_id", DiscussionLive, as: Bonfire.Data.Social.Message)
        live("/discussion/:id/reply/:level/:reply_id", DiscussionLive, as: Needle.Pointer)

        live("/discussion/:id/reply/:level/:reply_id", DiscussionLive,
          as: Bonfire.Data.Social.Message
        )

        live("/discuss/:id", DiscussionLive, as: Bonfire.Data.Social.PostContent)
      end

      # /comments/:id — embeddable iframe view of a thread's comments.
      # Serves cached static HTML to guests (CDN-cacheable) and full interactive
      # LiveView to signed-in users. Allows cross-origin iframe embedding.
      pipeline :cacheable_comments_public do
        plug(Bonfire.UI.Common.CacheControlPlug, purgeable: true, cache_query_string: true)
      end

      scope "/", Bonfire.UI.Social do
        pipe_through([:browser_or_cacheable, :cacheable_comments_public, :iframe_embeddable])

        live("/comments/embed/interactive/:id", EmbedCommentsLive,
          as: :comments_embed_interactive
        )

        live("/comments/embed/interactive", EmbedCommentsLive,
          as: :comments_embed_interactive_index
        )

        get("/comments/embed/:id", EmbedCommentsController, :show)
        get("/comments/embed", EmbedCommentsController, :index)
      end

      # pages you need to view as a user
      scope "/", Bonfire.UI.Social do
        pipe_through(:browser)
        pipe_through(:user_required)
        live("/feed/:tab", FeedsLive, as: :feed)

        # TODO:
        live("/feed/:tab/:object_types", FeedsLive, as: :feed)
        live("/write", WriteLive, as: :write)

        # live("/settings/background_processing", BackgroundProcessingStatusLive,
        #   as: :background_processing
        # )
      end

      # pages you need an account to view
      scope "/", Bonfire.UI.Social do
        pipe_through(:browser)
        pipe_through(:account_required)

        get "/settings/export/csv/:type", ExportController, :csv_download
        get "/settings/export/json/:type", ExportController, :json_download
        get "/settings/export/binary/:type/:ext", ExportController, :binary_download
        get "/settings/export/archive", ExportController, :archive_export
        get "/settings/export/archive_download", ExportController, :archive_download

        # live("/notifications", NotificationsFeedLive, as: :notifications)
        live("/notifications", FeedsLive, :notifications, as: :notifications)

        # a category chip, eg. `/notifications/likes` (not named `tab`, which means a feed name here)
        live("/notifications/:notification_category", FeedsLive, :notifications,
          as: :notifications
        )
      end
    end
  end
end
