defmodule ClothingStore.ImportLocksTest do
  # not async: real transactions on two connections, outside the sandbox
  use ExUnit.Case, async: false

  import ClothingStore.ProductsFixtures
  import Ecto.Query

  alias ClothingStore.ActivityFeed.Event
  alias ClothingStore.Products
  alias ClothingStore.Products.Product
  alias ClothingStore.Repo
  alias Ecto.Adapters.SQL.Sandbox

  setup do
    products = Sandbox.unboxed_run(Repo, fn -> [product_fixture(), product_fixture()] end)

    on_exit(fn ->
      Sandbox.unboxed_run(Repo, fn ->
        Repo.delete_all(from(p in Product, where: p.id in ^Enum.map(products, & &1.id)))
        Repo.delete_all(Event)
      end)
    end)

    %{products: products}
  end

  test "an import waits for a sale of the same products instead of deadlocking", %{
    products: [first, second]
  } do
    # the file lists the products the other way round than sales and deliveries lock them
    rows = for p <- [second, first], do: %{"id" => to_string(p.id), "title" => "Imported"}

    Sandbox.unboxed_run(Repo, fn ->
      {:ok, import} =
        Repo.transaction(fn ->
          lock(first)

          import =
            Task.async(fn ->
              Sandbox.unboxed_run(Repo, fn -> Products.Import.import_products(rows) end)
            end)

          wait_for_blocked_query()
          lock(second)
          import
        end)

      assert Task.await(import) == {:ok, %{created: 0, updated: 2}}
    end)
  end

  defp lock(%{id: id}),
    do: Repo.one!(from(p in Product, where: p.id == ^id, select: p.id, lock: "FOR UPDATE"))

  defp wait_for_blocked_query do
    case Repo.query!("SELECT 1 FROM pg_locks WHERE NOT granted") do
      %{num_rows: 0} ->
        Process.sleep(10)
        wait_for_blocked_query()

      _blocked ->
        :ok
    end
  end
end
