defmodule BacViewWeb.DeviceServicesHandlers do
  @moduledoc false

  alias BacView.BACnet.DeviceServices
  alias BacView.BACnet.DeviceSession
  alias BacView.BACnet.Discovery
  alias BacView.BACnet.Protocol.ErrorMessage
  alias BacViewWeb.DeviceList
  alias BacViewWeb.LiveFlash

  @device_service_events ~w(
    toggle_device_services_menu
    close_device_services_menu
    open_device_service_modal
    open_selected_device_service_modal
    close_device_service_modal
    device_service_form_change
    execute_device_service
    scan_device
    scan_selected_devices
    open_remove_device_modal
    open_remove_selected_devices_modal
    close_remove_device_modal
    confirm_remove_devices
    toggle_device_selection
    toggle_select_all_devices
    clear_device_selection
  )

  @spec device_service_events() :: [String.t()]
  def device_service_events(), do: @device_service_events

  @spec init_assigns(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def init_assigns(socket) do
    socket
    |> Phoenix.Component.assign(:device_service_menu, nil)
    |> Phoenix.Component.assign(:device_service_modal, nil)
    |> Phoenix.Component.assign(:remove_device_modal, nil)
    |> Phoenix.Component.assign(:device_service_busy, false)
    |> Phoenix.Component.assign(:selected_device_ids, MapSet.new())
    |> Phoenix.Component.assign(:device_scan_batch, nil)
  end

  @spec handle_event(String.t(), map(), Phoenix.LiveView.Socket.t()) ::
          {:noreply, Phoenix.LiveView.Socket.t()} | :not_handled
  def handle_event("toggle_device_services_menu", params, socket) do
    device_id = device_id_from_params!(params)

    menu =
      case socket.assigns.device_service_menu do
        %{device_id: ^device_id} -> nil
        _handle_event -> %{device_id: device_id}
      end

    {:noreply,
     socket
     |> Phoenix.Component.assign(:device_service_menu, menu)
     |> Phoenix.Component.assign(:device_service_modal, nil)}
  end

  def handle_event("close_device_services_menu", _params, socket) do
    {:noreply, Phoenix.Component.assign(socket, :device_service_menu, nil)}
  end

  def handle_event("open_device_service_modal", params, socket) do
    service = Map.fetch!(params, "service")
    device_id = device_id_from_params!(params)
    modal = build_modal(service, device_id)

    {:noreply,
     socket
     |> Phoenix.Component.assign(:device_service_menu, nil)
     |> Phoenix.Component.assign(:remove_device_modal, nil)
     |> Phoenix.Component.assign(:device_service_modal, modal)}
  end

  def handle_event("open_selected_device_service_modal", %{"service" => service}, socket) do
    case ordered_selected_ids(socket) do
      [] ->
        {:noreply, socket}

      device_ids ->
        modal = build_modal(service, device_ids)

        {:noreply,
         socket
         |> Phoenix.Component.assign(:device_service_menu, nil)
         |> Phoenix.Component.assign(:remove_device_modal, nil)
         |> Phoenix.Component.assign(:device_service_modal, modal)}
    end
  end

  def handle_event("open_selected_device_service_modal", _params, socket) do
    {:noreply, socket}
  end

  def handle_event("close_device_service_modal", _params, socket) do
    {:noreply, Phoenix.Component.assign(socket, :device_service_modal, nil)}
  end

  def handle_event("device_service_form_change", %{"service" => params}, socket) do
    case socket.assigns.device_service_modal do
      %{form: form} = modal ->
        merged =
          form
          |> Map.merge(params)
          |> Map.drop(["_target"])

        {:noreply,
         Phoenix.Component.assign(socket, :device_service_modal, %{modal | form: merged})}

      _handle_event ->
        {:noreply, socket}
    end
  end

  def handle_event("execute_device_service", _params, socket) do
    case socket.assigns.device_service_modal do
      %{type: type, form: form} = modal ->
        case modal_device_ids(modal) do
          [] ->
            {:noreply, socket}

          device_ids ->
            socket = Phoenix.Component.assign(socket, :device_service_busy, true)
            parent = self()

            Task.start(fn ->
              results = Enum.map(device_ids, &run_service(type, &1, form))
              send(parent, {:device_service_complete, modal, results})
            end)

            {:noreply, socket}
        end

      _handle_event ->
        {:noreply, socket}
    end
  end

  def handle_event("scan_device", params, socket) do
    device_id = device_id_from_params!(params)
    start_device_scan(self(), device_id)

    {:noreply,
     socket
     |> Phoenix.Component.assign(:device_service_menu, nil)
     |> Phoenix.LiveView.put_flash(
       :info,
       BacViewWeb.GettextBackend.gt("Gerätescan gestartet.")
     )}
  end

  def handle_event("scan_selected_devices", _params, socket) do
    batch = current_scan_batch(socket)
    new_ids = Enum.reject(ordered_selected_ids(socket), &MapSet.member?(batch.pending, &1))

    case new_ids do
      [] ->
        {:noreply, socket}

      new_ids ->
        Enum.each(new_ids, &start_device_scan(self(), &1))

        batch = %{
          batch
          | pending: MapSet.union(batch.pending, MapSet.new(new_ids))
        }

        {:noreply,
         socket
         |> Phoenix.Component.assign(:device_service_menu, nil)
         |> Phoenix.Component.assign(:device_scan_batch, batch)
         |> Phoenix.LiveView.put_flash(:info, scan_started_message(length(new_ids)))}
    end
  end

  def handle_event("open_remove_device_modal", params, socket) do
    device_id = device_id_from_params!(params)

    {:noreply,
     socket
     |> Phoenix.Component.assign(:device_service_menu, nil)
     |> Phoenix.Component.assign(:device_service_modal, nil)
     |> Phoenix.Component.assign(:remove_device_modal, build_remove_modal(socket, [device_id]))}
  end

  def handle_event("open_remove_selected_devices_modal", _params, socket) do
    case ordered_selected_ids(socket) do
      [] ->
        {:noreply, socket}

      device_ids ->
        {:noreply,
         socket
         |> Phoenix.Component.assign(:device_service_menu, nil)
         |> Phoenix.Component.assign(:device_service_modal, nil)
         |> Phoenix.Component.assign(:remove_device_modal, build_remove_modal(socket, device_ids))}
    end
  end

  def handle_event("close_remove_device_modal", _params, socket) do
    {:noreply, Phoenix.Component.assign(socket, :remove_device_modal, nil)}
  end

  def handle_event("confirm_remove_devices", _params, socket) do
    case socket.assigns[:remove_device_modal] do
      %{device_ids: device_ids} when is_list(device_ids) and device_ids != [] ->
        remove_devices(socket, device_ids)

      _modal ->
        {:noreply, socket}
    end
  end

  def handle_event("toggle_device_selection", params, socket) do
    device_id = device_id_from_params!(params)
    selected = selected_ids(socket)

    selected =
      if MapSet.member?(selected, device_id) do
        MapSet.delete(selected, device_id)
      else
        MapSet.put(selected, device_id)
      end

    {:noreply, Phoenix.Component.assign(socket, :selected_device_ids, selected)}
  end

  def handle_event("toggle_select_all_devices", _params, socket) do
    visible = visible_device_ids(socket)
    visible_set = MapSet.new(visible)
    selected = selected_ids(socket)

    selected =
      if visible != [] and MapSet.subset?(visible_set, selected) do
        MapSet.difference(selected, visible_set)
      else
        MapSet.union(selected, visible_set)
      end

    {:noreply, Phoenix.Component.assign(socket, :selected_device_ids, selected)}
  end

  def handle_event("clear_device_selection", _params, socket) do
    {:noreply, Phoenix.Component.assign(socket, :selected_device_ids, MapSet.new())}
  end

  def handle_event(_event, _params, _socket), do: :not_handled

  @spec handle_info(
          {:device_service_complete, map(), term()}
          | {:device_scan_complete, integer(), term()},
          Phoenix.LiveView.Socket.t()
        ) ::
          {:noreply, Phoenix.LiveView.Socket.t()} | :not_handled
  def handle_info({:device_service_complete, modal, results}, socket) do
    socket =
      socket
      |> Phoenix.Component.assign(:device_service_busy, false)
      |> Phoenix.Component.assign(:device_service_modal, nil)
      |> Phoenix.Component.assign(:device_service_menu, nil)
      |> apply_service_results(modal, results)

    {:noreply, socket}
  end

  def handle_info({:device_scan_complete, device_id, result}, socket) do
    batch = current_scan_batch(socket)

    socket =
      if MapSet.member?(batch.pending, device_id) do
        batch = account_scan(batch, device_id, result)

        if MapSet.size(batch.pending) == 0 do
          socket
          |> Phoenix.Component.assign(:device_scan_batch, nil)
          |> flash_scan_batch(batch)
        else
          Phoenix.Component.assign(socket, :device_scan_batch, batch)
        end
      else
        flash_single_scan(socket, result)
      end

    {:noreply, socket}
  end

  def handle_info(_msg, _socket), do: :not_handled

  @doc false
  @spec start_device_scan(pid(), integer()) :: :ok
  def start_device_scan(parent, device_id) when is_pid(parent) and is_integer(device_id) do
    Task.start(fn ->
      result =
        try do
          DeviceSession.reload(device_id)
        rescue
          exception -> {:error, exception}
        catch
          :exit, reason -> {:error, reason}
        end

      send(parent, {:device_scan_complete, device_id, result})
    end)

    :ok
  end

  defp build_modal(service, device_id) when is_integer(device_id) do
    build_modal(service, [device_id])
  end

  defp build_modal("dcc", device_ids) when is_list(device_ids) do
    service_modal(:dcc, device_ids, DeviceServices.default_dcc_form())
  end

  defp build_modal("reinitialize", device_ids) when is_list(device_ids) do
    service_modal(:reinitialize, device_ids, DeviceServices.default_reinitialize_form())
  end

  defp build_modal("time_sync", device_ids) when is_list(device_ids) do
    service_modal(:time_sync, device_ids, DeviceServices.default_time_sync_form())
  end

  defp build_modal(_service, device_ids) when is_list(device_ids) do
    build_modal("time_sync", device_ids)
  end

  defp service_modal(type, device_ids, form) do
    %{
      type: type,
      device_id: List.first(device_ids),
      device_ids: device_ids,
      form: form
    }
  end

  defp modal_device_ids(%{device_ids: device_ids}) when is_list(device_ids), do: device_ids
  defp modal_device_ids(%{device_id: device_id}) when is_integer(device_id), do: [device_id]
  defp modal_device_ids(_modal), do: []

  defp run_service(type, device_id, form) do
    result =
      try do
        execute_service(type, device_id, form)
      rescue
        exception -> {:error, exception}
      catch
        :exit, reason -> {:error, reason}
      end

    {device_id, result}
  end

  defp execute_service(:dcc, device_id, form),
    do: DeviceServices.device_communication_control(device_id, form)

  defp execute_service(:reinitialize, device_id, form),
    do: DeviceServices.reinitialize_device(device_id, form)

  defp execute_service(:time_sync, device_id, form),
    do: DeviceServices.send_time_synchronization(device_id, form)

  defp service_action(:dcc), do: :device_communication_control
  defp service_action(:reinitialize), do: :reinitialize_device
  defp service_action(:time_sync), do: :time_synchronization
  defp service_action(_dcc), do: :generic

  defp success_message(:dcc),
    do: BacViewWeb.GettextBackend.gt("Gerätekommunikation wurde gesteuert.")

  defp success_message(:reinitialize),
    do: BacViewWeb.GettextBackend.gt("Gerät wird neu initialisiert.")

  defp success_message(:time_sync),
    do: BacViewWeb.GettextBackend.gt("Zeitsynchronisation gesendet.")

  defp success_message(_dcc), do: BacViewWeb.GettextBackend.gt("Dienst ausgeführt.")

  defp multi_success_message(:time_sync, count) do
    BacViewWeb.GettextBackend.gt("Zeitsynchronisation an %{count} Geräte gesendet.", count: count)
  end

  defp multi_success_message(:dcc, count) do
    BacViewWeb.GettextBackend.gt("Gerätekommunikation für %{count} Geräte gesteuert.",
      count: count
    )
  end

  defp multi_success_message(:reinitialize, count) do
    BacViewWeb.GettextBackend.gt("%{count} Geräte werden neu initialisiert.", count: count)
  end

  defp multi_success_message(_type, count) do
    BacViewWeb.GettextBackend.gt("Dienst für %{count} Geräte ausgeführt.", count: count)
  end

  defp multi_partial_message(:time_sync, ok, failed) do
    BacViewWeb.GettextBackend.gt(
      "Zeitsynchronisation: %{ok} erfolgreich, %{failed} fehlgeschlagen.",
      ok: ok,
      failed: failed
    )
  end

  defp multi_partial_message(:dcc, ok, failed) do
    BacViewWeb.GettextBackend.gt(
      "Gerätekommunikation: %{ok} erfolgreich, %{failed} fehlgeschlagen.",
      ok: ok,
      failed: failed
    )
  end

  defp multi_partial_message(:reinitialize, ok, failed) do
    BacViewWeb.GettextBackend.gt(
      "Neuinitialisierung: %{ok} erfolgreich, %{failed} fehlgeschlagen.",
      ok: ok,
      failed: failed
    )
  end

  defp multi_partial_message(_type, ok, failed) do
    BacViewWeb.GettextBackend.gt(
      "Dienst: %{ok} erfolgreich, %{failed} fehlgeschlagen.",
      ok: ok,
      failed: failed
    )
  end

  defp apply_service_results(socket, modal, results) when is_list(results) do
    {ok_count, errors} = split_service_results(results)
    action = service_action(modal.type)

    cond do
      errors == [] and ok_count == 1 ->
        Phoenix.LiveView.put_flash(socket, :info, success_message(modal.type))

      errors == [] and ok_count > 1 ->
        Phoenix.LiveView.put_flash(socket, :info, multi_success_message(modal.type, ok_count))

      ok_count == 0 and length(errors) == 1 ->
        [{_device_id, reason}] = errors
        LiveFlash.put_error(socket, action, reason)

      errors != [] ->
        socket = log_action_errors(socket, action, errors)
        level = if(ok_count == 0, do: :error, else: :info)

        Phoenix.LiveView.put_flash(
          socket,
          level,
          multi_partial_message(modal.type, ok_count, length(errors))
        )

      true ->
        socket
    end
  end

  defp apply_service_results(socket, modal, :ok) do
    Phoenix.LiveView.put_flash(socket, :info, success_message(modal.type))
  end

  defp apply_service_results(socket, modal, {:error, reason}) do
    LiveFlash.put_error(socket, service_action(modal.type), reason)
  end

  defp apply_service_results(socket, _modal, _results), do: socket

  defp split_service_results(results) do
    Enum.reduce(results, {0, []}, fn
      {_device_id, :ok}, {ok_count, errors} ->
        {ok_count + 1, errors}

      {device_id, {:error, reason}}, {ok_count, errors} ->
        {ok_count, [{device_id, reason} | errors]}

      {device_id, other}, {ok_count, errors} ->
        {ok_count, [{device_id, other} | errors]}
    end)
  end

  defp build_remove_modal(socket, device_ids) do
    count = length(device_ids)
    {label, instance} = remove_modal_subject(socket, device_ids)

    %{
      device_ids: device_ids,
      count: count,
      label: label,
      instance: instance
    }
  end

  defp remove_modal_subject(socket, [device_id]) do
    device = find_assigned_device(socket, device_id)
    {stored_device_name(device), device_instance(device, device_id)}
  end

  defp remove_modal_subject(_socket, _device_ids), do: {nil, nil}

  defp find_assigned_device(socket, device_id) do
    current = socket.assigns[:device]

    if match?(%{id: ^device_id}, current) do
      current
    else
      Enum.find(assigned_devices(socket), &(&1.id == device_id))
    end
  end

  defp assigned_devices(socket) do
    case socket.assigns[:devices] do
      devices when is_list(devices) -> devices
      _devices -> []
    end
  end

  defp stored_device_name(%{name: name}) when is_binary(name) do
    case String.trim(name) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp stored_device_name(_device), do: nil

  defp device_instance(%{instance: instance}, _device_id) when is_integer(instance), do: instance
  defp device_instance(_device, device_id), do: device_id

  defp remove_devices(socket, device_ids) do
    Enum.each(device_ids, &Discovery.remove_device/1)

    socket =
      socket
      |> Phoenix.Component.assign(:device_service_menu, nil)
      |> Phoenix.Component.assign(:remove_device_modal, nil)
      |> drop_selected_ids(device_ids)
      |> forget_devices(device_ids)
      |> Phoenix.LiveView.put_flash(:info, remove_selected_message(length(device_ids)))
      |> maybe_leave_removed_device(device_ids)

    {:noreply, socket}
  end

  defp forget_devices(socket, device_ids) do
    id_set = MapSet.new(device_ids)

    case socket.assigns[:devices] do
      devices when is_list(devices) ->
        Phoenix.Component.assign(
          socket,
          :devices,
          Enum.reject(devices, &MapSet.member?(id_set, &1.id))
        )

      _devices ->
        socket
    end
  end

  defp drop_selected_ids(socket, device_ids) do
    remaining = MapSet.difference(selected_ids(socket), MapSet.new(device_ids))
    Phoenix.Component.assign(socket, :selected_device_ids, remaining)
  end

  defp maybe_leave_removed_device(socket, device_ids) do
    device_id = socket.assigns[:device_id]

    if socket.view == BacViewWeb.DeviceLive and is_integer(device_id) and device_id in device_ids do
      Phoenix.LiveView.push_navigate(socket, to: "/")
    else
      socket
    end
  end

  defp selected_ids(socket) do
    case socket.assigns[:selected_device_ids] do
      %MapSet{} = ids -> ids
      _ids -> MapSet.new()
    end
  end

  defp ordered_selected_ids(socket) do
    selected = selected_ids(socket)
    visible = visible_device_ids(socket)
    visible_selected = Enum.filter(visible, &MapSet.member?(selected, &1))

    hidden =
      selected
      |> MapSet.difference(MapSet.new(visible))
      |> MapSet.to_list()
      |> Enum.sort()

    visible_selected ++ hidden
  end

  defp visible_device_ids(socket) do
    devices = Map.get(socket.assigns, :devices, [])
    search = Map.get(socket.assigns, :device_search, "")
    vendor_names = Map.get(socket.assigns, :vendor_names, %{})
    sort_by = Map.get(socket.assigns, :device_sort_by)
    sort_dir = Map.get(socket.assigns, :device_sort_dir, :asc)
    locale = Map.get(socket.assigns, :locale, "de")
    locale_version = Map.get(socket.assigns, :locale_version, 0)

    devices
    |> DeviceList.list_devices(
      search,
      vendor_names,
      sort_by,
      sort_dir,
      :table,
      locale,
      locale_version
    )
    |> Enum.map(& &1.id)
  end

  defp current_scan_batch(socket) do
    case socket.assigns[:device_scan_batch] do
      %{pending: %MapSet{} = _pending, ok: ok, failed: failed, errors: errors} = batch
      when is_integer(ok) and is_integer(failed) and is_list(errors) ->
        batch

      _batch ->
        %{pending: MapSet.new(), ok: 0, failed: 0, errors: []}
    end
  end

  defp account_scan(batch, device_id, result) do
    pending = MapSet.delete(batch.pending, device_id)

    case result do
      {:ok, _loaded} ->
        %{batch | pending: pending, ok: batch.ok + 1}

      {:error, reason} ->
        %{
          batch
          | pending: pending,
            failed: batch.failed + 1,
            errors: [{device_id, reason} | batch.errors]
        }

      other ->
        %{
          batch
          | pending: pending,
            failed: batch.failed + 1,
            errors: [{device_id, other} | batch.errors]
        }
    end
  end

  defp flash_single_scan(socket, {:ok, _loaded}) do
    Phoenix.LiveView.put_flash(
      socket,
      :info,
      BacViewWeb.GettextBackend.gt("Gerätescan abgeschlossen.")
    )
  end

  defp flash_single_scan(socket, {:error, reason}) do
    LiveFlash.put_error(socket, :load_device, reason)
  end

  defp flash_single_scan(socket, other) do
    LiveFlash.put_error(socket, :load_device, other)
  end

  defp flash_scan_batch(socket, %{ok: ok, failed: 0}) when ok > 1 do
    Phoenix.LiveView.put_flash(
      socket,
      :info,
      BacViewWeb.GettextBackend.gt("Gerätescan für %{count} Geräte abgeschlossen.", count: ok)
    )
  end

  defp flash_scan_batch(socket, %{ok: 1, failed: 0}) do
    Phoenix.LiveView.put_flash(
      socket,
      :info,
      BacViewWeb.GettextBackend.gt("Gerätescan abgeschlossen.")
    )
  end

  defp flash_scan_batch(socket, %{ok: 0, failed: 1, errors: [{_device_id, reason} | _rest]}) do
    LiveFlash.put_error(socket, :load_device, reason)
  end

  defp flash_scan_batch(socket, %{ok: ok, failed: failed, errors: errors}) when failed > 0 do
    socket = log_action_errors(socket, :load_device, errors)
    level = if(ok == 0, do: :error, else: :info)

    Phoenix.LiveView.put_flash(
      socket,
      level,
      BacViewWeb.GettextBackend.gt(
        "Gerätescan: %{ok} erfolgreich, %{failed} fehlgeschlagen.",
        ok: ok,
        failed: failed
      )
    )
  end

  defp flash_scan_batch(socket, _batch), do: socket

  defp scan_started_message(1) do
    BacViewWeb.GettextBackend.gt("Gerätescan gestartet.")
  end

  defp scan_started_message(count) do
    BacViewWeb.GettextBackend.gt("Gerätescan für %{count} Geräte gestartet.", count: count)
  end

  defp remove_selected_message(1) do
    BacViewWeb.GettextBackend.gt("Gerät aus der Liste entfernt.")
  end

  defp remove_selected_message(count) do
    BacViewWeb.GettextBackend.gt("%{count} Geräte aus der Liste entfernt.", count: count)
  end

  defp log_action_errors(socket, action, errors) do
    Enum.reduce(errors, socket, fn {_device_id, reason}, socket ->
      Phoenix.LiveView.push_event(socket, "log_error", %{
        "action" => Atom.to_string(action),
        "message" => ErrorMessage.for_action(action, reason),
        "detail" => ErrorMessage.detail(reason)
      })
    end)
  end

  defp device_id_from_params!(params) do
    id =
      Map.get(params, "device_id") ||
        Map.get(params, "device-id") ||
        raise ArgumentError, "missing device_id in #{inspect(params)}"

    normalize_device_id!(id)
  end

  defp normalize_device_id!(id) when is_integer(id), do: id

  defp normalize_device_id!(id) when is_binary(id), do: String.to_integer(id)
end
