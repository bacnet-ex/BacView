defmodule BacView.BACnet.StartupScan do
  @moduledoc """
  One-shot Who-Is after the BACnet stack has started and is ready.

  Enabled with `BACVIEW_SCAN_ON_START` (`1`, `true`, or `yes`). Optional Who-Is
  parameters come from `BACVIEW_SCAN_TIMEOUT_MS`, `BACVIEW_SCAN_DEVICE_ID_START`,
  `BACVIEW_SCAN_DEVICE_ID_END`, `BACVIEW_SCAN_VENDOR_ID`, `BACVIEW_SCAN_NPCI_SOURCE`,
  and `BACVIEW_SCAN_TARGET`. The scan runs once per application start. A later
  stack restart from the UI does not scan again.
  """

  require Logger

  alias BacView.BACnet.Discovery
  alias BacView.BACnet.Stack

  @env_enabled "BACVIEW_SCAN_ON_START"
  @ready_poll_ms 500
  @ready_wait_ms 60_000

  @spec maybe_start(keyword()) :: :ok
  def maybe_start(opts \\ []) when is_list(opts) do
    if enabled?() do
      starter = Keyword.get(opts, :start_task, &default_start_task/1)
      _started = starter.(fn -> run(opts) end)
    end

    :ok
  end

  @spec enabled?() :: boolean()
  def enabled?(), do: truthy?(env(@env_enabled))

  @doc false
  @spec run(keyword()) :: :ok | {:error, term()}
  def run(opts \\ []) when is_list(opts) do
    case await_ready(opts) do
      :ok ->
        scan(opts)

      {:error, reason} = error ->
        Logger.warning("Startup network scan skipped: stack is not ready (#{inspect(reason)})")
        error
    end
  end

  defp default_start_task(fun) do
    Task.start(fn ->
      try do
        fun.()
      rescue
        exception ->
          Logger.error(
            "Startup network scan crashed: #{Exception.format(:error, exception, __STACKTRACE__)}"
          )
      catch
        kind, reason ->
          Logger.error(
            "Startup network scan crashed: #{Exception.format(kind, reason, __STACKTRACE__)}"
          )
      end
    end)
  end

  defp await_ready(opts) do
    deadline = now(opts) + @ready_wait_ms
    await_ready(opts, deadline)
  end

  defp await_ready(opts, deadline) do
    cond do
      ready?(status(opts)) ->
        :ok

      now(opts) >= deadline ->
        {:error, :stack_not_ready}

      true ->
        sleep(opts, @ready_poll_ms)
        await_ready(opts, deadline)
    end
  end

  defp ready?(%{running?: true, ready?: true}), do: true
  defp ready?(_status), do: false

  defp scan(opts) do
    case scan_opts() do
      {:ok, scan_opts} ->
        execute_scan(opts, scan_opts)

      {:error, reason} = error ->
        Logger.warning(
          "Startup network scan skipped: invalid Who-Is parameters (#{inspect(reason)})"
        )

        error
    end
  end

  defp execute_scan(opts, scan_opts) do
    Logger.info("Startup network scan starting")
    scanner = Keyword.get(opts, :scan, &Discovery.scan/1)

    case scanner.(scan_opts) do
      {:ok, devices} when is_list(devices) ->
        Logger.info("Startup network scan finished with #{length(devices)} device(s)")
        :ok

      {:error, reason} = error ->
        Logger.warning("Startup network scan failed: #{inspect(reason)}")
        error

      other ->
        Logger.warning("Startup network scan failed: #{inspect(other)}")
        {:error, other}
    end
  end

  defp scan_opts() do
    Discovery.parse_scan_params(%{
      "timeout_ms" => env("BACVIEW_SCAN_TIMEOUT_MS"),
      "target_ip" => env("BACVIEW_SCAN_TARGET"),
      "npci_source" => env("BACVIEW_SCAN_NPCI_SOURCE"),
      "device_id_low" => env("BACVIEW_SCAN_DEVICE_ID_START"),
      "device_id_high" => env("BACVIEW_SCAN_DEVICE_ID_END"),
      "vendor_id" => env("BACVIEW_SCAN_VENDOR_ID")
    })
  end

  defp status(opts) do
    reader = Keyword.get(opts, :status, &Stack.status/0)
    reader.()
  end

  defp now(opts) do
    clock = Keyword.get(opts, :now, &System.monotonic_time/1)
    clock.(:millisecond)
  end

  defp sleep(opts, milliseconds) do
    sleeper = Keyword.get(opts, :sleep, &Process.sleep/1)
    sleeper.(milliseconds)
  end

  defp env(name) do
    case System.get_env(name) do
      nil ->
        nil

      value ->
        case String.trim(value) do
          "" -> nil
          trimmed -> trimmed
        end
    end
  end

  defp truthy?(value) when is_binary(value), do: String.downcase(value) in ~w(1 true yes)
  defp truthy?(_value), do: false
end
