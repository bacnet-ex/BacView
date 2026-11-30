defmodule BacView.BACnet.DiscoveryTest do
  # Shared Discovery GenServer acceptance filters - not async-safe.
  use ExUnit.Case, async: false

  alias BACnet.Protocol.APDU.UnconfirmedServiceRequest
  alias BACnet.Protocol.NpciTarget
  alias BACnet.Protocol.ObjectIdentifier
  alias BacView.BACnet.Discovery
  alias BacView.BACnet.IAmCollector
  alias BacView.Settings

  @iam_apdu %UnconfirmedServiceRequest{
    service: :i_am,
    parameters: [
      object_identifier: %ObjectIdentifier{type: :device, instance: 42},
      unsigned_integer: 1476,
      enumerated: 3,
      unsigned_integer: 999
    ]
  }

  test "normalize_device_name sanitizes BACnet object names" do
    assert Discovery.normalize_device_name("AHU-1") == "AHU-1"
    assert Discovery.normalize_device_name("") == nil
    assert Discovery.normalize_device_name(nil) == nil
  end

  test "who-is probe timeout uses configured APDU timeout" do
    previous = Settings.apdu_timeout()
    on_exit(fn -> _ = Settings.update(apdu_timeout: previous) end)

    assert Discovery.who_is_probe_timeout_ms() == previous

    assert {:ok, _} = Settings.update(apdu_timeout: 1_500)
    assert Discovery.who_is_probe_timeout_ms() == 1_500
  end

  test "normalize_device_description converts Latin-1 bytes to UTF-8" do
    latin1 = <<"K\xE4ltemaschine 1 / RHOSS FP ECO-E VFD TCAITE 1325 RH00376802">>

    assert Discovery.normalize_device_description(latin1) ==
             "Kältemaschine 1 / RHOSS FP ECO-E VFD TCAITE 1325 RH00376802"

    assert String.valid?(Discovery.normalize_device_description(latin1))
  end

  @clear_tables [
    {:bacview_devices, [:named_table, :set, :public]},
    {:bacview_device_share, [:named_table, :set, :public]},
    {:bacview_objects, [:named_table, :set, :public]},
    {:bacview_properties, [:named_table, :set, :public]},
    {:bacview_hierarchy, [:named_table, :set, :public]},
    {:bacview_name_hierarchy, [:named_table, :set, :public]},
    {:bacview_subscriptions, [:named_table, :set, :public]},
    {:bacview_events, [:named_table, :set, :public]},
    {:bacview_validation_skip_modes, [:named_table, :set, :public]}
  ]

  describe "resolve_destination/1" do
    test "returns cached address" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        address = {{10, 0, 0, 1}, 47_808}
        :ets.insert(:bacview_devices, {7, %{id: 7, instance: 7, address: address}})

        assert {:ok, ^address} = Discovery.resolve_destination(7)
      end)
    end

    test "returns unknown_device when missing and probe fails" do
      previous = Application.get_env(:bacview, :device_iam_broadcast_probe)
      Application.put_env(:bacview, :device_iam_broadcast_probe, fn _id -> {:error, :no_iam} end)

      try do
        BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
          assert {:error, :unknown_device} = Discovery.resolve_destination(8)
        end)
      after
        if previous do
          Application.put_env(:bacview, :device_iam_broadcast_probe, previous)
        else
          Application.delete_env(:bacview, :device_iam_broadcast_probe)
        end
      end
    end

    test "uses broadcast probe address without requiring a stored device" do
      previous = Application.get_env(:bacview, :device_iam_broadcast_probe)
      address = {{192, 168, 10, 2}, 47_808}

      Application.put_env(:bacview, :device_iam_broadcast_probe, fn 55 ->
        iam = %BACnet.Protocol.Services.IAm{
          device: %ObjectIdentifier{type: :device, instance: 55},
          max_apdu: 1476,
          segmentation_supported: :no_segmentation,
          vendor_id: 1
        }

        {:ok, iam, address, nil, nil}
      end)

      try do
        BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
          assert {:ok, ^address} = Discovery.resolve_destination(55)
        end)
      after
        if previous do
          Application.put_env(:bacview, :device_iam_broadcast_probe, previous)
        else
          Application.delete_env(:bacview, :device_iam_broadcast_probe)
        end
      end
    end
  end

  describe "list_devices/0" do
    test "sorts by instance and tolerates partial maps without instance" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        :ets.insert(:bacview_devices, {30, %{id: 30, instance: 30}})
        :ets.insert(:bacview_devices, {1, %{id: 1}})
        :ets.insert(:bacview_devices, {10, %{id: 10, instance: 10}})

        assert Enum.map(Discovery.list_devices(), & &1.id) == [1, 10, 30]
      end)
    end
  end

  describe "cancel_scan/0" do
    test "removes all discovered devices" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        :ets.insert(:bacview_devices, {42, %{id: 42, instance: 42}})

        assert Discovery.cancel_scan() == :ok
        assert Discovery.list_devices() == []
      end)
    end
  end

  describe "clear_devices/0" do
    test "removes all discovered devices" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        :ets.insert(:bacview_devices, {42, %{id: 42, instance: 42}})

        assert Discovery.clear_devices() == :ok
        assert Discovery.list_devices() == []
      end)
    end

    test "purges associated scan caches and stops device sessions" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        device_id = 9_001_042
        object = %ObjectIdentifier{type: :analog_input, instance: 1}

        :ets.insert(:bacview_devices, {device_id, %{id: device_id, instance: device_id}})
        :ets.insert(:bacview_objects, {device_id, [%{type: :analog_input, instance: 1}]})

        :ets.insert(
          :bacview_properties,
          {{device_id, :analog_input, 1}, [%{property: :present_value}]}
        )

        :ets.insert(:bacview_hierarchy, {device_id, %{roots: [], empty?: true}})
        :ets.insert(:bacview_name_hierarchy, {device_id, %{split: nil, fingerprint: []}})
        :ets.insert(:bacview_validation_skip_modes, {{device_id, :analog_input, 1}, :value})

        assert {:ok, pid} = BacView.BACnet.DeviceSessionSupervisor.ensure_session(device_id)
        assert Process.alive?(pid)

        assert Discovery.clear_devices() == :ok

        assert Discovery.list_devices() == []
        assert :ets.lookup(:bacview_objects, device_id) == []
        assert :ets.lookup(:bacview_properties, {device_id, object.type, object.instance}) == []
        assert :ets.lookup(:bacview_hierarchy, device_id) == []
        assert :ets.lookup(:bacview_name_hierarchy, device_id) == []
        assert :ets.lookup(:bacview_validation_skip_modes, {device_id, :analog_input, 1}) == []
        refute Process.alive?(pid)
        assert BacView.BACnet.DeviceSessionSupervisor.session_pid(device_id) == nil
      end)
    end
  end

  describe "remove_device/1" do
    test "removes one device, its cache, and its session" do
      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        removed_id = 9_001_042
        kept_id = 9_001_043
        address = {{192, 168, 1, 10}, 47_808}

        :ets.insert(
          :bacview_devices,
          {removed_id, %{id: removed_id, instance: removed_id, address: address}}
        )

        :ets.insert(
          :bacview_devices,
          {kept_id, %{id: kept_id, instance: kept_id, address: address}}
        )

        :ets.insert(:bacview_objects, {removed_id, [%{type: :analog_input, instance: 1}]})
        :ets.insert(:bacview_objects, {kept_id, [%{type: :analog_value, instance: 2}]})

        :ets.insert(
          :bacview_properties,
          {{removed_id, :analog_input, 1}, [%{property: :present_value}]}
        )

        :ets.insert(
          :bacview_properties,
          {{kept_id, :analog_value, 2}, [%{property: :present_value}]}
        )

        :ets.insert(:bacview_hierarchy, {removed_id, %{roots: []}})
        :ets.insert(:bacview_hierarchy, {kept_id, %{roots: [:keep]}})
        :ets.insert(:bacview_name_hierarchy, {removed_id, %{split: nil}})
        :ets.insert(:bacview_name_hierarchy, {kept_id, %{split: :keep}})
        :ets.insert(:bacview_validation_skip_modes, {{removed_id, :analog_input, 1}, :value})
        :ets.insert(:bacview_validation_skip_modes, {{kept_id, :analog_value, 2}, true})

        assert {:ok, pid} = BacView.BACnet.DeviceSessionSupervisor.ensure_session(removed_id)
        assert Process.alive?(pid)

        assert Discovery.remove_device(removed_id) == :ok

        assert :ets.lookup(:bacview_devices, removed_id) == []
        assert :ets.lookup(:bacview_objects, removed_id) == []
        assert :ets.lookup(:bacview_properties, {removed_id, :analog_input, 1}) == []
        assert :ets.lookup(:bacview_hierarchy, removed_id) == []
        assert :ets.lookup(:bacview_name_hierarchy, removed_id) == []
        assert :ets.lookup(:bacview_validation_skip_modes, {removed_id, :analog_input, 1}) == []
        refute Process.alive?(pid)
        assert BacView.BACnet.DeviceSessionSupervisor.session_pid(removed_id) == nil

        assert {:ok, kept} = Discovery.get_device(kept_id)
        assert kept.instance == kept_id

        assert :ets.lookup(:bacview_objects, kept_id) == [
                 {kept_id, [%{type: :analog_value, instance: 2}]}
               ]

        assert :ets.lookup(:bacview_hierarchy, kept_id) == [{kept_id, %{roots: [:keep]}}]

        assert :ets.lookup(:bacview_validation_skip_modes, {kept_id, :analog_value, 2}) == [
                 {{kept_id, :analog_value, 2}, true}
               ]
      end)
    end

    test "drops the shared-destination cap when only one device remains on the address" do
      previous =
        Application.get_env(:bacview, :property_read_concurrency_enable_shared_reduction)

      Application.put_env(:bacview, :property_read_concurrency_enable_shared_reduction, true)

      on_exit(fn -> restore_enable_shared_reduction(previous) end)

      BacView.Test.BacnetEtsLock.with_tables(@clear_tables, fn ->
        address = {{192, 168, 8, 8}, 47_808}

        for id <- [11, 12] do
          :ets.insert(:bacview_devices, {
            id,
            %{
              id: id,
              instance: id,
              address: address,
              max_concurrency: 1,
              shared_destination?: true
            }
          })
        end

        :ets.insert(:bacview_device_share, {{:address, address}, MapSet.new([11, 12])})

        assert Discovery.remove_device(11) == :ok

        assert :ets.lookup(:bacview_devices, 11) == []
        assert {:ok, kept} = Discovery.get_device(12)
        refute Map.has_key?(kept, :max_concurrency)
        refute Map.has_key?(kept, :shared_destination?)
      end)
    end
  end

  describe "shared destination max_concurrency" do
    setup do
      previous =
        Application.get_env(:bacview, :property_read_concurrency_enable_shared_reduction)

      Application.put_env(:bacview, :property_read_concurrency_enable_shared_reduction, true)

      # Create under BacnetEtsOwner - never :ets.new from the test process.
      BacView.Test.BacnetEtsLock.reset_tables!([:bacview_devices, :bacview_device_share])

      Discovery.set_acceptance_filters(low_limit: nil, high_limit: nil, vendor_id: nil)

      on_exit(fn ->
        restore_enable_shared_reduction(previous)
        Discovery.set_acceptance_filters(low_limit: nil, high_limit: nil, vendor_id: nil)
        BacView.Test.BacnetEtsLock.reset_tables!([:bacview_devices, :bacview_device_share])
      end)

      {:ok, iam: elem(IAmCollector.parse_iam(@iam_apdu), 1)}
    end

    test "does not set max_concurrency when only I-Am UDP source is shared (BBMD)", %{iam: iam} do
      # Who-Is via BBMD: every I-Am arrives from the BBMD IP, but each device has
      # its own BACnet/IP address for subsequent requests.
      bbmd_source = {{192, 168, 100, 31}, 47_808}
      iam_100 = %{iam | device: %{iam.device | instance: 100}}
      iam_200 = %{iam | device: %{iam.device | instance: 200}}

      Discovery.upsert_iam_device(iam_100, {{192, 168, 100, 111}, 47_808}, nil, bbmd_source)
      Discovery.upsert_iam_device(iam_200, {{192, 168, 100, 112}, 47_808}, nil, bbmd_source)

      assert {:ok, device_100} = Discovery.get_device(100)
      assert {:ok, device_200} = Discovery.get_device(200)
      refute Map.has_key?(device_100, :max_concurrency)
      refute Map.has_key?(device_200, :max_concurrency)
      refute Map.get(device_100, :shared_destination?)
    end

    test "sets max_concurrency to 1 when multiple devices share a request destination", %{
      iam: iam
    } do
      gateway = {{10, 0, 0, 1}, 47_808}
      iam_100 = %{iam | device: %{iam.device | instance: 100}}
      iam_200 = %{iam | device: %{iam.device | instance: 200}}

      Discovery.upsert_iam_device(iam_100, gateway)
      Discovery.upsert_iam_device(iam_200, gateway)

      assert {:ok, %{max_concurrency: 1, shared_destination?: true}} = Discovery.get_device(100)
      assert {:ok, %{max_concurrency: 1, shared_destination?: true}} = Discovery.get_device(200)
      assert Discovery.shared_destination?(gateway)
    end

    test "clears max_concurrency when only one device remains on a destination", %{iam: iam} do
      gateway = {{10, 0, 0, 1}, 47_808}
      iam_100 = %{iam | device: %{iam.device | instance: 100}}
      iam_200 = %{iam | device: %{iam.device | instance: 200}}

      Discovery.upsert_iam_device(iam_100, gateway)
      Discovery.upsert_iam_device(iam_200, gateway)

      :ets.delete_all_objects(:bacview_devices)
      Discovery.upsert_iam_device(iam_100, gateway)

      assert {:ok, device} = Discovery.get_device(100)
      refute Map.has_key?(device, :max_concurrency)
      refute Map.get(device, :shared_destination?)
    end

    test "does not set max_concurrency for distinct destinations", %{iam: iam} do
      iam_100 = %{iam | device: %{iam.device | instance: 100}}
      iam_200 = %{iam | device: %{iam.device | instance: 200}}

      Discovery.upsert_iam_device(iam_100, {{10, 0, 0, 5}, 47_808})
      Discovery.upsert_iam_device(iam_200, {{10, 0, 0, 6}, 47_808})

      assert {:ok, device_100} = Discovery.get_device(100)
      assert {:ok, device_200} = Discovery.get_device(200)
      refute Map.has_key?(device_100, :max_concurrency)
      refute Map.has_key?(device_200, :max_concurrency)
    end
  end

  describe "upsert_iam_device/2" do
    setup do
      BacView.Test.BacnetEtsLock.reset_tables!([:bacview_devices])

      Discovery.set_acceptance_filters(low_limit: nil, high_limit: nil, vendor_id: nil)
      previous_scan = Settings.get().scan_on_online
      assert {:ok, _settings} = Settings.update(scan_on_online: false)

      on_exit(fn ->
        _restore = Settings.update(scan_on_online: previous_scan)
        Discovery.set_acceptance_filters(low_limit: nil, high_limit: nil, vendor_id: nil)
        BacView.Test.BacnetEtsLock.reset_tables!([:bacview_devices])
      end)

      {:ok, iam: elem(IAmCollector.parse_iam(@iam_apdu), 1), address: {{10, 0, 0, 42}, 47_808}}
    end

    test "creates a discovered device on first I-Am", %{iam: iam, address: address} do
      assert %{
               status: :discovered,
               id: 42,
               name: nil,
               loaded_at: nil,
               address_label: "10.0.0.42:47808"
             } =
               Discovery.upsert_iam_device(iam, address)

      assert {:ok, %{status: :discovered}} = Discovery.get_device(42)
    end

    test "stores MS/TP MAC addresses as integer destinations", %{iam: iam} do
      assert %{status: :discovered, address: 42, ip: nil, port: nil, address_label: "42"} =
               Discovery.upsert_iam_device(iam, 42)

      assert {:ok, %{address: 42, address_label: "42"}} = Discovery.get_device(42)
    end

    test "keeps loaded status when the same MS/TP device sends another I-Am", %{iam: iam} do
      loaded_at = ~U[2026-01-15 12:00:00Z]
      mstp_address = 42

      :ets.insert(:bacview_devices, {
        42,
        %{
          id: 42,
          instance: 42,
          address: mstp_address,
          ip: nil,
          port: nil,
          address_label: "42",
          status: :loaded,
          name: "AHU-1",
          object_count: 12,
          loaded_at: loaded_at,
          discovered_at: loaded_at
        }
      })

      assert %{status: :loaded, address: 42, name: "AHU-1"} =
               Discovery.upsert_iam_device(iam, mstp_address)
    end

    test "keeps loaded status when the same device sends another I-Am", %{
      iam: iam,
      address: address
    } do
      loaded_at = ~U[2026-01-15 12:00:00Z]

      :ets.insert(:bacview_devices, {
        42,
        %{
          id: 42,
          instance: 42,
          address: address,
          ip: "10.0.0.42",
          port: 47_808,
          status: :loaded,
          name: "AHU-1",
          object_count: 12,
          loaded_at: loaded_at,
          discovered_at: loaded_at
        }
      })

      assert %{status: :loaded, name: "AHU-1", object_count: 12, loaded_at: ^loaded_at} =
               Discovery.upsert_iam_device(iam, address)

      assert {:ok, %{status: :loaded, name: "AHU-1", object_count: 12, loaded_at: ^loaded_at}} =
               Discovery.get_device(42)
    end

    test "resets to discovered when the source address changes", %{iam: iam, address: address} do
      loaded_at = ~U[2026-01-15 12:00:00Z]

      :ets.insert(:bacview_devices, {
        42,
        %{
          id: 42,
          instance: 42,
          address: address,
          ip: "10.0.0.42",
          port: 47_808,
          status: :loaded,
          name: "AHU-1",
          object_count: 12,
          loaded_at: loaded_at,
          discovered_at: loaded_at
        }
      })

      new_address = {{10, 0, 0, 99}, 47_808}

      assert %{status: :discovered, name: nil, object_count: nil, loaded_at: nil} =
               Discovery.upsert_iam_device(iam, new_address)

      assert {:ok, %{status: :discovered, address: ^new_address}} = Discovery.get_device(42)
    end

    test "does not crash when scan_on_online is enabled for a new device", %{
      iam: iam,
      address: address
    } do
      previous = Settings.get().scan_on_online

      on_exit(fn ->
        _result = Settings.update(scan_on_online: previous)
      end)

      assert {:ok, _} = Settings.update(scan_on_online: true)

      assert %{status: :discovered, id: 42} = Discovery.upsert_iam_device(iam, address)
      # Task may start DeviceSession.load; without stack/session this is a no-op error path.
      Process.sleep(20)
      assert {:ok, %{status: :discovered}} = Discovery.get_device(42)
    end

    test "scan_on_online does not wait on a session that is already scanning", %{
      iam: iam,
      address: address
    } do
      previous = Settings.get().scan_on_online

      on_exit(fn ->
        _result = Settings.update(scan_on_online: previous)
      end)

      assert {:ok, _settings} = Settings.update(scan_on_online: true)

      device_id = 3_000_000 + rem(System.unique_integer([:positive]), 100_000)
      iam = %{iam | device: %{iam.device | instance: device_id}}
      blocker = block_device_session(device_id)

      task = Task.async(fn -> Discovery.upsert_iam_device(iam, address) end)

      assert %{id: ^device_id, status: :discovered} = Task.await(task, 1_000)
      assert_receive :loading_probed
      assert {:ok, %{status: :discovered}} = Discovery.get_device(device_id)
      send(blocker, :stop)
    end

    test "scan_on_online does not probe a session already marked loading", %{address: address} do
      previous = Settings.get().scan_on_online

      on_exit(fn ->
        _result = Settings.update(scan_on_online: previous)
      end)

      assert {:ok, _settings} = Settings.update(scan_on_online: true)

      device_id = 3_100_000 + rem(System.unique_integer([:positive]), 100_000)
      blocker = block_device_session(device_id)

      :ets.insert(:bacview_devices, {
        device_id,
        %{
          id: device_id,
          instance: device_id,
          address: address,
          status: :loading
        }
      })

      assert :ok = Discovery.maybe_scan_device_online(device_id)
      refute_receive :loading_probed, 0
      send(blocker, :stop)
    end

    test "ensure_discovered_device probes Who-Is/I-Am for unknown devices", %{
      address: address,
      iam: iam
    } do
      object = %ObjectIdentifier{type: :device, instance: 42}

      install_iam_probe(fn instance, probe_address ->
        assert instance == 42
        assert probe_address == address
        {:ok, iam, address, nil, nil}
      end)

      assert {:ok, %{id: 42, status: :discovered, vendor_id: 999, address: ^address}} =
               Discovery.ensure_discovered_device(object, address)

      assert {:ok, %{id: 42, vendor_id: 999}} = Discovery.get_device(42)

      # Second call for a known device is a no-op refresh (no Who-Is).
      assert {:ok, %{id: 42}} = Discovery.ensure_discovered_device(object, address)
    end

    test "ensure_discovered_device refreshes address when source changes", %{
      address: address
    } do
      object = %ObjectIdentifier{type: :device, instance: 88}
      new_address = {{10, 0, 0, 99}, 47_808}

      # Known device - no Who-Is probe required.
      loaded_at = ~U[2026-01-15 12:00:00Z]

      :ets.insert(:bacview_devices, {
        88,
        %{
          id: 88,
          instance: 88,
          address: address,
          ip: "10.0.0.42",
          port: 47_808,
          address_label: "10.0.0.42:47808",
          object: object,
          status: :loaded,
          name: "Controller",
          object_count: 3,
          loaded_at: loaded_at,
          discovered_at: loaded_at
        }
      })

      assert {:ok,
              %{
                id: 88,
                address: ^new_address,
                status: :loaded,
                name: "Controller",
                object_count: 3
              }} =
               Discovery.ensure_discovered_device(object, new_address)

      assert {:ok, %{address: ^new_address, status: :loaded}} = Discovery.get_device(88)
    end

    test "upsert_iam_device ignores new devices outside vendor filter", %{
      iam: iam,
      address: address
    } do
      Discovery.set_acceptance_filters(vendor_id: 222)
      # I-Am fixture vendor is 999
      assert is_nil(Discovery.upsert_iam_device(iam, address))
      assert :error = Discovery.get_device(42)
    end

    test "upsert_iam_device ignores new devices outside device-ID range", %{
      iam: iam,
      address: address
    } do
      Discovery.set_acceptance_filters(low_limit: 100, high_limit: 200)
      assert is_nil(Discovery.upsert_iam_device(iam, address))
      assert :error = Discovery.get_device(42)
    end

    test "upsert_iam_device still updates existing devices outside filters", %{
      iam: iam,
      address: address
    } do
      assert %{status: :discovered} = Discovery.upsert_iam_device(iam, address)
      Discovery.set_acceptance_filters(vendor_id: 222)

      assert %{status: :discovered, id: 42, vendor_id: 999} =
               Discovery.upsert_iam_device(iam, address)

      assert {:ok, %{id: 42}} = Discovery.get_device(42)
    end

    test "ensure_discovered_device rejects new devices outside device-ID range before Who-Is", %{
      address: address
    } do
      Discovery.set_acceptance_filters(low_limit: 1000, high_limit: 2000)
      object = %ObjectIdentifier{type: :device, instance: 77}

      install_iam_probe(fn _instance, _address ->
        flunk("Who-Is probe must not run when device-ID filter rejects")
      end)

      assert :error = Discovery.ensure_discovered_device(object, address)
      assert :error = Discovery.get_device(77)
    end

    test "ensure_discovered_device rejects unknown devices whose I-Am vendor fails filter", %{
      address: address,
      iam: iam
    } do
      Discovery.set_acceptance_filters(vendor_id: 222)
      object = %ObjectIdentifier{type: :device, instance: 42}

      install_iam_probe(fn _instance, _address ->
        {:ok, iam, address, nil, nil}
      end)

      assert :error = Discovery.ensure_discovered_device(object, address)
      assert :error = Discovery.get_device(42)
    end

    test "ensure_discovered_device still refreshes existing devices outside filters", %{
      address: address
    } do
      object = %ObjectIdentifier{type: :device, instance: 77}

      :ets.insert(:bacview_devices, {
        77,
        %{
          id: 77,
          instance: 77,
          address: address,
          ip: "10.0.0.42",
          port: 47_808,
          address_label: "10.0.0.42:47808",
          object: object,
          status: :discovered,
          name: nil,
          object_count: nil,
          loaded_at: nil,
          discovered_at: DateTime.utc_now()
        }
      })

      Discovery.set_acceptance_filters(vendor_id: 222, low_limit: 1, high_limit: 10)
      new_address = {{10, 0, 0, 55}, 47_808}

      assert {:ok, %{id: 77, address: ^new_address}} =
               Discovery.ensure_discovered_device(object, new_address)
    end
  end

  describe "accepts_new_device?/3" do
    test "accepts all when filters are empty" do
      filters = %{low_limit: nil, high_limit: nil, vendor_id: nil}
      assert Discovery.accepts_new_device?(42, 999, filters)
      assert Discovery.accepts_new_device?(0, nil, filters)
    end

    test "enforces vendor and device-ID range" do
      filters = %{low_limit: 10, high_limit: 100, vendor_id: 222}
      assert Discovery.accepts_new_device?(50, 222, filters)
      refute Discovery.accepts_new_device?(50, 999, filters)
      refute Discovery.accepts_new_device?(5, 222, filters)
      refute Discovery.accepts_new_device?(50, nil, filters)
    end
  end

  describe "parse_scan_params/1" do
    test "defaults timeout when omitted" do
      assert Discovery.parse_scan_params(%{}) == {:ok, [timeout: Discovery.default_timeout()]}
    end

    test "accepts custom timeout" do
      assert Discovery.parse_scan_params(%{"timeout_ms" => "2500"}) == {:ok, [timeout: 2500]}
    end

    test "rejects timeout below minimum on server" do
      assert Discovery.parse_scan_params(%{"timeout_ms" => "499"}) ==
               {:error, {:timeout_too_low, Discovery.min_timeout()}}
    end

    test "rejects invalid timeout" do
      assert Discovery.parse_scan_params(%{"timeout_ms" => "abc"}) == {:error, :invalid_timeout}
    end

    test "parses optional target IP for unicast Who-Is" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{"timeout_ms" => "1000", "target_ip" => "10.0.0.42"})

      assert Keyword.fetch!(opts, :timeout) == 1000
      assert Keyword.fetch!(opts, :destination) == [{{10, 0, 0, 42}, Settings.get().ipv4_port}]
    end

    test "keeps the router address and remote station separate for routed Who-Is" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{
                 "target_ip" => "10.0.0.42:47809",
                 "npci_source" => "77/00:2A"
               })

      assert opts[:destination] == [{{10, 0, 0, 42}, 47_809}]
      assert opts[:npci_destination] == %NpciTarget{net: 77, address: <<0, 42>>}
    end

    test "requires a transport target when specifying an NPCI source" do
      assert {:error, :npci_source_requires_target} =
               Discovery.parse_scan_params(%{"npci_source" => "77/42"})
    end

    test "parses target ip:port for unicast Who-Is" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{
                 "timeout_ms" => "1000",
                 "target_ip" => "192.168.1.101:47808"
               })

      assert Keyword.fetch!(opts, :destination) == [{{192, 168, 1, 101}, 47_808}]
    end

    test "parses a non-default target port" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{"target_ip" => "192.168.100.42:47809"})

      assert Keyword.fetch!(opts, :destination) == [{{192, 168, 100, 42}, 47_809}]
    end

    test "applies an explicit port to a target IP range" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{"target_ip" => "192.168.100.[31-32]:47809"})

      assert Keyword.fetch!(opts, :destination) == [
               {{192, 168, 100, 31}, 47_809},
               {{192, 168, 100, 32}, 47_809}
             ]
    end

    test "rejects an invalid target port" do
      assert Discovery.parse_scan_params(%{"target_ip" => "192.168.1.101:"}) ==
               {:error, :invalid_port}

      assert Discovery.parse_scan_params(%{"target_ip" => "192.168.100.42:abc"}) ==
               {:error, :invalid_port}
    end

    test "parses target IP octet range for multiple unicast Who-Is" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{
                 "timeout_ms" => "1000",
                 "target_ip" => "192.168.100.[31-35]"
               })

      assert Keyword.fetch!(opts, :timeout) == 1000

      port = Settings.get().ipv4_port

      assert Keyword.fetch!(opts, :destination) == [
               {{192, 168, 100, 31}, port},
               {{192, 168, 100, 32}, port},
               {{192, 168, 100, 33}, port},
               {{192, 168, 100, 34}, port},
               {{192, 168, 100, 35}, port}
             ]
    end

    test "rejects oversized target IP ranges" do
      assert Discovery.parse_scan_params(%{"target_ip" => "10.0.0.[0-300]"}) ==
               {:error, :invalid_host}

      assert Discovery.parse_scan_params(%{"target_ip" => "10.0.[0-255].[0-255]"}) ==
               {:error, {:too_many_targets, 256}}
    end

    test "ignores blank target IP" do
      assert Discovery.parse_scan_params(%{"timeout_ms" => "1000", "target_ip" => "  "}) ==
               {:ok, [timeout: 1000]}
    end

    test "rejects invalid target IP" do
      assert Discovery.parse_scan_params(%{"target_ip" => "not-an-ip"}) == {:error, :invalid_host}
    end

    test "parses optional device ID range for Who-Is" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{
                 "timeout_ms" => "1000",
                 "device_id_low" => "100",
                 "device_id_high" => "200"
               })

      assert Keyword.fetch!(opts, :timeout) == 1000
      assert Keyword.fetch!(opts, :low_limit) == 100
      assert Keyword.fetch!(opts, :high_limit) == 200
      refute Keyword.has_key?(opts, :vendor_id)
    end

    test "ignores blank device ID range fields" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{
                 "device_id_low" => " ",
                 "device_id_high" => ""
               })

      refute Keyword.has_key?(opts, :low_limit)
      refute Keyword.has_key?(opts, :high_limit)
    end

    test "rejects invalid device ID values" do
      assert Discovery.parse_scan_params(%{"device_id_low" => "abc"}) ==
               {:error, :invalid_device_id}

      assert Discovery.parse_scan_params(%{"device_id_high" => "5000000"}) ==
               {:error, :invalid_device_id}
    end

    test "rejects device ID range when low exceeds high" do
      assert Discovery.parse_scan_params(%{"device_id_low" => "500", "device_id_high" => "100"}) ==
               {:error, :invalid_device_range}
    end

    test "parses optional vendor ID filter" do
      assert {:ok, opts} =
               Discovery.parse_scan_params(%{"vendor_id" => "5"})

      assert Keyword.fetch!(opts, :vendor_id) == 5
    end

    test "ignores blank vendor ID" do
      assert {:ok, opts} = Discovery.parse_scan_params(%{"vendor_id" => "  "})
      refute Keyword.has_key?(opts, :vendor_id)
    end

    test "rejects invalid vendor ID" do
      assert Discovery.parse_scan_params(%{"vendor_id" => "70000"}) ==
               {:error, :invalid_vendor_id}
    end
  end

  defp block_device_session(device_id) do
    parent = self()

    blocker =
      spawn(fn ->
        case Registry.register(BacView.BACnet.DeviceRegistry, device_id, nil) do
          {:ok, _owner} ->
            send(parent, :session_blocked)
            block_device_session_loop(parent)

          {:error, reason} ->
            send(parent, {:session_register_failed, reason})
        end
      end)

    on_exit(fn ->
      if Process.alive?(blocker), do: send(blocker, :stop)
    end)

    assert_receive :session_blocked, 1_000
    blocker
  end

  defp block_device_session_loop(parent) do
    receive do
      {:"$gen_call", _from, :loading?} ->
        send(parent, :loading_probed)
        block_device_session_loop(parent)

      :stop ->
        :ok
    end
  end

  defp install_iam_probe(fun) when is_function(fun, 2) do
    previous = Application.get_env(:bacview, :device_iam_probe)
    Application.put_env(:bacview, :device_iam_probe, fun)

    on_exit(fn ->
      if previous do
        Application.put_env(:bacview, :device_iam_probe, previous)
      else
        Application.delete_env(:bacview, :device_iam_probe)
      end
    end)
  end

  defp restore_enable_shared_reduction(nil),
    do: Application.delete_env(:bacview, :property_read_concurrency_enable_shared_reduction)

  defp restore_enable_shared_reduction(value),
    do: Application.put_env(:bacview, :property_read_concurrency_enable_shared_reduction, value)
end
