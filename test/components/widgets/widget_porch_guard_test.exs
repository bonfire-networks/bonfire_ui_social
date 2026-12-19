defmodule Bonfire.UI.Social.WidgetPorchGuardTest do
  # widgets render inside the page's process, so a load that failed (eg. a query that timed out) gives a value the template renders as "nothing", not a crash. The cache keeps the failure for a few minutes (see `Bonfire.Common.CacheTest`, "with guard: true"); this checks what the loader gives meanwhile
  use ExUnit.Case, async: false

  alias Bonfire.Common.Cache
  alias Bonfire.UI.Social.WidgetPorchLive

  # the porch has one key for everyone
  @key "widget_porch"

  test "while a failed load is kept in the cache, the porch has no milestones or newcomers" do
    on_exit(fn -> Cache.remove(@key) end)
    Cache.put(@key, {:error, %RuntimeError{message: "the query timed out"}}, async: false)

    assert WidgetPorchLive.load() == %{milestones: [], newcomers: []}
  end
end
