defmodule BacView.BACnet.StartupScanTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BACnet.Protocol.NpciTarget
  alias BacView.BACnet.Discovery
  alias BacView.BACnet.StartupScan

  @env_keys [
    "BACVIEW_SCAN_ON_START",
    "BACVIEW_SCAN_TIMEOUT_MS",
    "BACVIEW_SCAN_DEVICE_ID_START",
    "BACVIEW_SCAN_DEVICE_ID_END",
    "BACVIEW_SCAN_VENDOR_ID",
    "BACVIEW_SCAN_NPCI_SOURCE",
    "BACVIEW_SCAN_TARGET"
  ]

  setup do
    previous = Map.new(@env_keys, &{&1, System.get_env(&1)})

    on_exit(fn ->
      Enum.each(previous, fn
        {key, nil} -> System.delete_env(key)
        {key, value} -> System.put_env(key, value)
      end)
    end)

    Enum.each(@env_keys, &System.delete_env/1)
    :ok
  end

  test "stays disabled unless the startup flag is set" do
    refute StartupScan.enabled?()

    for value <- ["0", "false", "no", ""] do
      System.put_env("BACVIEW_SCAN_ON_START", value)
      refute StartupScan.enabled?(), value
    end

    for value <- ["1", "true", "yes", " TRUE "] do
      System.put_env("BACVIEW_SCAN_ON_START", value)
      assert StartupScan.enabled?(), value
    end
  end

  test "does not start a scan when disabled" do
    assert :ok = StartupScan.maybe_start(start_task: fn _fun -> flunk("scan task started") end)
  end

  test "scans once in the background after the stack is ready" do
    System.put_env("BACVIEW_SCAN_ON_START", "true")
    parent = self()

    assert :ok =
             StartupScan.maybe_start(
               status: fn -> %{running?: true, ready?: true} end,
               scan: fn opts ->
                 send(parent, {:scan, opts})
                 {:ok, []}
               end
             )

    assert_receive {:scan, [timeout: timeout]}, 1_000
    assert timeout == Discovery.default_timeout()
  end

  test "waits until the stack is ready and passes Who-Is parameters" do
    System.put_env("BACVIEW_SCAN_ON_START", "1")
    System.put_env("BACVIEW_SCAN_TIMEOUT_MS", " 1500 ")
    System.put_env("BACVIEW_SCAN_DEVICE_ID_START", "1000")
    System.put_env("BACVIEW_SCAN_DEVICE_ID_END", "2000")
    System.put_env("BACVIEW_SCAN_VENDOR_ID", "260")
    System.put_env("BACVIEW_SCAN_TARGET", "10.1.2.3:47809")
    System.put_env("BACVIEW_SCAN_NPCI_SOURCE", "77/42")

    {:ok, attempts} = Agent.start_link(fn -> 0 end)

    status = fn ->
      attempt = Agent.get_and_update(attempts, fn count -> {count, count + 1} end)
      %{running?: true, ready?: attempt >= 2}
    end

    parent = self()

    assert :ok =
             StartupScan.run(
               status: status,
               sleep: fn milliseconds -> send(parent, {:slept, milliseconds}) end,
               scan: fn opts ->
                 send(parent, {:scan, opts})
                 {:ok, [%{}, %{}]}
               end
             )

    assert_receive {:slept, 500}
    assert_receive {:slept, 500}
    assert_receive {:scan, opts}

    assert opts[:timeout] == 1500
    assert opts[:destination] == [{{10, 1, 2, 3}, 47_809}]
    assert opts[:npci_destination] == %NpciTarget{net: 77, address: <<42>>}
    assert opts[:low_limit] == 1000
    assert opts[:high_limit] == 2000
    assert opts[:vendor_id] == 260
  end

  test "skips the scan when the stack does not become ready" do
    System.put_env("BACVIEW_SCAN_ON_START", "yes")
    {:ok, clock} = Agent.start_link(fn -> 0 end)

    now = fn :millisecond ->
      Agent.get_and_update(clock, fn time -> {time, time + 30_000} end)
    end

    log =
      capture_log(fn ->
        assert {:error, :stack_not_ready} =
                 StartupScan.run(
                   status: fn -> %{running?: true, ready?: false} end,
                   now: now,
                   sleep: fn _milliseconds -> :ok end,
                   scan: fn _opts -> flunk("scan started") end
                 )
      end)

    assert log =~ "stack is not ready"
  end

  test "skips the scan when Who-Is parameters are invalid" do
    System.put_env("BACVIEW_SCAN_VENDOR_ID", "nope")

    log =
      capture_log(fn ->
        assert {:error, :invalid_vendor_id} =
                 StartupScan.run(
                   status: fn -> %{running?: true, ready?: true} end,
                   scan: fn _opts -> flunk("scan started") end
                 )
      end)

    assert log =~ "invalid Who-Is parameters"

    System.delete_env("BACVIEW_SCAN_VENDOR_ID")
    System.put_env("BACVIEW_SCAN_NPCI_SOURCE", "77/42")

    log =
      capture_log(fn ->
        assert {:error, :npci_source_requires_target} =
                 StartupScan.run(
                   status: fn -> %{running?: true, ready?: true} end,
                   scan: fn _opts -> flunk("scan started") end
                 )
      end)

    assert log =~ "npci_source_requires_target"
  end

  test "reports a failed Who-Is without raising" do
    log =
      capture_log(fn ->
        assert {:error, :stack_not_started} =
                 StartupScan.run(
                   status: fn -> %{running?: true, ready?: true} end,
                   scan: fn _opts -> {:error, :stack_not_started} end
                 )
      end)

    assert log =~ "stack_not_started"
  end
end
