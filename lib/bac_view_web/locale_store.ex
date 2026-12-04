defmodule BacViewWeb.LocaleStore do
  @moduledoc """
  Owns the transport-pid to locale table.

  LiveView mounts read this concurrently, including the websocket and long-poll
  fallback at startup. Creating the named table from a mount races, and the
  table would die with whichever LiveView created it, dropping the locale for
  later mounts on the same socket.
  """
  use GenServer

  @table :bacview_locale_store

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @spec put(pid(), String.t()) :: :ok
  def put(transport_pid, locale) when is_pid(transport_pid) and is_binary(locale) do
    :ets.insert(@table, {transport_pid, locale})
    :ok
  end

  @spec get(pid()) :: String.t() | nil
  def get(transport_pid) when is_pid(transport_pid) do
    case :ets.lookup(@table, transport_pid) do
      [{^transport_pid, locale}] -> locale
      _lookup -> nil
    end
  end

  @impl true
  def init(_opts) do
    _table = :ets.new(@table, [:named_table, :set, :public, read_concurrency: true])
    {:ok, %{}}
  end
end
