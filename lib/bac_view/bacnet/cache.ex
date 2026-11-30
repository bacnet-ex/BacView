defmodule BacView.BACnet.Cache do
  @moduledoc """
  Owns named ETS tables for devices, objects, properties, and subscriptions.
  """
  use GenServer

  @tables [
    :bacview_devices,
    :bacview_device_share,
    :bacview_objects,
    :bacview_properties,
    :bacview_subscriptions,
    :bacview_hierarchy,
    :bacview_name_hierarchy,
    :bacview_events,
    :bacview_validation_skip_modes
  ]

  # Owned by SubscriptionManager / AlarmEvent / NotificationClassRecipient rather
  # than Cache.init/1, but still keyed by device and must go with a full clear.
  @extra_device_tables [
    :bacview_cov_notification_log,
    :bacview_cov_notification_seq,
    :bacview_notification_log,
    :bacview_notification_seq,
    :bacview_nc_recipients
  ]

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc "Returns the list of cache table names."
  @spec tables() :: [atom()]
  def tables(), do: @tables

  @doc """
  Deletes every row from BACnet domain ETS tables (devices, objects, properties,
  subscriptions, events, skip modes, and related notification logs).

  Does not stop `DeviceSession` processes - call
  `DeviceSessionSupervisor.stop_all/0` first so sessions cannot re-populate
  caches while a clear is in progress.
  """
  @spec clear_all_device_data() :: :ok
  def clear_all_device_data() do
    for table <- @tables ++ @extra_device_tables do
      if :ets.whereis(table) != :undefined do
        :ets.delete_all_objects(table)
      end
    end

    :ok
  end

  # Rows whose ETS key is the device id itself.
  @device_id_tables [
    :bacview_devices,
    :bacview_objects,
    :bacview_hierarchy,
    :bacview_name_hierarchy,
    :bacview_cov_notification_seq,
    :bacview_notification_seq
  ]

  # Rows whose key tuple starts with the device id. The integer is the tuple size.
  # `:bacview_device_share` is an address index, not a per-device row, and stays
  # with `Discovery`.
  @prefixed_key_tables [
    {:bacview_nc_recipients, 2},
    {:bacview_properties, 3},
    {:bacview_events, 3},
    {:bacview_validation_skip_modes, 3},
    {:bacview_notification_log, 3},
    {:bacview_subscriptions, 4},
    {:bacview_cov_notification_log, 6}
  ]

  @doc """
  Deletes cached rows for one device from the BACnet domain tables.

  Other devices stay in place. Does not stop the `DeviceSession` and does not
  update the shared-address index. Call `DeviceSessionSupervisor.stop/1` first,
  then `Discovery.remove_device/1`, which does both.
  """
  @spec clear_device(integer()) :: :ok
  def clear_device(device_id) when is_integer(device_id) and device_id >= 0 do
    for table <- @device_id_tables do
      delete_exact(table, device_id)
    end

    for {table, key_size} <- @prefixed_key_tables do
      delete_prefixed(table, device_id, key_size)
    end

    :ok
  end

  defp delete_exact(table, key) do
    if :ets.whereis(table) != :undefined do
      :ets.delete(table, key)
    end

    :ok
  end

  defp delete_prefixed(table, device_id, key_size) do
    if :ets.whereis(table) != :undefined do
      wildcards = List.duplicate(:_, key_size - 1)
      match_key = List.to_tuple([device_id | wildcards])
      :ets.select_delete(table, [{{match_key, :_}, [], [true]}])
    end

    :ok
  end

  @impl true
  def init(_opts) do
    for table <- @tables do
      :ets.new(table, [:named_table, :set, :public, read_concurrency: true])
    end

    {:ok, %{}}
  end
end
