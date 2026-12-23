defmodule Bonfire.UI.Social.FeedPaginationStateTest do
  use ExUnit.Case, async: true

  doctest Bonfire.UI.Social.FeedLive,
    only: [
      resolve_pagination_multiply_limit: 2,
      fresh_entries_selector: 1,
      announce_filters?: 2,
      autoload_older?: 3
    ]
end
