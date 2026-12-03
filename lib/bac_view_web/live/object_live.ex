defmodule BacViewWeb.ObjectLive do
  @moduledoc false
  use BacViewWeb, :live_view

  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.PriorityArray

  alias BacView.BACnet.ActiveAlarms
  alias BacView.BACnet.AlarmEvent
  alias BacView.BACnet.DeviceServices
  alias BacView.BACnet.DeviceSession
  alias BacView.BACnet.Discovery
  alias BacView.BACnet.FileTransfer
  alias BacView.BACnet.HierarchySplit
  alias BacView.BACnet.SubscriptionManager

  alias BacView.BACnet.Protocol.BinaryPV
  alias BacView.BACnet.Protocol.ComplexPropertyEditor
  alias BacView.BACnet.Protocol.ErrorMessage
  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.MultistateState
  alias BacView.BACnet.Protocol.PropertyDisplay
  alias BacView.BACnet.Protocol.PropertyFormatter
  alias BacView.BACnet.Protocol.PropertyReader
  alias BacView.BACnet.Protocol.PropertyWriter
  alias BacView.BACnet.Protocol.StatusFlagsParser
  alias BacView.BACnet.Protocol.TrendLogChart
  alias BacView.BACnet.Protocol.TrendLogExport
  alias BacView.BACnet.Protocol.TrendLogNavigation
  alias BacView.BACnet.Protocol.TrendLogReader
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  alias BacView.Text

  alias BacViewWeb.ActiveAlarmsAssigns
  alias BacViewWeb.ActiveAlarmsPopup
  alias BacViewWeb.ActiveCovSubscriptionsAssigns
  alias BacViewWeb.ActiveCovSubscriptionsPopup
  alias BacViewWeb.CovNotificationChartLive
  alias BacViewWeb.CovNotificationChartModal
  alias BacViewWeb.DeviceScanRecovery
  alias BacViewWeb.DeviceUrl
  alias BacViewWeb.LiveFlash
  alias BacViewWeb.LiveMailbox
  alias BacViewWeb.LogViewerLive
  alias BacViewWeb.LogViewerModal
  alias BacViewWeb.ObjectDetail
  alias BacViewWeb.ScheduleCalendarHandlers
  alias BacViewWeb.TrendLogChartModal
  alias BacViewWeb.WriteFormParams
  alias BacViewWeb.WritePropertyModal
  alias BacViewWeb.WriteWeeklyScheduleModal

  @impl true
  def mount(
        %{"device_id" => device_id_str, "type" => type_str, "instance" => instance_str},
        _session,
        socket
      ) do
    device_id = String.to_integer(device_id_str)

    with {:ok, type_atom} <- parse_type(type_str),
         {instance_int, ""} <- Integer.parse(instance_str) do
      object_id = %ObjectIdentifier{type: type_atom, instance: instance_int}

      case Discovery.get_device(device_id) do
        {:ok, device} ->
          if connected?(socket) do
            Phoenix.PubSub.subscribe(BacView.PubSub, "device:#{device_id}:cov")
            Phoenix.PubSub.subscribe(BacView.PubSub, "device:#{device_id}:alarms")
            Phoenix.PubSub.subscribe(BacView.PubSub, "device:#{device_id}:properties_progress")
            Phoenix.PubSub.subscribe(BacView.PubSub, "cov:updates")
            send(self(), :load_object)
          end

          {:ok,
           socket
           |> assign(:page_title, "#{type_atom}:#{instance_int}")
           |> assign(:device, device)
           |> assign(:device_id, device_id)
           |> assign(:object_id, object_id)
           |> assign(:object, nil)
           |> assign(:properties, [])
           |> assign(:unknown_properties, [])
           |> assign(:loading, true)
           |> assign(:properties_loading, true)
           |> assign(:properties_progress, nil)
           |> assign(:property_load_recovery, nil)
           |> assign(:pending_recovery_mode, nil)
           |> assign(:recovery_applied, nil)
           |> assign(:subscribed_keys, MapSet.new())
           |> assign(:subscriptions, [])
           |> assign(:cov_count, 0)
           |> assign(:cov_notifications, [])
           |> assign(:write_priority, PropertyWriter.default_priority())
           |> assign(:writing_property, nil)
           |> assign(:write_property_modal, nil)
           |> assign(:show_shortcuts, false)
           |> assign(:return_tab, DeviceUrl.normalize_tab(nil))
           |> assign(:return_alarm_view, DeviceUrl.normalize_alarm_view(nil))
           |> assign(:return_cov_view, DeviceUrl.normalize_cov_view(nil))
           |> assign(:return_hierarchy_view, DeviceUrl.normalize_hierarchy_view(nil))
           |> assign(:return_hierarchy_path, [])
           |> assign(:return_hierarchy_split, nil)
           |> assign(:objects_search, "")
           |> assign(:objects_type_filter, [])
           |> assign(:objects_status_filter, [])
           |> assign(:objects_sort_by, nil)
           |> assign(:objects_sort_dir, :asc)
           |> assign(:properties_sort_by, nil)
           |> assign(:properties_sort_dir, :asc)
           |> assign(:unknown_properties_sort_by, nil)
           |> assign(:unknown_properties_sort_dir, :asc)
           |> assign(:unknown_properties_editing, false)
           |> assign(:unknown_property_hex_keys, MapSet.new())
           |> assign(:property_hex_keys, MapSet.new())
           |> assign(:property_enum_free_keys, MapSet.new())
           |> assign(:trend_chart_modal_open, false)
           |> assign(:trend_chart_loading, false)
           |> assign(:trend_chart_error, nil)
           |> assign(:trend_chart_start, "")
           |> assign(:trend_chart_end, "")
           |> assign(:trend_chart_data, nil)
           |> assign(:trend_chart_all_records, [])
           |> assign(:trend_chart_has_data, false)
           |> assign(:trend_chart_record_count, 0)
           |> assign(:device_objects, cached_device_objects(device_id))
           |> assign(:object_nav_targets, [])
           |> assign(:object_nav_menu_open, false)
           |> assign(:alarm_tab_count, 0)
           |> assign(:alarm_summary, %{
             active_count: 0,
             unacknowledged_count: 0,
             highest_priority: nil
           })
           |> assign(:file_metadata, %{stream_access: true, file_size: nil, read_only: false})
           |> assign(:file_content, nil)
           |> assign(:file_transfer_busy, false)
           |> allow_upload(:bac_file_upload,
             accept: :any,
             max_entries: 1,
             max_file_size: 50_000_000,
             auto_upload: true
           )
           |> ActiveAlarmsAssigns.init()
           |> ActiveCovSubscriptionsAssigns.init()
           |> CovNotificationChartLive.init_assigns()
           |> LogViewerLive.init()
           |> refresh_cov_state()
           |> refresh_alarm_state()}

        :error ->
          {:ok,
           socket
           |> put_flash(:error, gt("Gerät nicht gefunden."))
           |> push_navigate(to: ~p"/")}
      end
    else
      _mount ->
        {:ok,
         socket
         |> put_flash(:error, gt("Ungültige Objekt-ID."))
         |> push_navigate(to: ~p"/")}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply,
     socket
     |> assign(:return_tab, DeviceUrl.normalize_tab(Map.get(params, "tab")))
     |> assign(:return_alarm_view, DeviceUrl.normalize_alarm_view(Map.get(params, "alarm_view")))
     |> assign(:return_cov_view, DeviceUrl.normalize_cov_view(Map.get(params, "cov_view")))
     |> assign(
       :return_hierarchy_view,
       DeviceUrl.normalize_hierarchy_view(Map.get(params, "hierarchy_view"))
     )
     |> assign(
       :return_hierarchy_path,
       DeviceUrl.normalize_hierarchy_path(Map.get(params, "h_path"))
     )
     |> assign(
       :return_hierarchy_split,
       DeviceUrl.normalize_hierarchy_split(Map.get(params, "h_split"))
     )
     |> assign(:objects_search, DeviceUrl.normalize_search(params["search"]))
     |> assign(:objects_type_filter, DeviceUrl.normalize_types(params["types"]))
     |> assign(:objects_status_filter, DeviceUrl.normalize_status(params["status"]))
     |> assign(:objects_sort_by, DeviceUrl.normalize_sort_column(params["sort"]))
     |> assign(:objects_sort_dir, DeviceUrl.normalize_sort_dir(params["dir"]))}
  end

  @impl true
  def handle_info({:log_entry, entry}, socket) do
    {:noreply, LogViewerLive.append_entry(socket, entry)}
  end

  def handle_info(:load_object, socket) do
    parent = self()
    device_id = socket.assigns.device_id
    object_id = socket.assigns.object_id

    Task.start(fn ->
      device_result = DeviceSession.load(device_id)
      props_result = DeviceSession.read_properties(device_id, object_id)
      send(parent, {:object_load_done, device_result, props_result})
    end)

    {:noreply, socket}
  end

  @impl true
  def handle_info({:object_load_done, device_result, props_result}, socket) do
    object =
      case device_result do
        {:ok, loaded} ->
          find_object_summary(loaded, socket.assigns.object_id)

        _load_object ->
          nil
      end

    object = refresh_object_from_properties(object, props_result)

    {properties, unknown_properties, properties_loading} =
      case props_result do
        {:ok, %{properties: properties, unknown_properties: unknown}} ->
          {PropertyWriter.enrich_properties(properties, object), unknown, false}

        {:error, _load_object} ->
          {[], [], false}
      end

    page_title =
      cond do
        object && object.name -> object.name
        object -> "#{object.type}:#{object.instance}"
        true -> socket.assigns.page_title
      end

    device_objects =
      case device_result do
        {:ok, loaded} -> loaded.objects
        _load_object -> socket.assigns.device_objects
      end

    file_metadata =
      if object && object.type == :file do
        FileTransfer.file_metadata(properties)
      else
        socket.assigns.file_metadata
      end

    socket =
      socket
      |> assign(:loading, false)
      |> assign(:object, Text.sanitize_object(object))
      |> assign(:properties, properties)
      |> assign(:unknown_properties, unknown_properties)
      |> assign(:unknown_properties_editing, false)
      |> assign(:unknown_property_hex_keys, MapSet.new())
      |> assign(:property_hex_keys, MapSet.new())
      |> assign(:property_enum_free_keys, MapSet.new())
      |> assign(:properties_loading, properties_loading)
      |> assign(:properties_progress, nil)
      |> assign(:page_title, page_title)
      |> assign(:device_objects, Enum.map(device_objects, &Text.sanitize_object/1))
      |> assign(:file_metadata, file_metadata)
      |> assign(:file_content, nil)
      |> assign_object_nav_targets(object, properties, device_objects)
      |> maybe_refresh_object_summary(properties, object)
      |> refresh_alarm_state()
      |> refresh_cov_state()
      |> refresh_alarm_popup()

    socket =
      case props_result do
        {:error, reason} ->
          socket
          |> assign(:property_load_recovery, DeviceSession.property_read_recovery(reason))
          |> LiveFlash.put_error(:load_properties, reason)

        _load_object ->
          assign(socket, :property_load_recovery, nil)
      end

    {:noreply, socket}
  end

  @impl true
  def handle_info({:file_read_complete, {:ok, %{data: data}}}, socket) do
    object = socket.assigns.object
    view = FileTransfer.content_view(data)

    file_content = %{
      data: data,
      filename: FileTransfer.download_filename(object.type, object.instance, view.printable),
      mime: FileTransfer.content_mime(view.printable),
      printable: view.printable,
      preview: view.preview,
      truncated: view.truncated,
      size: view.size
    }

    {:noreply,
     socket
     |> assign(:file_transfer_busy, false)
     |> assign(:file_content, file_content)
     |> put_flash(:info, gt("Datei erfolgreich gelesen."))}
  end

  def handle_info({:file_read_complete, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:file_transfer_busy, false)
     |> LiveFlash.put_error(:atomic_read_file, reason)}
  end

  def handle_info({:file_write_complete, :ok}, socket) do
    {:noreply,
     socket
     |> assign(:file_transfer_busy, false)
     |> put_flash(:info, gt("Datei erfolgreich geschrieben."))}
  end

  def handle_info({:file_write_complete, {:error, reason}}, socket) do
    {:noreply,
     socket
     |> assign(:file_transfer_busy, false)
     |> LiveFlash.put_error(:atomic_write_file, reason)}
  end

  @impl true
  def handle_info(:load_trend_chart, socket) do
    if socket.assigns.trend_chart_modal_open do
      parent = self()
      device_id = socket.assigns.device_id
      object_id = socket.assigns.object_id
      start_value = socket.assigns.trend_chart_start
      end_value = socket.assigns.trend_chart_end
      properties = socket.assigns.properties
      device_objects = socket.assigns.device_objects
      all_records = socket.assigns.trend_chart_all_records

      Task.start(fn ->
        result =
          load_trend_chart_data(
            device_id,
            object_id,
            start_value,
            end_value,
            properties,
            device_objects,
            all_records
          )

        send(parent, {:trend_chart_loaded, result})
      end)

      {:noreply, assign(socket, :trend_chart_loading, true)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:trend_chart_loaded, result}, socket) do
    socket = assign(socket, :trend_chart_loading, false)

    case result do
      {:ok,
       %{
         data: data,
         records: records,
         all_records: all_records,
         start_dt: start_dt,
         end_dt: end_dt
       }} ->
        {:noreply,
         socket
         |> assign(:trend_chart_data, data)
         |> assign(:trend_chart_all_records, all_records)
         |> assign(:trend_chart_start, TrendLogChart.to_form_value(start_dt))
         |> assign(:trend_chart_end, TrendLogChart.to_form_value(end_dt))
         |> assign(:trend_chart_has_data, chart_has_data?(data))
         |> assign(:trend_chart_record_count, length(records))
         |> assign(:trend_chart_error, nil)
         |> push_event("trend-chart:update", trend_chart_event_payload(data))}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:trend_chart_data, nil)
         |> assign(:trend_chart_has_data, false)
         |> assign(:trend_chart_record_count, 0)
         |> assign(
           :trend_chart_error,
           BacViewWeb.ErrorMessageText.format(
             reason,
             socket.assigns.locale,
             socket.assigns.locale_version
           )
         )
         |> push_event("trend-chart:update", %{series: [], scales: [], empty_label: nil})}
    end
  end

  @impl true
  def handle_info({:cov_update, update}, socket) do
    object = socket.assigns.object

    socket =
      if (object && object.type == update.type) and object.instance == update.instance do
        case update.property do
          :present_value ->
            present_prop = find_property(socket.assigns.properties, :present_value)
            coerced = PropertyFormatter.coerce_present_value(update.value, object, present_prop)

            socket
            |> assign(
              :object,
              Map.merge(object, %{
                present_value: coerced,
                present_value_formatted:
                  PropertyFormatter.format_present_value(coerced, object, present_prop),
                updated_at: update.at
              })
            )
            |> update_present_value_property(Map.put(update, :value, coerced))

          :status_flags ->
            flags = StatusFlagsParser.normalize(update.value)

            socket
            |> assign(
              :object,
              Map.merge(object, %{status_flags: flags, updated_at: update.at})
            )
            |> update_property_row(:status_flags, flags, update.at)
            |> sync_device_object_flags(object, flags, update.at)

          property ->
            properties =
              Enum.map(socket.assigns.properties, fn prop ->
                if prop.property == property do
                  refresh_property_value(prop, update.value, object, update.at)
                else
                  prop
                end
              end)

            socket
            |> assign(:properties, properties)
            |> maybe_refresh_object_summary(properties, object)
            |> then(fn s ->
              assign(
                s,
                :properties,
                PropertyReader.sync_input_present_value_writable(
                  s.assigns.properties,
                  s.assigns.object
                )
              )
            end)
        end
      else
        socket
      end

    {:noreply,
     socket
     |> refresh_cov_state()
     |> refresh_alarm_state()
     |> refresh_alarm_popup()}
  end

  @impl true
  def handle_info(:alarms_updated, socket) do
    {:noreply, refresh_alarm_popup(refresh_alarm_state(socket))}
  end

  @impl true
  def handle_info({:cov_notification, _entry}, socket) do
    socket =
      socket
      |> refresh_cov_notifications()
      |> CovNotificationChartLive.maybe_reload_on_notification()

    {:noreply, socket}
  end

  @impl true
  def handle_info(:cov_updated, socket) do
    LiveMailbox.drain_repeated(:cov_updated)
    {:noreply, refresh_cov_state(socket)}
  end

  @impl true
  def handle_info(:load_cov_chart, socket) do
    CovNotificationChartLive.handle_load_info(socket, socket.assigns.device_objects)
  end

  @impl true
  def handle_info({:cov_chart_loaded, result}, socket) do
    CovNotificationChartLive.handle_loaded(socket, result)
  end

  @impl true
  def handle_info(:refresh_properties, socket) do
    {:noreply, start_properties_refresh(socket)}
  end

  @impl true
  def handle_info({:object_properties_progress, object_id, progress}, socket) do
    if object_id_match?(socket.assigns.object_id, object_id) do
      {:noreply, assign(socket, :properties_progress, progress)}
    else
      {:noreply, socket}
    end
  end

  @impl true
  def handle_info({:properties_refreshed, result}, socket) do
    recovery_mode = Map.get(socket.assigns, :pending_recovery_mode)

    socket =
      case result do
        {:ok, %{properties: properties, unknown_properties: unknown}} ->
          object =
            refresh_object_from_properties(socket.assigns.object, {:ok, properties})

          enriched = PropertyWriter.enrich_properties(properties, object)

          socket =
            socket
            |> assign(:object, Text.sanitize_object(object))
            |> assign(:properties, enriched)
            |> assign(:unknown_properties, unknown)
            |> assign(:unknown_property_hex_keys, MapSet.new())
            |> assign(:property_hex_keys, MapSet.new())
            |> assign(:property_enum_free_keys, MapSet.new())
            |> assign(:properties_loading, false)
            |> assign(:properties_progress, nil)
            |> assign(:writing_property, nil)
            |> assign(:property_load_recovery, nil)
            |> assign(:pending_recovery_mode, nil)
            |> assign_object_nav_targets(object, enriched, socket.assigns.device_objects)
            |> maybe_refresh_object_summary(enriched, object)
            |> maybe_refresh_file_metadata(object, enriched)

          if recovery_mode do
            socket
            |> assign(:recovery_applied, recovery_mode)
            |> put_flash(
              :info,
              gt("Eigenschaften erfolgreich nachgelesen (%{mode}).",
                mode: recovery_mode_label(recovery_mode)
              )
            )
          else
            assign(socket, :recovery_applied, nil)
          end

        {:error, reason} ->
          socket
          |> assign(:properties_loading, false)
          |> assign(:properties_progress, nil)
          |> assign(:writing_property, nil)
          |> assign(:pending_recovery_mode, nil)
          |> assign(:property_load_recovery, DeviceSession.property_read_recovery(reason))
          |> LiveFlash.put_error(:refresh_properties, reason)
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("refresh_properties", _params, socket) do
    {:noreply, start_properties_refresh(socket)}
  end

  @impl true
  def handle_event("retry_property_load", params, socket) do
    if socket.assigns.properties_loading do
      {:noreply, socket}
    else
      case DeviceSession.parse_recovery_mode(params["skip-mode"]) do
        {:ok, recovery_mode} ->
          parent = self()
          device_id = socket.assigns.device_id
          object_id = socket.assigns.object_id

          Task.start(fn ->
            result = DeviceSession.read_properties(device_id, object_id, skip_mode: recovery_mode)
            send(parent, {:properties_refreshed, result})
          end)

          {:noreply,
           socket
           |> assign(:properties_loading, true)
           |> assign(:properties_progress, nil)
           |> assign(:property_load_recovery, nil)
           |> assign(:pending_recovery_mode, recovery_mode)}

        :error ->
          {:noreply, put_flash(socket, :error, gt("Ungültige Objekt-ID."))}
      end
    end
  end

  @impl true
  def handle_event("toggle_object_nav_menu", _params, socket) do
    {:noreply, assign(socket, :object_nav_menu_open, !socket.assigns.object_nav_menu_open)}
  end

  @impl true
  def handle_event("close_object_nav_menu", _params, socket) do
    {:noreply, assign(socket, :object_nav_menu_open, false)}
  end

  @impl true
  def handle_event("open_write_property_modal", %{"property" => property_name}, socket) do
    with {:ok, property} <- parse_property(property_name),
         %{} = prop <- find_property(socket.assigns.properties, property) do
      {:noreply, assign(socket, :write_property_modal, build_write_property_modal(socket, prop))}
    else
      {:error, reason} ->
        {:noreply, write_error(socket, reason)}

      _handle_event ->
        {:noreply, put_flash(socket, :error, gt("Eigenschaft nicht gefunden."))}
    end
  end

  @impl true
  def handle_event("close_write_property_modal", _params, socket) do
    {:noreply, close_write_property_modal(socket)}
  end

  @impl true
  def handle_event("schedule_calendar_" <> _rest = event, params, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule} = modal ->
        updated = ScheduleCalendarHandlers.apply(event, params, modal)
        {:noreply, assign(socket, :write_property_modal, updated)}

      _modal ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("weekly_schedule_select_day", %{"day" => day}, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule} = modal ->
        {:noreply,
         assign(socket, :write_property_modal, %{
           modal
           | active_day: String.to_integer(day)
         })}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_weekly_schedule", %{"entries" => entries}, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule} = modal ->
        update_weekly_schedule_day(socket, modal, entries)

      _handle_event ->
        {:noreply, socket}
    end
  end

  def handle_event("change_weekly_schedule", _params, socket), do: {:noreply, socket}

  @impl true
  def handle_event("weekly_schedule_add_entry", _params, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule, draft: draft, active_day: active_day, value_kind: value_kind} =
          modal ->
        updated_draft = %{
          draft
          | days:
              Enum.map(WeeklyScheduleEditor.draft_days(draft), fn day ->
                if day.index == active_day,
                  do: WeeklyScheduleEditor.add_entry(day, value_kind),
                  else: day
              end)
        }

        {:noreply,
         assign(socket, :write_property_modal, %{
           modal
           | draft: updated_draft,
             field_error: nil,
             submit_error: nil
         })}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("weekly_schedule_remove_entry", %{"entry_id" => entry_id}, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule, draft: draft, active_day: active_day} = modal ->
        updated_draft = %{
          draft
          | days:
              Enum.map(WeeklyScheduleEditor.draft_days(draft), fn day ->
                if day.index == active_day,
                  do: WeeklyScheduleEditor.remove_entry(day, entry_id),
                  else: day
              end)
        }

        {:noreply,
         assign(socket, :write_property_modal, %{
           modal
           | draft: updated_draft,
             field_error: nil,
             submit_error: nil
         })}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_weekly_schedule_mode", %{"mode" => mode}, socket) do
    target_mode =
      case mode do
        "json" -> :json
        "calendar" -> :calendar
        _mode -> :weekdays
      end

    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule} = modal ->
        updated_modal =
          modal
          |> ScheduleCalendarHandlers.switch_mode(target_mode)
          |> format_schedule_mode_errors()

        {:noreply, assign(socket, :write_property_modal, updated_modal)}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_weekly_schedule_json", %{"json" => json}, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule, property: prop} = modal ->
        json_error =
          case WeeklyScheduleEditor.decode_json(json, prop.value) do
            {:ok, _handle_event} -> nil
            {:error, %Jason.DecodeError{}} -> gt("Ungültiges JSON.")
            {:error, reason} -> format_editor_error(reason)
          end

        {:noreply,
         assign(socket, :write_property_modal, %{
           modal
           | draft_json: json,
             json_error: json_error,
             submit_error: nil
         })}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_write_property_fields", %{"field" => fields}, socket) do
    case socket.assigns.write_property_modal do
      %{draft_value: draft_value} = modal ->
        editor_opts = write_property_editor_opts(modal, socket)

        fields =
          modal.draft_fields
          |> Map.merge(ComplexPropertyEditor.normalize_field_params(fields))
          |> clear_tag_number_for_primitive_encoding()

        modal =
          case ComplexPropertyEditor.apply_form_fields(
                 %{"field" => fields},
                 draft_value,
                 editor_opts
               ) do
            {:ok, updated} ->
              # CHOICE / structural edits change which paths exist; rebuild the field list.
              # Same-path edits keep the submitted draft_fields map (typing UX).
              apply_write_property_field_change(modal, updated, fields, editor_opts)

            {:error, reason} ->
              %{
                modal
                | draft_fields: fields,
                  field_error: format_editor_error(reason),
                  submit_error: nil
              }
          end

        {:noreply, assign(socket, :write_property_modal, modal)}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("change_write_property_json", %{"json" => json}, socket) do
    case socket.assigns.write_property_modal do
      %{property: prop} = modal ->
        {draft_value, json_error} =
          case ComplexPropertyEditor.decode_json(json, prop.value) do
            {:ok, decoded} -> {decoded, nil}
            {:error, %Jason.DecodeError{}} -> {modal.draft_value, gt("Ungültiges JSON.")}
            {:error, reason} -> {modal.draft_value, format_editor_error(reason)}
          end

        {:noreply,
         assign(socket, :write_property_modal, %{
           modal
           | draft_json: json,
             draft_value: draft_value,
             json_error: json_error,
             submit_error: nil
         })}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("write_property_add_item", _params, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :generic, property: prop, draft_value: draft_value, draft_fields: draft_fields} =
          modal ->
        editor_opts = write_property_editor_opts(modal, socket)

        with {:ok, current} <-
               ComplexPropertyEditor.apply_form_fields(
                 %{"field" => draft_fields},
                 draft_value,
                 editor_opts
               ),
             {:ok, updated} <-
               ComplexPropertyEditor.add_item(current,
                 property: prop.property,
                 object_type: object_type_for_editor(socket)
               ) do
          {:noreply,
           assign(
             socket,
             :write_property_modal,
             refresh_write_property_fields(modal, updated, editor_opts)
           )}
        else
          {:error, reason} ->
            {:noreply,
             assign(socket, :write_property_modal, %{
               modal
               | field_error: format_editor_error(reason),
                 submit_error: nil
             })}
        end

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("write_property_remove_item", %{"index" => index_str}, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :generic, draft_value: draft_value, draft_fields: draft_fields} = modal ->
        editor_opts = write_property_editor_opts(modal, socket)

        with {index, ""} <- Integer.parse(to_string(index_str)),
             {:ok, current} <-
               ComplexPropertyEditor.apply_form_fields(
                 %{"field" => draft_fields},
                 draft_value,
                 editor_opts
               ),
             {:ok, updated} <- ComplexPropertyEditor.remove_item(current, index) do
          {:noreply,
           assign(
             socket,
             :write_property_modal,
             refresh_write_property_fields(modal, updated, editor_opts)
           )}
        else
          :error ->
            {:noreply, socket}

          {:error, reason} ->
            {:noreply,
             assign(socket, :write_property_modal, %{
               modal
               | field_error: format_editor_error(reason),
                 submit_error: nil
             })}
        end

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("toggle_write_property_editor", %{"mode" => mode}, socket) do
    editor_mode = if mode == "json", do: :json, else: :fields

    case socket.assigns.write_property_modal do
      %{property: prop, draft_value: draft_value} = modal ->
        editor_opts = write_property_editor_opts(modal, socket)

        modal =
          case editor_mode do
            :json ->
              case ComplexPropertyEditor.apply_form_fields(
                     %{"field" => modal.draft_fields},
                     draft_value,
                     editor_opts
                   ) do
                {:ok, value} ->
                  case ComplexPropertyEditor.encode_json(value) do
                    {:ok, json} ->
                      %{
                        modal
                        | draft_value: value,
                          draft_json: json,
                          json_error: nil,
                          field_error: nil
                      }

                    {:error, reason} ->
                      %{modal | field_error: format_editor_error(reason)}
                  end

                {:error, reason} ->
                  %{modal | field_error: format_editor_error(reason)}
              end

            :fields ->
              case ComplexPropertyEditor.decode_json(modal.draft_json, prop.value) do
                {:ok, value} ->
                  refresh_write_property_fields(
                    %{modal | json_error: nil, field_error: nil},
                    value,
                    editor_opts
                  )

                {:error, reason} ->
                  # Keep last good draft_value for fields if JSON is invalid
                  form_fields = ComplexPropertyEditor.form_fields(draft_value, editor_opts)

                  %{
                    modal
                    | form_fields: form_fields,
                      draft_fields: ComplexPropertyEditor.initial_field_params(form_fields),
                      field_error: format_editor_error(reason),
                      json_error: format_editor_error(reason)
                  }
              end
          end

        {:noreply, assign(socket, :write_property_modal, %{modal | editor_mode: editor_mode})}

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("write_property_modal", _params, socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule, calendar_confirm: %{} = _confirm} ->
        {:noreply, socket}

      %{editor: :weekly_schedule, calendar_dialog: %{} = _dialog} ->
        {:noreply, socket}

      %{editor: :weekly_schedule} = modal ->
        write_weekly_schedule_modal(socket, modal)

      %{property: prop} = modal ->
        priority = socket.assigns.write_priority

        with {:ok, property} <- parse_property(prop.property),
             {:ok, parsed} <- decode_write_property_modal(modal),
             {:ok, socket} <- do_write_property(socket, property, parsed, priority) do
          {:noreply, assign(socket, :write_property_modal, nil)}
        else
          {:error, :empty_value} ->
            {:noreply, put_modal_submit_error(socket, gt("Bitte einen Wert eingeben."))}

          {:error, :invalid_atom} ->
            {:noreply, put_modal_submit_error(socket, gt("Ungültiger Enum-Wert im JSON."))}

          {:error, %Jason.DecodeError{}} ->
            {:noreply, put_modal_submit_error(socket, gt("Ungültiges JSON."))}

          {:error, {:write_failed, reason}} ->
            {:noreply, modal_action_failed(socket, :write_property, reason)}

          {:error, {:read_back_failed, reason}} ->
            {:noreply, modal_action_failed(socket, :read_back_property, reason)}

          {:error, {:verify_mismatch, property, _written, read}} ->
            {:noreply, modal_verify_mismatch(socket, property, read)}

          {:error, reason} ->
            {:noreply,
             socket
             |> assign(:writing_property, nil)
             |> put_modal_submit_error(
               gt("Ungültiger Wert: %{reason}", reason: format_parse_error(reason))
             )}
        end

      _handle_event ->
        {:noreply, socket}
    end
  end

  @impl true
  def handle_event("set_write_priority", %{"priority" => priority}, socket) do
    case Integer.parse(priority) do
      {p, ""} when p in 1..16 -> {:noreply, assign(socket, :write_priority, p)}
      _handle_event -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("write_property", params, socket) do
    form_params = WriteFormParams.normalize(params)
    property_name = form_params["property"]
    priority = WriteFormParams.priority(params, socket.assigns.write_priority)
    unknown_write? = unknown_write_params?(form_params, params)

    with {:ok, property} <- parse_property(property_name),
         %{} = prop <- find_write_property(socket, property, unknown_write?),
         {:ok, parsed} <- PropertyWriter.parse_write_params(form_params, prop),
         {:ok, write_value} <- PropertyWriter.prepare_write_value(parsed, prop),
         {:ok, socket} <- do_write_property(socket, property, write_value, priority) do
      {:noreply, assign(socket, :write_priority, priority)}
    else
      nil ->
        {:noreply, put_flash(socket, :error, gt("Eigenschaft nicht gefunden."))}

      {:error, :empty_value} ->
        {:noreply, put_flash(socket, :error, gt("Bitte einen Wert eingeben."))}

      {:error, :not_primitive} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gt("Nur primitive unbekannte Eigenschaften können bearbeitet werden.")
         )}

      {:error, :unknown_write_type} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gt("Nur primitive unbekannte Eigenschaften können bearbeitet werden.")
         )}

      {:error, :invalid_enum} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           gt("Ungültiger Wert: %{reason}", reason: format_parse_error(:invalid_enum))
         )}

      {:error, {:write_failed, reason}} ->
        {:noreply, write_failed(socket, reason)}

      {:error, {:read_back_failed, reason}} ->
        {:noreply, read_back_failed(socket, reason)}

      {:error, {:verify_mismatch, property, _written, read}} ->
        {:noreply, verify_mismatch_property(socket, property, read)}

      {:error, :no_object} ->
        {:noreply, put_flash(socket, :error, gt("Objekt nicht geladen."))}

      {:error, reason} ->
        {:noreply, write_error(socket, reason)}
    end
  end

  @impl true
  def handle_event("reset_property", params, socket) do
    property_name = params["property"]
    priority = WriteFormParams.priority(params, socket.assigns.write_priority)

    with {:ok, property} <- parse_property(property_name),
         {:ok, socket} <- do_write_property(socket, property, nil, priority) do
      {:noreply, assign(socket, :write_priority, priority)}
    else
      {:error, {:write_failed, reason}} ->
        {:noreply, write_failed(socket, reason)}

      {:error, {:read_back_failed, reason}} ->
        {:noreply, read_back_failed(socket, reason)}

      {:error, {:verify_mismatch, property, _written, read}} ->
        {:noreply, verify_mismatch_property(socket, property, read)}

      {:error, reason} ->
        {:noreply, write_error(socket, reason)}
    end
  end

  @impl true
  def handle_event("open_trend_chart_modal", _params, socket) do
    socket =
      socket
      |> assign(:trend_chart_modal_open, true)
      |> assign(:trend_chart_loading, true)
      |> assign(:trend_chart_error, nil)
      |> assign(:trend_chart_start, "")
      |> assign(:trend_chart_end, "")
      |> assign(:trend_chart_data, nil)
      |> assign(:trend_chart_all_records, [])
      |> assign(:trend_chart_has_data, false)
      |> assign(:trend_chart_record_count, 0)

    send(self(), :load_trend_chart)
    {:noreply, socket}
  end

  def handle_event("download_file_content", _params, socket) do
    case socket.assigns.file_content do
      %{data: data, filename: filename, mime: mime} ->
        {:noreply,
         push_event(socket, "download_file", %{
           content: Base.encode64(data),
           filename: filename,
           mime: mime,
           encoding: "base64"
         })}

      _handle_event ->
        {:noreply, put_flash(socket, :error, gt("Keine Datei zum Herunterladen."))}
    end
  end

  def handle_event("read_file", _params, socket) do
    if file_object?(socket) do
      parent = self()
      device_id = socket.assigns.device_id
      object_id = socket.assigns.object_id
      metadata = socket.assigns.file_metadata

      Task.start(fn ->
        result =
          with {:ok, address} <- DeviceServices.device_address(device_id) do
            FileTransfer.read_file(address, object_id,
              stream_access: metadata.stream_access,
              device_id: device_id
            )
          end

        send(parent, {:file_read_complete, result})
      end)

      {:noreply, assign(socket, :file_transfer_busy, true)}
    else
      {:noreply, socket}
    end
  end

  def handle_event("validate_file_upload", _params, socket) do
    {:noreply, socket}
  end

  def handle_event("write_file", _params, socket) do
    if file_object?(socket) and not socket.assigns.file_metadata.read_only do
      parent = self()
      device_id = socket.assigns.device_id
      object_id = socket.assigns.object_id
      metadata = socket.assigns.file_metadata

      {:noreply,
       socket
       |> assign(:file_transfer_busy, true)
       |> consume_uploaded_entries(:bac_file_upload, fn %{path: path}, _entry ->
         data = File.read!(path)

         Task.start(fn ->
           result =
             with {:ok, address} <- DeviceServices.device_address(device_id) do
               FileTransfer.write_file(address, object_id, data,
                 stream_access: metadata.stream_access,
                 device_id: device_id
               )
             end

           send(parent, {:file_write_complete, result})
         end)

         {:ok, :started}
       end)}
    else
      {:noreply, put_flash(socket, :error, gt("Datei kann nicht geschrieben werden."))}
    end
  end

  def handle_event("close_trend_chart_modal", _params, socket) do
    {:noreply,
     socket
     |> assign(:trend_chart_modal_open, false)
     |> assign(:trend_chart_loading, false)
     |> push_event("trend-chart:update", %{series: [], scales: [], empty_label: nil})}
  end

  def handle_event("trend_chart_change_range", params, socket) do
    {:noreply,
     socket
     |> assign(:trend_chart_start, Map.get(params, "start", socket.assigns.trend_chart_start))
     |> assign(:trend_chart_end, Map.get(params, "end", socket.assigns.trend_chart_end))}
  end

  def handle_event("trend_chart_load", params, socket) do
    socket =
      socket
      |> assign(:trend_chart_start, Map.get(params, "start", socket.assigns.trend_chart_start))
      |> assign(:trend_chart_end, Map.get(params, "end", socket.assigns.trend_chart_end))

    send(self(), :load_trend_chart)
    {:noreply, assign(socket, :trend_chart_loading, true)}
  end

  def handle_event("trend_chart_export_csv", _params, socket) do
    {:noreply, trend_chart_download(socket, :csv)}
  end

  def handle_event("trend_chart_export_json", _params, socket) do
    {:noreply, trend_chart_download(socket, :json)}
  end

  def handle_event("sort_properties", %{"column" => column}, socket) do
    case BacViewWeb.PropertyTable.normalize_sort_column(column) do
      nil ->
        {:noreply, socket}

      column ->
        {sort_by, sort_dir} =
          BacViewWeb.PropertyTable.toggle_sort(
            socket.assigns.properties_sort_by,
            socket.assigns.properties_sort_dir,
            column
          )

        {:noreply,
         socket
         |> assign(:properties_sort_by, sort_by)
         |> assign(:properties_sort_dir, sort_dir)}
    end
  end

  @impl true
  def handle_event("toggle_unknown_properties_editing", _params, socket) do
    editing? = not Map.get(socket.assigns, :unknown_properties_editing, false)
    {:noreply, assign(socket, :unknown_properties_editing, editing?)}
  end

  @impl true
  def handle_event("toggle_unknown_property_hex", %{"property" => property_name}, socket) do
    {:ok, property} = parse_property(property_name)
    keys = socket.assigns.unknown_property_hex_keys

    new_keys =
      if MapSet.member?(keys, property) do
        MapSet.delete(keys, property)
      else
        MapSet.put(keys, property)
      end

    {:noreply, assign(socket, :unknown_property_hex_keys, new_keys)}
  end

  @impl true
  def handle_event("toggle_property_hex", %{"property" => property_name}, socket) do
    {:ok, property} = parse_property(property_name)
    keys = socket.assigns.property_hex_keys

    new_keys =
      if MapSet.member?(keys, property) do
        MapSet.delete(keys, property)
      else
        MapSet.put(keys, property)
      end

    {:noreply, assign(socket, :property_hex_keys, new_keys)}
  end

  @impl true
  def handle_event("toggle_property_enum_free", %{"property" => property_name}, socket) do
    {:ok, property} = parse_property(property_name)
    keys = socket.assigns.property_enum_free_keys

    new_keys =
      if MapSet.member?(keys, property) do
        MapSet.delete(keys, property)
      else
        MapSet.put(keys, property)
      end

    {:noreply, assign(socket, :property_enum_free_keys, new_keys)}
  end

  @impl true
  def handle_event("sort_unknown_properties", %{"column" => column}, socket) do
    case BacViewWeb.PropertyTable.normalize_unknown_sort_column(column) do
      nil ->
        {:noreply, socket}

      column ->
        {sort_by, sort_dir} =
          BacViewWeb.PropertyTable.toggle_sort(
            socket.assigns.unknown_properties_sort_by,
            socket.assigns.unknown_properties_sort_dir,
            column
          )

        {:noreply,
         socket
         |> assign(:unknown_properties_sort_by, sort_by)
         |> assign(:unknown_properties_sort_dir, sort_dir)}
    end
  end

  @impl true
  def handle_event("subscribe_cov", params, socket) do
    with {:ok, type_atom} <- parse_type(params["type"]),
         instance_int <- String.to_integer(params["instance"]),
         {:ok, property} <- parse_property(params["property"] || "present_value") do
      object_id = %ObjectIdentifier{type: type_atom, instance: instance_int}

      case SubscriptionManager.subscribe(socket.assigns.device_id, object_id, property) do
        :ok ->
          {:noreply,
           socket
           |> refresh_cov_state()
           |> put_flash(:info, gt("COV abonnieren erfolgreich."))}

        {:error, reason} ->
          {:noreply, LiveFlash.put_error(socket, :cov_subscribe, reason)}
      end
    else
      _handle_event -> {:noreply, put_flash(socket, :error, gt("Ungültige Objekt-ID."))}
    end
  end

  @impl true
  def handle_event("unsubscribe_cov", params, socket) do
    with {:ok, type_atom} <- parse_type(params["type"]),
         instance_int <- String.to_integer(params["instance"]),
         {:ok, property} <- parse_property(params["property"] || "present_value") do
      object_id = %ObjectIdentifier{type: type_atom, instance: instance_int}

      case SubscriptionManager.unsubscribe(socket.assigns.device_id, object_id, property) do
        :ok ->
          {:noreply,
           socket
           |> refresh_cov_state()
           |> put_flash(:info, gt("Abonnement kündigen erfolgreich."))}

        {:error, reason} ->
          {:noreply, LiveFlash.put_error(socket, :cov_unsubscribe, reason)}
      end
    else
      _handle_event -> {:noreply, socket}
    end
  end

  @impl true
  def handle_event("global_keydown", params, socket) do
    cond do
      BacViewWeb.Shortcuts.ignore_global_shortcut?(params, socket.assigns) ->
        {:noreply, socket}

      BacViewWeb.Shortcuts.escape_key?(params) ->
        BacViewWeb.Shortcuts.apply_escape_close(socket, fn event, sock ->
          handle_event(event, %{}, sock)
        end)

      true ->
        key = Map.get(params, "key", "")

        cond do
          BacViewWeb.Shortcuts.go_up_pressed?(params) ->
            {:noreply, push_navigate(socket, to: device_return_path(socket))}

          BacViewWeb.Shortcuts.refresh_key?(key) ->
            {:noreply, start_properties_refresh(socket)}

          true ->
            BacViewWeb.Shortcuts.handle(params, socket, tabs: %{})
        end
    end
  end

  @impl true
  def handle_event("toggle_shortcuts", _params, socket) do
    {:noreply, BacViewWeb.Shortcuts.toggle_shortcuts(socket)}
  end

  @impl true
  def handle_event("open_log_viewer", _params, socket) do
    {:noreply, LogViewerLive.open(socket)}
  end

  @impl true
  def handle_event("close_log_viewer", _params, socket) do
    {:noreply, LogViewerLive.close(socket)}
  end

  @impl true
  def handle_event("log_viewer_refresh", _params, socket) do
    {:noreply, LogViewerLive.refresh(socket)}
  end

  @impl true
  def handle_event("log_viewer_clear", _params, socket) do
    {:noreply, LogViewerLive.clear(socket)}
  end

  @impl true
  def handle_event("log_viewer_filter", %{"level" => level}, socket) do
    {:noreply, LogViewerLive.filter(socket, level)}
  end

  @impl true
  def handle_event("toggle_alarm_popup", _params, socket) do
    {:noreply,
     ActiveAlarmsAssigns.toggle(socket,
       device_id: socket.assigns.device_id,
       objects: socket.assigns.device_objects
     )}
  end

  @impl true
  def handle_event("close_alarm_popup", _params, socket) do
    {:noreply, ActiveAlarmsAssigns.close(socket)}
  end

  @impl true
  def handle_event("toggle_cov_popup", _params, socket) do
    {:noreply, ActiveCovSubscriptionsAssigns.toggle(socket)}
  end

  @impl true
  def handle_event("close_cov_popup", _params, socket) do
    {:noreply, ActiveCovSubscriptionsAssigns.close(socket)}
  end

  @impl true
  def handle_event("open_cov_chart_modal", params, socket) do
    CovNotificationChartLive.open_modal(socket, params, socket.assigns.device_objects)
  end

  @impl true
  def handle_event("close_cov_chart_modal", _params, socket) do
    CovNotificationChartLive.close_modal(socket)
  end

  @impl true
  def handle_event("cov_chart_change_range", params, socket) do
    CovNotificationChartLive.change_range(socket, params)
  end

  @impl true
  def handle_event("cov_chart_load", params, socket) do
    CovNotificationChartLive.load_chart(socket, params)
  end

  @impl true
  def handle_event("cov_chart_export_csv", _params, socket) do
    CovNotificationChartLive.download(socket, :csv)
  end

  @impl true
  def handle_event("cov_chart_export_json", _params, socket) do
    CovNotificationChartLive.download(socket, :json)
  end

  defp update_present_value_property(socket, update) do
    object = socket.assigns.object
    value = update.value

    properties =
      Enum.map(socket.assigns.properties, fn prop ->
        if prop.property == :present_value do
          refresh_property_value(prop, value, object, update.at)
        else
          prop
        end
      end)

    assign(socket, :properties, properties)
  end

  defp update_property_row(socket, property, value, at \\ nil) do
    object = socket.assigns.object

    properties =
      Enum.map(socket.assigns.properties, fn prop ->
        if prop.property == property do
          refresh_property_value(prop, value, object, at)
        else
          prop
        end
      end)

    assign(socket, :properties, properties)
  end

  defp device_return_path(socket) do
    DeviceUrl.device_path(socket.assigns.device_id,
      tab: socket.assigns.return_tab,
      search: socket.assigns.objects_search,
      types: socket.assigns.objects_type_filter,
      status: socket.assigns.objects_status_filter,
      sort: socket.assigns.objects_sort_by,
      dir: socket.assigns.objects_sort_dir,
      alarm_view: socket.assigns.return_alarm_view,
      cov_view: socket.assigns.return_cov_view,
      hierarchy_view: socket.assigns.return_hierarchy_view,
      hierarchy_path: socket.assigns.return_hierarchy_path,
      h_split: HierarchySplit.encode(socket.assigns.return_hierarchy_split)
    )
  end

  defp refresh_cov_state(socket) do
    subs = SubscriptionManager.list_active(socket.assigns.device_id)

    keys =
      subs
      |> Enum.map(fn sub ->
        {sub.object_id.type, sub.object_id.instance, sub.property}
      end)
      |> MapSet.new()

    socket
    |> assign(:subscriptions, subs)
    |> assign(:subscribed_keys, keys)
    |> assign(:cov_count, length(subs))
    |> refresh_cov_notifications()
    |> refresh_cov_popup()
  end

  defp refresh_cov_notifications(socket) do
    assign(
      socket,
      :cov_notifications,
      SubscriptionManager.list_notifications(socket.assigns.device_id)
    )
  end

  defp refresh_cov_popup(socket) do
    ActiveCovSubscriptionsAssigns.refresh(socket)
  end

  defp parse_type(type) when is_binary(type) do
    {:ok, String.to_existing_atom(type)}
  rescue
    ArgumentError -> :error
  end

  defp parse_property("present_value"), do: {:ok, :present_value}

  defp parse_property(prop) when is_atom(prop), do: {:ok, prop}

  defp parse_property(prop) when is_binary(prop) do
    cond do
      String.contains?(prop, ":") ->
        {:ok, prop}

      match?({_int, ""}, Integer.parse(prop)) ->
        {int, ""} = Integer.parse(prop)
        {:ok, int}

      true ->
        {:ok, String.to_existing_atom(prop)}
    end
  rescue
    ArgumentError -> {:ok, prop}
  end

  defp do_write_property(socket, property, value, priority, write_opts \\ []) do
    object = socket.assigns.object
    object_id = socket.assigns.object_id
    device_id = socket.assigns.device_id

    if is_nil(object) do
      {:error, :no_object}
    else
      opts = PropertyWriter.write_opts(object, property, priority)

      socket = assign(socket, :writing_property, property)

      with :ok <- DeviceSession.write_property(device_id, object_id, property, value, opts),
           {:ok, read_result} <-
             read_back_property(device_id, object_id, property, value, object, priority) do
        {:ok,
         socket
         |> assign(:writing_property, nil)
         |> apply_write_result(property, read_result)
         |> maybe_sync_status_flags_after_present_value_write(property)
         |> maybe_flash_write(value, priority, write_opts)}
      else
        {:error, {:read_back_failed, _socket}} = err ->
          err

        {:error, {:verify_mismatch, _socket, _property, _value}} = err ->
          err

        {:error, reason} ->
          {:error, {:write_failed, reason}}
      end
    end
  end

  defp maybe_flash_write(socket, value, priority, write_opts) when is_list(write_opts) do
    silent? = Keyword.get(write_opts, :silent) == true
    custom = Keyword.get(write_opts, :message)

    cond do
      silent? ->
        socket

      is_binary(custom) ->
        put_flash(socket, :info, custom)

      value == nil ->
        put_flash(
          socket,
          :info,
          gt("Priorität %{priority} zurückgesetzt (null).", priority: priority)
        )

      true ->
        put_flash(socket, :info, gt("Eigenschaft erfolgreich geschrieben."))
    end
  end

  defp read_back_property(device_id, object_id, property, written_value, object, priority) do
    if PropertyWriter.priority_write?(object, property, priority) do
      read_back_priority_write(device_id, object_id, written_value, priority)
    else
      read_back_property(device_id, object_id, property, written_value)
    end
  end

  defp read_back_property(device_id, object_id, property, written_value) do
    case DeviceSession.read_property(device_id, object_id, property) do
      {:ok, read_value} ->
        if PropertyWriter.values_match?(written_value, read_value, property) do
          {:ok, read_value}
        else
          {:error, {:verify_mismatch, property, written_value, read_value}}
        end

      {:error, reason} ->
        {:error, {:read_back_failed, reason}}
    end
  end

  defp read_back_priority_write(device_id, object_id, written_value, priority) do
    case DeviceSession.read_property(device_id, object_id, :priority_array) do
      {:ok, priority_array} ->
        case PropertyWriter.normalize_priority_array(priority_array) do
          %PriorityArray{} = pa ->
            slot_value = PropertyWriter.priority_slot_value(pa, priority)

            if PropertyWriter.values_match?(written_value, slot_value) do
              {:ok, {:priority_array, pa}}
            else
              {:error, {:verify_mismatch, :present_value, written_value, slot_value}}
            end

          _device_id ->
            {:error, {:read_back_failed, :invalid_priority_array}}
        end

      {:error, reason} ->
        {:error, {:read_back_failed, reason}}
    end
  end

  defp apply_write_result(socket, :present_value, {:priority_array, priority_array}) do
    refresh_priority_state(socket, priority_array)
  end

  defp apply_write_result(socket, property, read_value) do
    apply_read_property(socket, property, read_value)
  end

  defp refresh_priority_state(socket, priority_array) do
    object = socket.assigns.object

    active_present_value =
      case PriorityArray.get_value(priority_array) do
        {_socket, value} -> value
        nil -> nil
      end

    object_for_priority =
      if object do
        object
        |> Map.put(:priority_array, priority_array)
        |> Map.put(:present_value, active_present_value)
        |> Map.put(
          :present_value_formatted,
          PropertyFormatter.format_present_value(active_present_value, object)
        )
        |> Map.merge(
          PropertyWriter.active_priority_info(Map.put(object, :priority_array, priority_array))
        )
      else
        object
      end

    properties =
      Enum.map(socket.assigns.properties, fn prop ->
        cond do
          prop.property == :priority_array ->
            refresh_property_value(prop, priority_array, object_for_priority || object)

          prop.property == :present_value ->
            refresh_property_value(prop, active_present_value, object_for_priority)

          true ->
            prop
        end
      end)

    socket =
      if object_for_priority do
        assign(socket, :object, object_for_priority)
      else
        socket
      end

    socket
    |> assign(:properties, properties)
    |> publish_present_value_write(active_present_value)
  end

  defp apply_read_property(socket, property, read_value) do
    object = socket.assigns.object

    properties =
      Enum.map(socket.assigns.properties, fn prop ->
        if prop.property == property do
          refresh_property_value(prop, read_value, object)
        else
          prop
        end
      end)

    unknown_properties =
      Enum.map(Map.get(socket.assigns, :unknown_properties, []), fn prop ->
        if prop.property == property do
          refresh_unknown_property_value(prop, read_value)
        else
          prop
        end
      end)

    socket =
      socket
      |> assign(:properties, properties)
      |> assign(:unknown_properties, unknown_properties)
      |> maybe_refresh_object_summary(properties, object)

    # Recompute PV writable after object summary has out_of_service etc.
    properties =
      PropertyReader.sync_input_present_value_writable(
        socket.assigns.properties,
        socket.assigns.object
      )

    socket
    |> assign(:properties, properties)
    |> publish_property_write(property, read_value)
  end

  defp maybe_sync_status_flags_after_present_value_write(socket, property)
       when property in [:present_value, :out_of_service] do
    device_id = socket.assigns.device_id
    object_id = socket.assigns.object_id

    case DeviceSession.read_property(device_id, object_id, :status_flags) do
      {:ok, flags} ->
        case StatusFlagsParser.normalize(flags) do
          nil ->
            socket

          normalized ->
            socket
            |> assign(
              :object,
              Map.merge(socket.assigns.object, %{
                status_flags: normalized,
                updated_at: DateTime.utc_now()
              })
            )
            |> update_property_row(:status_flags, normalized)
            |> then(fn s ->
              DeviceSession.publish_property_update(
                device_id,
                object_id,
                :status_flags,
                normalized
              )

              s
            end)
        end

      _status_flags ->
        socket
    end
  end

  defp maybe_sync_status_flags_after_present_value_write(socket, _property), do: socket

  defp publish_property_write(socket, :present_value, value) do
    object = socket.assigns.object
    present_prop = find_property(socket.assigns.properties, :present_value)
    coerced = PropertyFormatter.coerce_present_value(value, object, present_prop)

    DeviceSession.publish_property_update(
      socket.assigns.device_id,
      socket.assigns.object_id,
      :present_value,
      coerced
    )

    socket
  end

  defp publish_property_write(socket, property, value) do
    DeviceSession.publish_property_update(
      socket.assigns.device_id,
      socket.assigns.object_id,
      property,
      value
    )

    socket
  end

  defp publish_present_value_write(socket, value),
    do: publish_property_write(socket, :present_value, value)

  defp write_error(socket, reason) do
    socket
    |> assign(:writing_property, nil)
    |> put_flash(
      :error,
      gt("Ungültiger Wert: %{reason}", reason: format_parse_error(reason))
    )
  end

  defp write_failed(socket, reason) do
    socket
    |> assign(:writing_property, nil)
    |> LiveFlash.put_error(:write_property, reason)
  end

  defp read_back_failed(socket, reason) do
    socket
    |> assign(:writing_property, nil)
    |> LiveFlash.put_error(:read_back_property, reason)
  end

  defp verify_mismatch_property(socket, property, read_value) do
    socket
    |> assign(:writing_property, nil)
    |> apply_read_property(property, read_value)
    |> put_flash(
      :error,
      gt(
        "Geschriebener Wert weicht vom gelesenen Wert ab: %{value}",
        value: PropertyFormatter.format_value(read_value, nil)
      )
    )
  end

  defp find_property(properties, property) do
    Enum.find(properties, &(&1.property == property))
  end

  defp find_write_property(socket, property, true) do
    find_property(Map.get(socket.assigns, :unknown_properties, []), property) ||
      find_property(socket.assigns.properties, property)
  end

  defp find_write_property(socket, property, false) do
    find_property(socket.assigns.properties, property) ||
      find_property(Map.get(socket.assigns, :unknown_properties, []), property)
  end

  defp unknown_write_params?(form_params, params) do
    Map.get(form_params, "unknown") in [true, "true"] or
      Map.get(params, "unknown") in [true, "true"]
  end

  defp refresh_unknown_property_value(prop, value) do
    PropertyReader.format_unknown_property_row(prop.property, value)
  end

  defp refresh_object_from_properties(
         object,
         {:ok, %{properties: properties, unknown_properties: unknown}}
       )
       when is_map(object) and is_list(properties) and is_list(unknown) do
    DeviceSession.refresh_object_from_properties(object, properties, unknown)
  end

  defp refresh_object_from_properties(object, {:ok, %{properties: properties}})
       when is_map(object) do
    DeviceSession.refresh_object_from_properties(object, properties)
  end

  defp refresh_object_from_properties(object, {:ok, properties})
       when is_map(object) and is_list(properties) do
    DeviceSession.refresh_object_from_properties(object, properties)
  end

  defp refresh_object_from_properties(object, _result), do: object

  defp maybe_refresh_object_summary(socket, properties, object) when is_map(object) do
    unknown = Map.get(socket.assigns, :unknown_properties, [])

    assign(
      socket,
      :object,
      DeviceSession.refresh_object_from_properties(object, properties, unknown)
    )
  end

  defp maybe_refresh_object_summary(socket, _properties, _object), do: socket

  defp maybe_refresh_file_metadata(socket, %{type: :file}, properties) do
    socket
    |> assign(:file_metadata, FileTransfer.file_metadata(properties))
    |> assign(:file_content, nil)
  end

  defp maybe_refresh_file_metadata(socket, _object, _properties), do: socket

  defp start_properties_refresh(socket) do
    if socket.assigns.properties_loading do
      socket
    else
      parent = self()
      device_id = socket.assigns.device_id
      object_id = socket.assigns.object_id

      Task.start(fn ->
        result = DeviceSession.read_properties(device_id, object_id)
        send(parent, {:properties_refreshed, result})
      end)

      socket
      |> assign(:properties_loading, true)
      |> assign(:properties_progress, nil)
      |> assign(:property_load_recovery, nil)
      |> assign(:pending_recovery_mode, nil)
    end
  end

  defp recovery_mode_label(:value), do: gt("Wertvalidierung übersprungen")
  defp recovery_mode_label(:ignore_invalid), do: gt("Ungültige Eigenschaften ausgelassen")
  defp recovery_mode_label(true), do: gt("Alle Validierung übersprungen")

  defp recovery_mode_label(:skip_all_and_ignore_invalid),
    do: gt("Maximale Lockerung angewendet")

  defp recovery_mode_label(_mode), do: gt("reduzierte Validierung")

  defp object_id_match?(%ObjectIdentifier{type: type, instance: instance}, %ObjectIdentifier{
         type: type,
         instance: instance
       }),
       do: true

  defp object_id_match?(_left, _right), do: false

  defp format_parse_error(:invalid_boolean), do: gt("erwartet true/false")
  defp format_parse_error(:invalid_number), do: gt("erwartet Zahl")
  defp format_parse_error(:invalid_hex), do: gt("Ungültige Hex-Zeichenkette")
  defp format_parse_error(:invalid_bitstring), do: gt("erwartet Bitstring (0/1)")

  defp format_parse_error(:invalid_enum),
    do: gt("erwartet nicht-negative Ganzzahl (Enumerated)")

  defp format_parse_error({:bitstring_size_mismatch, expected, actual}),
    do:
      gt("Bitstring-Länge: %{expected} Bits erwartet (aktuell: %{actual})",
        expected: expected,
        actual: actual
      )

  defp format_parse_error(:unsupported_struct),
    do: gt("Dieser Strukturtyp kann noch nicht geschrieben werden")

  defp format_parse_error(reason), do: inspect(reason)

  defp decode_write_property_modal(%{
         editor: :weekly_schedule,
         mode: mode,
         draft: draft,
         value_kind: value_kind,
         property: prop
       })
       when mode in [:weekdays, :calendar] do
    WeeklyScheduleEditor.to_bacnet(draft, prop.value, value_kind)
  end

  defp decode_write_property_modal(%{
         editor: :weekly_schedule,
         mode: :json,
         property: prop,
         draft_json: json
       }) do
    WeeklyScheduleEditor.decode_json(json, prop.value)
  end

  defp decode_write_property_modal(
         %{
           editor_mode: :fields,
           draft_value: draft_value,
           draft_fields: fields
         } = modal
       ) do
    ComplexPropertyEditor.apply_form_fields(
      %{"field" => fields},
      draft_value,
      write_property_editor_opts(modal)
    )
  end

  defp decode_write_property_modal(%{editor_mode: :json, property: prop, draft_json: json}) do
    ComplexPropertyEditor.decode_json(json, prop.value)
  end

  defp object_type_for_editor(socket) do
    case socket.assigns[:object] do
      %{type: type} when is_atom(type) -> type
      _object -> nil
    end
  end

  # Property identity for multi-struct unions (event_parameters, …) and collection add.
  defp write_property_editor_opts(%{property: prop}, socket) when is_map(prop) do
    [property: prop.property, object_type: object_type_for_editor(socket)]
  end

  defp write_property_editor_opts(%{property: prop}) when is_map(prop) do
    [property: prop.property, object_type: Map.get(prop, :object_type)]
  end

  defp write_property_editor_opts(_modal), do: []

  defp clear_tag_number_for_primitive_encoding(fields) do
    if Map.get(fields, "encoding") == "primitive" do
      Map.delete(fields, "extras.tag_number")
    else
      fields
    end
  end

  defp format_editor_error(:empty_value), do: gt("Bitte einen Wert eingeben.")
  defp format_editor_error(:invalid_boolean), do: gt("erwartet true/false")
  defp format_editor_error(:invalid_number), do: gt("erwartet Zahl")
  defp format_editor_error(:invalid_bitstring), do: gt("erwartet Bitstring (0/1)")
  defp format_editor_error(:invalid_ip), do: gt("erwartet IPv4- oder IPv6-Adresse")
  defp format_editor_error(:invalid_atom), do: gt("Ungültiger Enum-Wert.")
  defp format_editor_error(:invalid_enum), do: gt("Ungültiger Enum-Wert.")
  defp format_editor_error(:invalid_path), do: gt("Ungültiger Feldpfad.")
  defp format_editor_error(:invalid_json_value), do: gt("Ungültiger JSON-Wert.")
  defp format_editor_error(:invalid_struct_json), do: gt("Ungültige Struktur im JSON.")

  defp format_editor_error({:bitstring_size_mismatch, expected, actual}),
    do:
      gt("Bitstring-Länge: %{expected} Bits erwartet (aktuell: %{actual})",
        expected: expected,
        actual: actual
      )

  defp format_editor_error({:unknown_json_fields, keys}),
    do: gt("Unbekannte JSON-Felder: %{keys}", keys: Enum.join(keys, ", "))

  defp format_editor_error({:fixed_bacnet_array_size, expected, actual}),
    do:
      gt("Feste Array-Grösse: %{expected} Elemente erforderlich (aktuell: %{actual}).",
        expected: expected,
        actual: actual
      )

  defp format_editor_error(:invalid_schedule_time),
    do: gt("Ungültige Zeit. Erwartet HH:MM, HH:MM:SS oder HH:MM:SS.hh (00:00–23:59:59.99).")

  defp format_editor_error(:invalid_schedule_value),
    do: gt("Ungültiger Wert für den geplanten Datentyp.")

  defp format_editor_error(:invalid_schedule_primitive_value),
    do:
      gt(
        "Wochenplan-Einträge erlauben nur primitive BACnet-Werte (z. B. REAL, BOOLEAN, ENUMERATED)."
      )

  defp format_editor_error(:missing_tag_number),
    do: gt("Tag-Nummer erforderlich für tagged/constructed Encodings.")

  defp format_editor_error(:invalid_encoding),
    do: gt("Ungültiges Encoding.")

  defp format_editor_error(:not_editable_collection),
    do: gt("Diese Liste kann hier nicht erweitert werden.")

  defp format_editor_error(:unknown_collection_item_type),
    do: gt("Eintragsform unbekannt. Wechseln Sie zu JSON und fügen Sie ein Beispiel-Element ein.")

  defp format_editor_error(reason), do: format_parse_error(reason)

  defp build_write_property_modal(socket, prop) do
    if WeeklyScheduleEditor.matches?(prop, socket.assigns.object) do
      value_kind = WeeklyScheduleEditor.infer_value_kind(socket.assigns.properties, prop.value)

      draft =
        prop.value
        |> WeeklyScheduleEditor.from_bacnet()
        |> WeeklyScheduleEditor.align_entry_value_kinds(value_kind)

      calendar =
        ScheduleCalendarHandlers.initial_calendar(
          socket.assigns.properties,
          socket.assigns.device_id,
          value_kind
        )

      case WeeklyScheduleEditor.encode_json(prop.value) do
        {:ok, draft_json} ->
          Map.merge(calendar, %{
            editor: :weekly_schedule,
            property: prop,
            mode: :weekdays,
            active_day: 1,
            draft: draft,
            value_kind: value_kind,
            draft_json: draft_json,
            field_error: nil,
            json_error: nil,
            submit_error: nil
          })

        {:error, reason} ->
          Map.merge(calendar, %{
            editor: :weekly_schedule,
            property: prop,
            mode: :json,
            active_day: 1,
            draft: draft,
            value_kind: value_kind,
            draft_json: "",
            field_error: format_editor_error(reason),
            json_error: nil,
            submit_error: nil
          })
      end
    else
      build_generic_write_property_modal(socket, prop)
    end
  end

  defp build_generic_write_property_modal(socket, prop) do
    editor_opts = write_property_editor_opts(%{property: prop}, socket)
    form_fields = ComplexPropertyEditor.form_fields(prop.value, editor_opts)

    case ComplexPropertyEditor.encode_json(prop.value) do
      {:ok, draft_json} ->
        %{
          editor: :generic,
          property: prop,
          editor_mode: :fields,
          form_fields: form_fields,
          draft_fields: ComplexPropertyEditor.initial_field_params(form_fields),
          draft_value: prop.value,
          draft_json: draft_json,
          field_error: nil,
          json_error: nil,
          submit_error: nil
        }

      {:error, reason} ->
        %{
          editor: :generic,
          property: prop,
          editor_mode: :json,
          form_fields: form_fields,
          draft_fields: ComplexPropertyEditor.initial_field_params(form_fields),
          draft_value: prop.value,
          draft_json: "",
          field_error: format_editor_error(reason),
          json_error: nil,
          submit_error: nil
        }
    end
  end

  defp refresh_write_property_fields(modal, draft_value, editor_opts) do
    form_fields = ComplexPropertyEditor.form_fields(draft_value, editor_opts)

    draft_json =
      case ComplexPropertyEditor.encode_json(draft_value) do
        {:ok, json} -> json
        {:error, _reason} -> Map.get(modal, :draft_json, "")
      end

    %{
      modal
      | draft_value: draft_value,
        form_fields: form_fields,
        draft_fields: ComplexPropertyEditor.initial_field_params(form_fields),
        draft_json: draft_json,
        field_error: nil,
        json_error: nil,
        submit_error: nil
    }
  end

  # After a successful field apply: if the editable path set changed (CHOICE branch,
  # encoding shape, etc.), rebuild form_fields/draft_fields from draft_value so the
  # modal shows the new branch. Otherwise keep the submitted draft_fields for typing.
  defp apply_write_property_field_change(modal, updated_value, submitted_fields, editor_opts) do
    new_form_fields = ComplexPropertyEditor.form_fields(updated_value, editor_opts)

    if form_field_paths(modal.form_fields) == form_field_paths(new_form_fields) do
      %{
        modal
        | draft_fields: submitted_fields,
          draft_value: updated_value,
          form_fields: new_form_fields,
          field_error: nil,
          submit_error: nil
      }
    else
      refresh_write_property_fields(modal, updated_value, editor_opts)
    end
  end

  defp form_field_paths(fields) when is_list(fields) do
    fields
    |> Enum.map(& &1.path)
    |> Enum.sort()
  end

  defp form_field_paths(_fields), do: []

  defp update_weekly_schedule_day(socket, modal, entries) do
    %{draft: draft, active_day: active_day, value_kind: value_kind} = modal
    days = WeeklyScheduleEditor.draft_days(draft)

    {updated_days, field_error} =
      Enum.map_reduce(days, nil, fn day, err ->
        if day.index == active_day do
          case WeeklyScheduleEditor.apply_day_entries(day, entries, value_kind) do
            {:ok, updated} -> {updated, err}
            {:error, reason} -> {day, format_editor_error(reason)}
          end
        else
          {day, err}
        end
      end)

    {:noreply,
     assign(socket, :write_property_modal, %{
       modal
       | draft: %{draft | days: updated_days},
         field_error: field_error,
         submit_error: nil
     })}
  end

  defp close_write_property_modal(socket) do
    case socket.assigns.write_property_modal do
      %{editor: :weekly_schedule, calendar_confirm: %{} = _confirm} = modal ->
        assign(socket, :write_property_modal, %{modal | calendar_confirm: nil})

      %{editor: :weekly_schedule, calendar_dialog: %{} = _dialog} = modal ->
        assign(socket, :write_property_modal, %{modal | calendar_dialog: nil})

      %{editor: :weekly_schedule, calendar_menu: %{} = _menu} = modal ->
        assign(socket, :write_property_modal, %{modal | calendar_menu: nil})

      _modal ->
        assign(socket, :write_property_modal, nil)
    end
  end

  defp write_weekly_schedule_modal(socket, modal) do
    priority = socket.assigns.write_priority
    changed? = ScheduleCalendarHandlers.exception_changed?(modal)
    write_opts = if changed?, do: [silent: true], else: []

    with :ok <- ScheduleCalendarHandlers.exception_ready?(modal),
         {:ok, property} <- parse_property(modal.property.property),
         {:ok, parsed} <- decode_write_property_modal(modal),
         {:ok, socket} <- do_write_property(socket, property, parsed, priority, write_opts),
         {:ok, socket} <- write_changed_exception(socket, modal, priority, changed?) do
      {:noreply, assign(socket, :write_property_modal, nil)}
    else
      {:error, :missing_exception_schedule} ->
        {:noreply,
         put_modal_submit_error(
           socket,
           gt("Der Ausnahmeplan fehlt. Ausnahmeänderungen können nicht geschrieben werden.")
         )}

      {:error, :unsupported_exception_schedule} ->
        {:noreply,
         put_modal_submit_error(
           socket,
           gt(
             "Der Ausnahmeplan kann nicht geschrieben werden, weil sein Format nicht unterstützt wird."
           )
         )}

      {:error, :empty_value} ->
        {:noreply, put_modal_submit_error(socket, gt("Bitte einen Wert eingeben."))}

      {:error, :invalid_atom} ->
        {:noreply, put_modal_submit_error(socket, gt("Ungültiger Enum-Wert im JSON."))}

      {:error, %Jason.DecodeError{}} ->
        {:noreply, put_modal_submit_error(socket, gt("Ungültiges JSON."))}

      {:error, {:exception_after_weekly, {:write_failed, reason}}} ->
        {:noreply,
         socket
         |> put_flash(:info, gt("Wochenplan geschrieben."))
         |> modal_action_failed(:write_property, reason)}

      {:error, {:exception_after_weekly, {:read_back_failed, reason}}} ->
        {:noreply,
         socket
         |> put_flash(:info, gt("Wochenplan geschrieben."))
         |> modal_action_failed(:read_back_property, reason)}

      {:error, {:exception_after_weekly, {:verify_mismatch, property, _written, read}}} ->
        {:noreply,
         socket
         |> put_flash(:info, gt("Wochenplan geschrieben."))
         |> modal_verify_mismatch(property, read)}

      {:error, {:exception_after_weekly, reason}} ->
        {:noreply,
         socket
         |> put_flash(:info, gt("Wochenplan geschrieben."))
         |> assign(:writing_property, nil)
         |> put_modal_submit_error(
           gt("Ungültiger Wert: %{reason}", reason: format_editor_error(reason))
         )}

      {:error, {:write_failed, reason}} ->
        {:noreply, modal_action_failed(socket, :write_property, reason)}

      {:error, {:read_back_failed, reason}} ->
        {:noreply, modal_action_failed(socket, :read_back_property, reason)}

      {:error, {:verify_mismatch, property, _written, read}} ->
        {:noreply, modal_verify_mismatch(socket, property, read)}

      {:error, reason} ->
        {:noreply,
         socket
         |> assign(:writing_property, nil)
         |> put_modal_submit_error(
           gt("Ungültiger Wert: %{reason}", reason: format_editor_error(reason))
         )}
    end
  end

  defp write_changed_exception(socket, _modal, _priority, false), do: {:ok, socket}

  defp write_changed_exception(socket, modal, priority, true) do
    case ExceptionScheduleEditor.to_bacnet(modal.exception_draft, modal.value_kind) do
      {:ok, events} ->
        case do_write_property(socket, :exception_schedule, events, priority,
               message: gt("Wochenplan und Ausnahmeplan geschrieben.")
             ) do
          {:ok, socket} -> {:ok, socket}
          {:error, reason} -> {:error, {:exception_after_weekly, reason}}
        end

      {:error, reason} ->
        {:error, {:exception_after_weekly, reason}}
    end
  end

  defp format_schedule_mode_errors(modal) do
    modal
    |> format_schedule_mode_error(:field_error)
    |> format_schedule_mode_error(:json_error)
  end

  defp format_schedule_mode_error(modal, key) do
    case Map.get(modal, key) do
      nil -> modal
      message when is_binary(message) -> modal
      %Jason.DecodeError{} -> Map.put(modal, key, gt("Ungültiges JSON."))
      reason -> Map.put(modal, key, format_editor_error(reason))
    end
  end

  defp put_modal_submit_error(socket, message) do
    case socket.assigns.write_property_modal do
      %{} = modal ->
        assign(socket, :write_property_modal, Map.put(modal, :submit_error, message))

      _socket ->
        put_flash(socket, :error, message)
    end
  end

  defp modal_action_failed(socket, action, reason) do
    message = ErrorMessage.for_action(action, reason)
    detail = ErrorMessage.detail(reason)

    socket
    |> assign(:writing_property, nil)
    |> push_event("log_error", %{
      "action" => Atom.to_string(action),
      "message" => message,
      "detail" => detail
    })
    |> put_modal_submit_error(message)
  end

  defp modal_verify_mismatch(socket, property, read_value) do
    socket
    |> assign(:writing_property, nil)
    |> apply_read_property(property, read_value)
    |> put_modal_submit_error(
      gt(
        "Geschriebener Wert weicht vom gelesenen Wert ab: %{value}",
        value: PropertyFormatter.format_value(read_value, nil)
      )
    )
  end

  defp refresh_property_value(prop, value, object, at \\ nil)

  # log_buffer is only useful via ReadRange (trend chart); never dump the list.
  defp refresh_property_value(%{property: :log_buffer} = prop, _value, _object, at) do
    display = PropertyDisplay.build(nil)

    Map.merge(prop, %{
      value: nil,
      value_display: display,
      value_formatted: display.formatted,
      updated_at: at || DateTime.utc_now()
    })
  end

  defp refresh_property_value(prop, value, object, at) do
    value =
      if prop.property == :present_value do
        PropertyFormatter.coerce_present_value(value, object, prop)
      else
        value
      end

    display_opts =
      if BinaryPV.binary_object?(object), do: [object: object], else: []

    display = PropertyDisplay.build(value, display_opts)

    formatted = multistate_state_property_formatted(prop, value, object, display)

    display = Map.put(display, :formatted, formatted)

    refreshed =
      Map.merge(prop, %{
        value: value,
        value_display: display,
        value_formatted: formatted,
        type: PropertyFormatter.display_kind_type_label(display.kind) || prop.type,
        updated_at: at || DateTime.utc_now()
      })

    if MultistateState.state_value_property?(refreshed.property) or
         BinaryPV.value_property?(refreshed.property) or
         refreshed.property == :priority_array do
      case PropertyWriter.enrich_properties([refreshed], object) do
        [enriched | _rest] -> enriched
        _properties -> refreshed
      end
    else
      refreshed
    end
  end

  defp multistate_state_property_formatted(
         %{property: :present_value} = prop,
         value,
         object,
         _display
       ) do
    PropertyFormatter.format_present_value(value, object, prop)
  end

  defp multistate_state_property_formatted(
         %{property: :relinquish_default},
         value,
         object,
         display
       ) do
    cond do
      MultistateState.multistate_object?(object) ->
        MultistateState.format_present_value(value, object) || display.formatted

      BinaryPV.binary_object?(object) ->
        BinaryPV.format_value(value, object) || display.formatted

      true ->
        display.formatted
    end
  end

  defp multistate_state_property_formatted(
         %{property: :priority_array},
         value,
         object,
         display
       ) do
    if BinaryPV.binary_object?(object) do
      PropertyDisplay.build(value, object: object).formatted
    else
      display.formatted
    end
  end

  defp multistate_state_property_formatted(_prop, _value, _object, display), do: display.formatted

  defp refresh_alarm_popup(socket) do
    ActiveAlarmsAssigns.refresh(socket,
      device_id: socket.assigns.device_id,
      objects: socket.assigns.device_objects
    )
  end

  defp refresh_alarm_state(socket) do
    device_id = socket.assigns.device_id

    socket
    |> assign(:alarm_summary, AlarmEvent.summary(device_id))
    |> assign(
      :alarm_tab_count,
      ActiveAlarms.count(
        device_id: device_id,
        objects: socket.assigns.device_objects
      )
    )
  end

  defp sync_device_object_flags(socket, object, flags, at) when is_map(object) do
    device_objects =
      Enum.map(socket.assigns.device_objects, fn obj ->
        if obj.type == object.type and obj.instance == object.instance do
          Map.merge(obj, %{status_flags: flags, updated_at: at})
        else
          obj
        end
      end)

    assign(socket, :device_objects, device_objects)
  end

  defp assign_object_nav_targets(socket, object, properties, device_objects) do
    targets =
      if object do
        TrendLogNavigation.targets_for_object(
          socket.assigns.device_id,
          object,
          device_objects,
          properties,
          device_instance(socket.assigns.device),
          object_nav_url_opts(socket)
        )
      else
        []
      end

    socket
    |> assign(:object_nav_targets, targets)
    |> assign(:object_nav_menu_open, false)
  end

  defp device_instance(%{instance: instance}) when is_integer(instance), do: instance
  defp device_instance(_device), do: nil

  defp object_nav_url_opts(socket) do
    [
      device_id: socket.assigns.device_id,
      tab: socket.assigns.return_tab,
      search: socket.assigns.objects_search,
      types: socket.assigns.objects_type_filter,
      status: socket.assigns.objects_status_filter,
      sort: socket.assigns.objects_sort_by,
      dir: socket.assigns.objects_sort_dir,
      alarm_view: socket.assigns.return_alarm_view,
      cov_view: socket.assigns.return_cov_view,
      hierarchy_view: socket.assigns.return_hierarchy_view,
      hierarchy_path: socket.assigns.return_hierarchy_path,
      h_split: HierarchySplit.encode(socket.assigns.return_hierarchy_split)
    ]
  end

  defp find_object_summary(loaded, object_id) do
    Enum.find(loaded.objects, fn obj ->
      obj.type == object_id.type and obj.instance == object_id.instance
    end) || DeviceSession.device_object_summary(loaded, object_id)
  end

  defp cached_device_objects(device_id) do
    if :ets.whereis(:bacview_objects) == :undefined do
      []
    else
      case :ets.lookup(:bacview_objects, device_id) do
        [{^device_id, objects}] when is_list(objects) -> objects
        _device_id -> []
      end
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      locale={@locale}
      locale_version={@locale_version}
      show_shortcuts={@show_shortcuts}
      shortcuts_context={:object}
      read_property={@read_property}
      multi_ede_export={@multi_ede_export}
      property_export={@property_export}
    >
      <:topbar_end>
        <%= for _ <- [@locale_version] do %>
          <ActiveAlarmsPopup.active_alarms_badge
            count={@alarm_tab_count}
            open={@alarm_popup_open}
            locale={@locale}
            locale_version={@locale_version}
          />
          <ActiveCovSubscriptionsPopup.active_cov_badge
            count={@cov_count}
            open={@cov_popup_open}
            locale={@locale}
            locale_version={@locale_version}
          />
        <% end %>
      </:topbar_end>

      <%= for _ <- [
            {@locale_version, @loading, @properties_loading, @properties_progress,
             @property_load_recovery, @recovery_applied}
          ] do %>
        <div
          :if={!@properties_loading && @recovery_applied}
          id="property-recovery-applied-banner"
          class="mx-5 mt-3 rounded-lg border border-[var(--bac-accent)]/25 bg-[var(--bac-accent)]/8 px-4 py-2 text-xs text-[var(--bac-text)]"
          role="status"
        >
          {t(
            @locale,
            @locale_version,
            "Eigenschaften wurden mit reduzierter Validierung gelesen (%{mode}).",
            mode: recovery_mode_label(@recovery_applied)
          )}
        </div>

        <div :if={!@properties_loading && @property_load_recovery} class="px-5">
          <DeviceScanRecovery.property_load_recovery_panel
            recovery={@property_load_recovery}
            retrying?={@properties_loading}
            locale={@locale}
            locale_version={@locale_version}
          />
        </div>

        <ObjectDetail.object_detail
          device={@device}
          object={@object}
          properties={@properties}
          unknown_properties={@unknown_properties}
          loading={@loading}
          properties_loading={@properties_loading}
          properties_progress={@properties_progress}
          subscribed_keys={@subscribed_keys}
          write_priority={@write_priority}
          writing_property={@writing_property}
          return_tab={@return_tab}
          return_alarm_view={@return_alarm_view}
          return_cov_view={@return_cov_view}
          return_hierarchy_view={@return_hierarchy_view}
          return_hierarchy_path={@return_hierarchy_path}
          return_hierarchy_split={@return_hierarchy_split}
          objects_search={@objects_search}
          objects_type_filter={@objects_type_filter}
          objects_status_filter={@objects_status_filter}
          objects_sort_by={@objects_sort_by}
          objects_sort_dir={@objects_sort_dir}
          object_nav_targets={@object_nav_targets}
          object_nav_menu_open={@object_nav_menu_open}
          properties_sort_by={@properties_sort_by}
          properties_sort_dir={@properties_sort_dir}
          unknown_properties_sort_by={@unknown_properties_sort_by}
          unknown_properties_sort_dir={@unknown_properties_sort_dir}
          unknown_properties_editing={@unknown_properties_editing}
          unknown_property_hex_keys={@unknown_property_hex_keys}
          property_hex_keys={@property_hex_keys}
          property_enum_free_keys={@property_enum_free_keys}
          file_metadata={@file_metadata}
          file_content={@file_content}
          file_transfer_busy={@file_transfer_busy}
          uploads={@uploads}
          locale={@locale}
          locale_version={@locale_version}
        />
      <% end %>

      <Layouts.app_footer locale={@locale} locale_version={@locale_version} />
    </Layouts.app>

    <ActiveAlarmsPopup.active_alarms_panel
      open={@alarm_popup_open}
      entries={@active_alarm_entries}
      show_device={false}
      locale={@locale}
      locale_version={@locale_version}
    />

    <ActiveCovSubscriptionsPopup.active_cov_panel
      open={@cov_popup_open}
      entries={@active_cov_entries}
      locale={@locale}
      locale_version={@locale_version}
    />

    <LogViewerModal.modal
      open={@log_viewer_open}
      entries={@log_viewer_entries}
      level_filter={@log_viewer_level}
      log_path={@log_path}
      locale={@locale}
      locale_version={@locale_version}
    />

    <CovNotificationChartModal.modal
      :if={@cov_chart_modal_open && @cov_chart_subscription}
      subscription={@cov_chart_subscription}
      object={@cov_chart_object}
      loading={@cov_chart_loading}
      error={@cov_chart_error}
      start_value={@cov_chart_start}
      end_value={@cov_chart_end}
      has_data={@cov_chart_has_data}
      record_count={@cov_chart_record_count}
      locale={@locale}
      locale_version={@locale_version}
    />

    <WriteWeeklyScheduleModal.modal
      :if={@write_property_modal && @object && @write_property_modal.editor == :weekly_schedule}
      object={@object}
      property={@write_property_modal.property}
      properties={@properties}
      device_objects={@device_objects}
      mode={@write_property_modal.mode}
      active_day={@write_property_modal.active_day}
      draft={@write_property_modal.draft}
      value_kind={@write_property_modal.value_kind}
      draft_json={@write_property_modal.draft_json}
      field_error={@write_property_modal.field_error}
      json_error={@write_property_modal.json_error}
      submit_error={@write_property_modal.submit_error}
      exception_draft={@write_property_modal.exception_draft}
      exception_error={@write_property_modal.exception_error}
      exception_calendars={@write_property_modal.exception_calendars}
      schedule_default={@write_property_modal.schedule_default}
      calendar_week={@write_property_modal.calendar_week}
      calendar_menu={@write_property_modal.calendar_menu}
      calendar_dialog={@write_property_modal.calendar_dialog}
      calendar_confirm={Map.get(@write_property_modal, :calendar_confirm)}
      write_priority={@write_priority}
      writing={@writing_property == @write_property_modal.property.property}
      locale={@locale}
      locale_version={@locale_version}
    />

    <TrendLogChartModal.modal
      :if={@trend_chart_modal_open && @object}
      object={@object}
      loading={@trend_chart_loading}
      error={@trend_chart_error}
      start_value={@trend_chart_start}
      end_value={@trend_chart_end}
      has_data={@trend_chart_has_data}
      record_count={@trend_chart_record_count}
      locale={@locale}
      locale_version={@locale_version}
    />

    <WritePropertyModal.modal
      :if={@write_property_modal && @object && @write_property_modal.editor != :weekly_schedule}
      object={@object}
      property={@write_property_modal.property}
      editor_mode={@write_property_modal.editor_mode}
      form_fields={@write_property_modal.form_fields}
      draft_fields={@write_property_modal.draft_fields}
      draft_value={@write_property_modal.draft_value}
      draft_json={@write_property_modal.draft_json}
      field_error={@write_property_modal.field_error}
      json_error={@write_property_modal.json_error}
      submit_error={@write_property_modal.submit_error}
      write_priority={@write_priority}
      writing={@writing_property == @write_property_modal.property.property}
      locale={@locale}
      locale_version={@locale_version}
    />
    """
  end

  defp load_trend_chart_data(
         device_id,
         object_id,
         start_value,
         end_value,
         properties,
         device_objects,
         existing_records
       ) do
    with {:ok, all_records} <- fetch_trend_chart_records(device_id, object_id, existing_records),
         {:ok, filtered, start_dt, end_dt} <-
           select_trend_chart_records(all_records, start_value, end_value) do
      refs = TrendLogChart.property_refs_from_properties(properties)
      units = trend_log_units(properties)

      data =
        TrendLogChart.build(filtered, object_id,
          property_refs: refs,
          device_objects: device_objects,
          object_units: units,
          start_dt: start_dt,
          end_dt: end_dt
        )

      {:ok,
       %{
         data: data,
         records: filtered,
         all_records: all_records,
         start_dt: start_dt,
         end_dt: end_dt
       }}
    end
  end

  defp fetch_trend_chart_records(_device_id, _object_id, records) when records != [],
    do: {:ok, records}

  defp fetch_trend_chart_records(device_id, object_id, _device_id),
    do: TrendLogReader.fetch_all(device_id, object_id)

  defp select_trend_chart_records(all_records, start_value, end_value) do
    if blank_trend_chart_range?(start_value) and blank_trend_chart_range?(end_value) do
      {start_dt, end_dt} = TrendLogChart.range_from_records(all_records)
      filtered = TrendLogReader.records_for_range(all_records, :all)
      {:ok, filtered, start_dt, end_dt}
    else
      with {:ok, start_dt} <- parse_trend_chart_range(start_value, :start),
           {:ok, end_dt} <- parse_trend_chart_range(end_value, :end),
           :ok <- validate_trend_chart_range(start_dt, end_dt) do
        filtered = TrendLogReader.records_for_range(all_records, {start_dt, end_dt})
        {:ok, filtered, start_dt, end_dt}
      end
    end
  end

  defp blank_trend_chart_range?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank_trend_chart_range?(_value), do: true

  defp parse_trend_chart_range(value, _fallback) when is_binary(value) do
    case TrendLogChart.parse_form_value(value) do
      {:ok, dt} -> {:ok, dt}
      :error -> {:error, :invalid_datetime_range}
    end
  end

  defp parse_trend_chart_range(_value2, _value), do: {:error, :invalid_datetime_range}

  defp parse_trend_chart_datetime(value) when is_binary(value) do
    case TrendLogChart.parse_form_value(value) do
      {:ok, dt} -> dt
      :error -> nil
    end
  end

  defp parse_trend_chart_datetime(_value), do: nil

  defp validate_trend_chart_range(start_dt, end_dt) do
    if NaiveDateTime.compare(start_dt, end_dt) == :gt do
      {:error, :invalid_datetime_range}
    else
      :ok
    end
  end

  defp trend_log_units(properties) do
    case Enum.find(properties, &(&1.property == :units)) do
      %{value: unit} when is_atom(unit) -> unit
      _properties -> nil
    end
  end

  defp chart_has_data?(data), do: BacViewWeb.ChartEventPayload.has_data?(data)

  defp trend_chart_download(socket, format) do
    case socket.assigns.trend_chart_data do
      data when is_map(data) ->
        object = socket.assigns.object
        start_dt = parse_trend_chart_datetime(socket.assigns.trend_chart_start)
        end_dt = parse_trend_chart_datetime(socket.assigns.trend_chart_end)

        {content, mime, ext} =
          case format do
            :json ->
              {TrendLogExport.to_json(data, object: object, start_dt: start_dt, end_dt: end_dt),
               "application/json", "json"}

            _socket ->
              {TrendLogExport.to_csv(data), "text/csv", "csv"}
          end

        filename = TrendLogExport.filename(object.type, object.instance, start_dt, end_dt, ext)

        push_event(socket, "download_file", %{
          content: content,
          filename: filename,
          mime: mime
        })

      _socket ->
        socket
    end
  end

  defp trend_chart_event_payload(data) do
    BacViewWeb.ChartEventPayload.build(data,
      empty_label: gt("Keine plottbaren Datensätze im gewählten Zeitraum.")
    )
  end

  defp file_object?(socket) do
    match?(%{type: :file}, socket.assigns.object)
  end
end
