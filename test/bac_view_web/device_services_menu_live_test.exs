defmodule BacViewWeb.DeviceServicesMenuLiveTest do
  use BacViewWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  @device %{
    id: 42,
    instance: 42,
    address: {{192, 168, 1, 10}, 47_808},
    ip: "192.168.1.10",
    port: 47_808,
    max_apdu: 480,
    segmentation: 0,
    vendor_id: 5,
    object: %BACnet.Protocol.ObjectIdentifier{type: :device, instance: 42},
    status: :discovered,
    object_count: nil,
    name: "Test Device",
    loaded_at: nil,
    discovered_at: DateTime.utc_now()
  }

  setup do
    unless :ets.whereis(:bacview_devices) != :undefined do
      :ets.new(:bacview_devices, [:named_table, :set, :public, read_concurrency: true])
    end

    :ets.insert(:bacview_devices, {42, @device})

    on_exit(fn ->
      if :ets.whereis(:bacview_devices) != :undefined do
        :ets.delete_all_objects(:bacview_devices)
      end
    end)

    :ok
  end

  test "toggle via event params opens menu", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    html = render_click(view, "toggle_device_services_menu", %{"device_id" => "42"})

    assert html =~ "device-services-menu-42"
  end

  test "toggle opens device services menu on dashboard", %{conn: conn} do
    {:ok, view, html} = live(conn, ~p"/")

    assert html =~ "device-services-trigger-42"
    refute has_element?(view, "#device-services-menu-42")

    html = view |> element("#device-services-trigger-42") |> render_click()

    assert html =~ "device-services-menu-42"
    assert html =~ "Zeitsynchronisation"
    assert has_element?(view, "#device-services-scan-42")
    assert html =~ "Gerät scannen"
  end

  test "toggle closes device services menu on second click", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-services-trigger-42") |> render_click()
    assert has_element?(view, "#device-services-menu-42")

    view |> element("#device-services-trigger-42") |> render_click()
    refute has_element?(view, "#device-services-menu-42")
  end

  test "scan device from dashboard menu closes menu and starts scan", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-services-trigger-42") |> render_click()
    assert has_element?(view, "#device-services-scan-42")

    html = view |> element("#device-services-scan-42") |> render_click()

    refute has_element?(view, "#device-services-menu-42")
    assert html =~ "Gerätescan gestartet."
  end

  test "remove device from the dashboard menu drops only that device", %{conn: conn} do
    other = Map.merge(@device, %{id: 43, instance: 43, name: "Other Device"})
    :ets.insert(:bacview_devices, {43, other})

    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-services-trigger-42") |> render_click()
    assert has_element?(view, "#device-services-remove-42", "Aus der Liste entfernen")
    refute has_element?(view, "#device-services-remove-42[data-confirm]")

    view |> element("#device-services-remove-42") |> render_click()

    assert has_element?(view, "#remove-device-modal")
    assert has_element?(view, "#remove-device-subject", "Test Device")

    assert has_element?(
             view,
             "#remove-device-message",
             "Das Gerät im Netzwerk bleibt unverändert."
           )

    refute has_element?(view, "#device-services-menu-42")
    assert has_element?(view, "#device-card-42")
    assert :ets.lookup(:bacview_devices, 42) != []

    view |> element("#remove-device-cancel") |> render_click()
    refute has_element?(view, "#remove-device-modal")
    assert has_element?(view, "#device-card-42")

    view |> element("#device-services-trigger-42") |> render_click()
    view |> element("#device-services-remove-42") |> render_click()

    render_click(view, "global_keydown", %{
      "key" => "Escape",
      "code" => "Escape",
      "shift" => false
    })

    refute has_element?(view, "#remove-device-modal")
    assert :ets.lookup(:bacview_devices, 42) != []

    view |> element("#device-services-trigger-42") |> render_click()
    view |> element("#device-services-remove-42") |> render_click()
    html = view |> element("#remove-device-confirm") |> render_click()

    refute has_element?(view, "#device-card-42")
    assert has_element?(view, "#device-card-43")
    refute has_element?(view, "#remove-device-modal")
    assert html =~ "Gerät aus der Liste entfernt."
    assert :ets.lookup(:bacview_devices, 42) == []
    assert :ets.lookup(:bacview_devices, 43) != []
  end

  test "table selection scans, synchronizes, and removes the selected devices", %{conn: conn} do
    other = Map.merge(@device, %{id: 43, instance: 43, name: "Other Device"})
    :ets.insert(:bacview_devices, {43, other})

    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-view-table") |> render_click()

    assert has_element?(view, "#device-select-all")
    refute has_element?(view, "#device-selection-bar")

    view |> element("#device-select-cell-42") |> render_click()
    assert has_element?(view, "#device-row-42.bac-row-selected")
    assert has_element?(view, "#device-selection-bar", "1 ausgewählt")

    view |> element("#device-select-all") |> render_click()
    assert has_element?(view, "#device-row-43.bac-row-selected")
    assert has_element?(view, "#device-selection-bar", "2 ausgewählt")

    view |> element("#device-select-all") |> render_click()
    refute has_element?(view, "#device-selection-bar")
    refute has_element?(view, "#device-row-42.bac-row-selected")

    view |> element("#device-search") |> render_keyup(%{"value" => "Other"})
    refute has_element?(view, "#device-row-42")
    assert has_element?(view, "#device-row-43")

    view |> element("#device-select-all") |> render_click()
    assert has_element?(view, "#device-selection-bar", "1 ausgewählt")

    view |> element("#device-search") |> render_keyup(%{"value" => ""})
    assert has_element?(view, "#device-row-43.bac-row-selected")
    refute has_element?(view, "#device-row-42.bac-row-selected")
    assert has_element?(view, "#device-select-all[data-indeterminate=true]")

    view |> element("#device-selection-clear") |> render_click()
    refute has_element?(view, "#device-selection-bar")

    view |> element("#device-select-all") |> render_click()

    view |> element("#device-selection-time-sync") |> render_click()
    assert has_element?(view, "#device-service-modal", "Für 2 Geräte")
    assert has_element?(view, "#device-service-form")

    render_click(view, "close_device_service_modal", %{})
    refute has_element?(view, "#device-service-modal")

    view |> element("#device-selection-remove") |> render_click()

    assert has_element?(view, "#remove-device-modal")
    assert has_element?(view, "#remove-device-subject", "Für 2 Geräte")

    assert has_element?(
             view,
             "#remove-device-message",
             "Die Geräte im Netzwerk bleiben unverändert."
           )

    refute has_element?(view, "#device-selection-remove[data-confirm]")
    assert has_element?(view, "#device-row-42")

    html = view |> element("#remove-device-confirm") |> render_click()

    refute has_element?(view, "#device-row-42")
    refute has_element?(view, "#device-row-43")
    refute has_element?(view, "#device-selection-bar")
    assert html =~ "2 Geräte aus der Liste entfernt."
    assert :ets.lookup(:bacview_devices, 42) == []
    assert :ets.lookup(:bacview_devices, 43) == []
  end

  test "scanning the table selection starts one scan per device", %{conn: conn} do
    other = Map.merge(@device, %{id: 43, instance: 43, name: "Other Device"})
    :ets.insert(:bacview_devices, {43, other})

    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-view-table") |> render_click()
    view |> element("#device-select-all") |> render_click()

    html = view |> element("#device-selection-scan") |> render_click()

    assert html =~ "Gerätescan für 2 Geräte gestartet."
    refute has_element?(view, "#device-services-menu-42")
  end

  test "remove confirmation falls back to the device instance when the name is missing", %{
    conn: conn
  } do
    :ets.insert(:bacview_devices, {42, %{@device | name: nil}})

    {:ok, view, _html} = live(conn, ~p"/")

    view |> element("#device-services-trigger-42") |> render_click()
    view |> element("#device-services-remove-42") |> render_click()

    assert has_element?(view, "#remove-device-subject", "Gerät 42")
    assert :ets.lookup(:bacview_devices, 42) != []
  end

  test "remove device from the device page returns to the dashboard", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/devices/42")

    view |> element("#device-services-trigger-42") |> render_click()
    view |> element("#device-services-remove-42") |> render_click()
    assert has_element?(view, "#remove-device-modal")
    assert :ets.lookup(:bacview_devices, 42) != []

    render_click(view, "global_keydown", %{
      "key" => "Escape",
      "code" => "Escape",
      "shift" => false
    })

    refute has_element?(view, "#remove-device-modal")
    assert :ets.lookup(:bacview_devices, 42) != []

    view |> element("#device-services-trigger-42") |> render_click()
    view |> element("#device-services-remove-42") |> render_click()

    assert {:error, {:live_redirect, %{to: "/"}}} =
             view |> element("#remove-device-confirm") |> render_click()

    assert :ets.lookup(:bacview_devices, 42) == []
  end
end
