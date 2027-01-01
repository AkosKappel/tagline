defmodule ClothingStore.ActivityFeedTest do
  use ClothingStore.DataCase, async: true

  import ClothingStore.ProductsFixtures

  alias ClothingStore.ActivityFeed

  test "only the newest events are kept" do
    product = product_fixture()
    [%{id: id} = event] = ActivityFeed.recent()
    Repo.insert!(%{event | id: id - 1_000})

    ActivityFeed.product_event("restocked", product)

    assert [%{kind: "restocked"}, %{id: ^id}] = ActivityFeed.recent()
  end
end
