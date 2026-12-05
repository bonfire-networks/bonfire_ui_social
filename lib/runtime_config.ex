defmodule Bonfire.UI.Social.RuntimeConfig do
  use Bonfire.Common.Localise

  @behaviour Bonfire.Common.ConfigModule
  def config_module, do: true

  @doc """
  NOTE: you can override this default config in your app's `runtime.exs`, by placing similarly-named config keys below the `Bonfire.Common.Config.LoadExtensionsConfig.load_configs()` line
  """
  def config do
    import Config

    # Who may open each of this extension's instance settings tabs (`Bonfire.UI.Me.InstanceSettings`): `edit:` may change it, `read:` may only look. Keyword lists, so another extension or a flavour can override one field without restating the tab.
    config :bonfire_ui_me, Bonfire.UI.Me.InstanceSettings,
      tabs: [
        blocks_import: [access: [edit: :block, read: :mediate]],
        blocks_export: [access: [edit: :block, read: :mediate]]
      ]

    # config :bonfire_ui_social,
    #   modularity: :disabled

    config :bonfire_ui_social, Bonfire.UI.Social.ThreadLive, thread_mode: :nested

    # the verbs whose activities have their edge loaded with the page's cards, because what such an activity was for (a like carrying an emoji, a join answering an event) is only on its edge
    config :bonfire_ui_social, Bonfire.Social.Feeds.LiveHandler,
      postload_edge_verbs: [:like, :join]

    # How the dashboard's "Top discussions" block words itself. `module:` makes this extension's gettext domain the one the phrases are looked up in, which is where `l/1` extracts them (and where the old strings were translated)
    config :bonfire_common, Bonfire.Common.Vocabulary,
      kinds: [
        top_discussions: [
          module: __MODULE__,
          presets: %{
            top_discussions: %{
              title: l("Top discussions"),
              empty:
                l(
                  "No popular discussions yet. Why not start one? Your post could be tomorrow's top thread."
                ),
              view_all: l("View all top discussions")
            },
            hot_discussions: %{
              title: l("Hot discussions"),
              empty:
                l(
                  "No hot discussions yet. Why not start one? Your post could be tomorrow's hot thread."
                ),
              view_all: l("View all hot discussions")
            }
          }
        ]
      ]

    config :bonfire_ui_social, Bonfire.UI.Social.NotificationPreferencesLive,
      # Per-user display switches for the notifications feed, ordered. Each names what it controls: a `filter` key goes into the feed's filters, an `assign` key into the feed's assigns, and `:chips` is this UI's own chip bar. Defaults mirror the `:notifications` preset, so a user who changes nothing sees what the preset intends
      extra_toggles: [
        highlight: %{
          name: l("Highlight unread notifications"),
          assign: :enable_marker,
          default: false
        },
        chips: %{name: l("Show category filters"), controls: :chips, default: true},
        group: %{
          name: l("Group similar notifications"),
          filter: :show_objects_only_once,
          default: false
        },
        # not about the feed: whether what you write enables notifications of the replies below it, read when a post is written (`Bonfire.Notify.Bells.enable_thread_notifications_changeset/3`), so it controls nothing here and never asks to Apply
        notify_any_replies: %{
          name: l("Replies to my posts and comments"),
          description:
            l(
              "Including replies to those replies, even when you're not @mentioned. You can unsubscribe from any post or comment with its bell. Replies between people on other servers only arrive if they reach this one."
            ),
          keys: [:notifications, :notify_any_replies],
          default: true
        }
      ]

    config :bonfire, :ui,
      explore: [
        sections: [
          hashtags: Bonfire.UI.Social.FeedsLive,
          users: Bonfire.UI.Social.FeedsLive,
          groups: Bonfire.UI.Social.FeedsLive
        ],
        navigation: [
          hashtags: l("Hashtags"),
          users: l("Users"),
          groups: l("Groups")
        ]
      ],
      profile: [
        sections: [
          timeline: Bonfire.UI.Social.ProfileTimelineLive
          # objects: Bonfire.UI.Social.ProfileTimelineLive
          # private: Bonfire.UI.Messages.MessageThreadsLive,
        ],
        navigation: [
          # highlights: l("Highlights"),
          timeline: l("Timeline")
        ],
        widgets: []
      ]
  end
end
