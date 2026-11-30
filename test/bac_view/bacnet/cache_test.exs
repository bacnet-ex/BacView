defmodule BacView.BACnet.CacheTest do
  use ExUnit.Case, async: true

  alias BacView.BACnet.Cache
  alias BacView.Test.BacnetEtsLock

  @tables [
    {:bacview_devices, [:named_table, :set, :public]},
    {:bacview_objects, [:named_table, :set, :public]},
    {:bacview_properties, [:named_table, :set, :public]},
    {:bacview_hierarchy, [:named_table, :set, :public]},
    {:bacview_subscriptions, [:named_table, :set, :public]},
    {:bacview_events, [:named_table, :set, :public]},
    {:bacview_validation_skip_modes, [:named_table, :set, :public]},
    {:bacview_cov_notification_log, [:named_table, :ordered_set, :public]},
    {:bacview_nc_recipients, [:named_table, :set, :public]}
  ]

  test "clear_all_device_data empties owned and related tables" do
    BacnetEtsLock.with_tables(@tables, fn ->
      :ets.insert(:bacview_devices, {1, %{id: 1, instance: 1}})
      :ets.insert(:bacview_objects, {1, []})
      :ets.insert(:bacview_properties, {{1, :analog_input, 1}, []})
      :ets.insert(:bacview_hierarchy, {1, %{}})
      :ets.insert(:bacview_subscriptions, {{1, :analog_input, 1, :present_value}, %{}})
      :ets.insert(:bacview_events, {{1, :analog_input, 1}, %{}})
      :ets.insert(:bacview_validation_skip_modes, {{1, :analog_input, 1}, true})
      :ets.insert(:bacview_cov_notification_log, {{1, -1, 1}, %{}})
      :ets.insert(:bacview_nc_recipients, {{1, 0}, %{}})

      assert Cache.clear_all_device_data() == :ok

      assert :ets.tab2list(:bacview_devices) == []
      assert :ets.tab2list(:bacview_objects) == []
      assert :ets.tab2list(:bacview_properties) == []
      assert :ets.tab2list(:bacview_hierarchy) == []
      assert :ets.tab2list(:bacview_subscriptions) == []
      assert :ets.tab2list(:bacview_events) == []
      assert :ets.tab2list(:bacview_validation_skip_modes) == []
      assert :ets.tab2list(:bacview_cov_notification_log) == []
      assert :ets.tab2list(:bacview_nc_recipients) == []
    end)
  end

  test "clear_device removes one device and leaves the other" do
    tables =
      @tables ++
        [
          {:bacview_name_hierarchy, [:named_table, :set, :public]},
          {:bacview_cov_notification_seq, [:named_table, :set, :public]},
          {:bacview_notification_log, [:named_table, :set, :public]},
          {:bacview_notification_seq, [:named_table, :set, :public]}
        ]

    BacnetEtsLock.with_tables(tables, fn ->
      :ets.insert(:bacview_devices, {1, %{id: 1}})
      :ets.insert(:bacview_devices, {2, %{id: 2}})
      :ets.insert(:bacview_objects, {1, []})
      :ets.insert(:bacview_objects, {2, [:keep]})
      :ets.insert(:bacview_properties, {{1, :analog_input, 1}, []})
      :ets.insert(:bacview_properties, {{2, :analog_input, 1}, [:keep]})
      :ets.insert(:bacview_hierarchy, {1, %{}})
      :ets.insert(:bacview_hierarchy, {2, %{keep: true}})
      :ets.insert(:bacview_name_hierarchy, {1, %{}})
      :ets.insert(:bacview_name_hierarchy, {2, %{keep: true}})
      :ets.insert(:bacview_subscriptions, {{1, :analog_input, 1, :present_value}, %{}})
      :ets.insert(:bacview_subscriptions, {{2, :analog_input, 1, :present_value}, %{keep: true}})
      :ets.insert(:bacview_events, {{1, :analog_input, 1}, %{}})
      :ets.insert(:bacview_events, {{2, :analog_input, 1}, %{keep: true}})
      :ets.insert(:bacview_validation_skip_modes, {{1, :analog_input, 1}, true})
      :ets.insert(:bacview_validation_skip_modes, {{2, :analog_input, 1}, :value})

      :ets.insert(
        :bacview_cov_notification_log,
        {{1, :analog_input, 1, :present_value, -1, 1}, %{}}
      )

      :ets.insert(
        :bacview_cov_notification_log,
        {{2, :analog_input, 1, :present_value, -1, 1}, %{keep: true}}
      )

      :ets.insert(:bacview_cov_notification_seq, {1, 4})
      :ets.insert(:bacview_cov_notification_seq, {2, 5})
      :ets.insert(:bacview_notification_log, {{1, -1, 1}, %{}})
      :ets.insert(:bacview_notification_log, {{2, -1, 1}, %{keep: true}})
      :ets.insert(:bacview_notification_seq, {1, 3})
      :ets.insert(:bacview_notification_seq, {2, 8})
      :ets.insert(:bacview_nc_recipients, {{1, 0}, %{}})
      :ets.insert(:bacview_nc_recipients, {{2, 0}, %{keep: true}})

      assert Cache.clear_device(1) == :ok

      assert :ets.lookup(:bacview_devices, 1) == []
      assert :ets.lookup(:bacview_devices, 2) == [{2, %{id: 2}}]
      assert :ets.lookup(:bacview_objects, 1) == []
      assert :ets.lookup(:bacview_objects, 2) == [{2, [:keep]}]
      assert :ets.lookup(:bacview_properties, {1, :analog_input, 1}) == []

      assert :ets.lookup(:bacview_properties, {2, :analog_input, 1}) == [
               {
                 {2, :analog_input, 1},
                 [:keep]
               }
             ]

      assert :ets.lookup(:bacview_hierarchy, 1) == []
      assert :ets.lookup(:bacview_hierarchy, 2) == [{2, %{keep: true}}]
      assert :ets.lookup(:bacview_name_hierarchy, 1) == []
      assert :ets.lookup(:bacview_name_hierarchy, 2) == [{2, %{keep: true}}]
      assert :ets.lookup(:bacview_subscriptions, {1, :analog_input, 1, :present_value}) == []

      assert :ets.lookup(:bacview_subscriptions, {2, :analog_input, 1, :present_value}) == [
               {{2, :analog_input, 1, :present_value}, %{keep: true}}
             ]

      assert :ets.lookup(:bacview_events, {1, :analog_input, 1}) == []

      assert :ets.lookup(:bacview_events, {2, :analog_input, 1}) == [
               {{2, :analog_input, 1}, %{keep: true}}
             ]

      assert :ets.lookup(:bacview_validation_skip_modes, {1, :analog_input, 1}) == []

      assert :ets.lookup(:bacview_validation_skip_modes, {2, :analog_input, 1}) == [
               {{2, :analog_input, 1}, :value}
             ]

      assert :ets.lookup(
               :bacview_cov_notification_log,
               {1, :analog_input, 1, :present_value, -1, 1}
             ) ==
               []

      assert :ets.lookup(
               :bacview_cov_notification_log,
               {2, :analog_input, 1, :present_value, -1, 1}
             ) ==
               [{{2, :analog_input, 1, :present_value, -1, 1}, %{keep: true}}]

      assert :ets.lookup(:bacview_cov_notification_seq, 1) == []
      assert :ets.lookup(:bacview_cov_notification_seq, 2) == [{2, 5}]
      assert :ets.lookup(:bacview_notification_log, {1, -1, 1}) == []
      assert :ets.lookup(:bacview_notification_log, {2, -1, 1}) == [{{2, -1, 1}, %{keep: true}}]
      assert :ets.lookup(:bacview_notification_seq, 1) == []
      assert :ets.lookup(:bacview_notification_seq, 2) == [{2, 8}]
      assert :ets.lookup(:bacview_nc_recipients, {1, 0}) == []
      assert :ets.lookup(:bacview_nc_recipients, {2, 0}) == [{{2, 0}, %{keep: true}}]
    end)
  end
end
