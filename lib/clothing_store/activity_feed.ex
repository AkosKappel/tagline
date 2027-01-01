defmodule ClothingStore.ActivityFeed do
  @moduledoc """
  What happened in the store, newest first: products added, changed, deleted and
  restocked, deliveries and sales. The newest events are stored (the nightly reset clears them)
  and each is broadcast on the "activity" topic as `{:activity, event}`.
  """
  import Ecto.Query

  alias ClothingStore.ActivityFeed.Event
  alias ClothingStore.Repo

  # fields worth showing in the feed when they change
  @tracked ~w(title category price stock tags description photo discount_percent discount_starts_on discount_ends_on)a

  # about how many events are kept: pages show the newest 50, and an edit's event can hold
  # two long descriptions
  @max_events 1_000

  @doc "The latest `limit` events, newest first."
  def recent(limit \\ 50) do
    Event
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Records a product event; for updates only the changes in `@tracked` fields count."
  def product_event(kind, product, changes \\ %{})

  def product_event("updated", _product, changes) when map_size(changes) == 0, do: :ok

  def product_event(kind, product, changes) do
    record(%Event{
      kind: kind,
      # a deleted product's row is gone, so its events only keep the title
      product_id: if(kind == "deleted", do: nil, else: product.id),
      product_title: product.title,
      data: %{"changes" => changes}
    })
  end

  @doc """
  The `{field => [old, new]}` changes between two versions of a product. The sizes count
  when both versions have them loaded, as text: `"4 × S red, 1 × M"`.
  """
  def changes(old, new) do
    fields =
      for field <- @tracked,
          not same?(Map.get(old, field), Map.get(new, field)),
          into: %{},
          do: {to_string(field), [Map.get(old, field), Map.get(new, field)]}

    case {sizes(old), sizes(new)} do
      {same, same} -> fields
      {old, new} when is_binary(old) and is_binary(new) -> Map.put(fields, "sizes", [old, new])
      _not_loaded -> fields
    end
  end

  defp sizes(%{variants: variants}) when is_list(variants) do
    variants
    |> Enum.sort_by(& &1.id)
    |> Enum.map_join(", ", fn variant ->
      Enum.join(["#{variant.stock} × #{variant.size}" | List.wrap(variant.colour)], " ")
    end)
  end

  defp sizes(_not_loaded), do: nil

  @doc "Records a sale of `[{product, quantity}]`."
  def sale_event(sold, total) do
    record(%Event{
      kind: "sale",
      data: %{
        "items" => Enum.map(sold, fn {product, quantity} -> [product.title, quantity] end),
        "total" => total
      }
    })
  end

  @doc "Records the delivery of a purchase order with these `quantities`, one per product."
  def delivery_event(order, quantities) do
    record(%Event{
      kind: "delivery",
      data: %{
        "order_id" => order.id,
        "products" => length(quantities),
        "units" => Enum.sum(quantities)
      }
    })
  end

  defp same?(%Decimal{} = old, %Decimal{} = new), do: Decimal.equal?(old, new)
  defp same?(old, new), do: old == new

  defp record(event) do
    # stored as JSON, so read back the way a fresh load would see it
    event = event |> Repo.insert!() |> then(&Repo.get!(Event, &1.id))
    Repo.delete_all(from(e in Event, where: e.id <= ^(event.id - @max_events)))
    Phoenix.PubSub.broadcast(ClothingStore.PubSub, "activity", {:activity, event})
    :ok
  end
end
