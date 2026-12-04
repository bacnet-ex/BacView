defmodule BacViewWeb.ScheduleCalendarHandlers do
  @moduledoc false

  alias BACnet.Protocol.ObjectIdentifier

  alias BacView.BACnet.DeviceSession
  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.ScheduleCalendar
  alias BacView.BACnet.Protocol.ScheduleRange
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor
  alias BacView.Text
  alias BacView.Timezone

  @minute_hundredths 6_000
  @exception_absent [absent: "null"]

  @spec initial_calendar([map()] | nil, integer() | nil, WeeklyScheduleEditor.value_kind()) ::
          map()
  def initial_calendar(properties, device_id, value_kind) do
    properties = if is_list(properties), do: properties, else: []

    exception_property =
      Enum.find(properties, &match?(%{property: :exception_schedule}, &1))

    {draft, error} = load_draft(exception_property, value_kind)

    %{
      exception_property: exception_property,
      exception_draft: draft,
      exception_snapshot: draft,
      exception_error: error,
      exception_calendars: load_calendars(device_id, draft),
      schedule_default: default_value(properties),
      calendar_week: ScheduleCalendar.beginning_of_week(DateTime.to_date(Timezone.now())),
      calendar_menu: nil,
      calendar_dialog: nil,
      calendar_confirm: nil
    }
  end

  @spec exception_ready?(map()) :: :ok | {:error, term()}
  def exception_ready?(%{exception_draft: draft, exception_snapshot: draft}), do: :ok

  def exception_ready?(%{exception_error: :missing}), do: {:error, :missing_exception_schedule}

  def exception_ready?(%{exception_error: :unsupported}),
    do: {:error, :unsupported_exception_schedule}

  def exception_ready?(%{exception_draft: draft, value_kind: value_kind}) do
    case ExceptionScheduleEditor.to_bacnet(draft, value_kind) do
      {:ok, _events} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  def exception_ready?(_modal), do: :ok

  @spec exception_changed?(map()) :: boolean()
  def exception_changed?(%{
        exception_draft: draft,
        exception_snapshot: snapshot,
        exception_error: nil
      }) do
    draft != snapshot
  end

  def exception_changed?(_modal), do: false

  @spec switch_mode(map(), :weekdays | :json | :calendar) :: map()
  def switch_mode(%{mode: mode} = modal, mode), do: modal

  def switch_mode(modal, :json) do
    case export_weekly_json(modal) do
      {:ok, json} ->
        updated = %{
          modal
          | mode: :json,
            draft_json: json,
            json_error: nil,
            field_error: nil,
            calendar_menu: nil,
            calendar_dialog: nil
        }

        Map.put(updated, :calendar_confirm, nil)

      {:error, reason} ->
        %{modal | field_error: reason}
    end
  end

  def switch_mode(%{mode: :json} = modal, target) when target in [:weekdays, :calendar] do
    case import_weekly_json(modal) do
      {:ok, draft} ->
        updated = %{
          modal
          | mode: target,
            draft: draft,
            field_error: nil,
            json_error: nil,
            calendar_menu: nil,
            calendar_dialog: nil
        }

        Map.put(updated, :calendar_confirm, nil)

      {:error, reason} ->
        %{modal | json_error: reason}
    end
  end

  def switch_mode(modal, target) when target in [:weekdays, :calendar] do
    updated = %{
      modal
      | mode: target,
        field_error: nil,
        json_error: nil,
        calendar_menu: nil,
        calendar_dialog: nil
    }

    Map.put(updated, :calendar_confirm, nil)
  end

  @spec apply(String.t(), map(), map()) :: map()
  def apply("schedule_calendar_drag", params, modal), do: drag(modal, params)
  def apply("schedule_calendar_menu", params, modal), do: open_menu(modal, params)
  def apply("schedule_calendar_edit", params, modal), do: open_edit(modal, params)

  def apply("schedule_calendar_open_exception", params, modal),
    do: open_empty_exception(modal, params["exception_id"])

  def apply("schedule_calendar_close_menu", _params, modal), do: %{modal | calendar_menu: nil}

  def apply("schedule_calendar_close_dialog", _params, modal),
    do: %{modal | calendar_dialog: nil}

  def apply("schedule_calendar_week", params, modal), do: shift_week(modal, params["shift"])
  def apply("schedule_calendar_pick_week", params, modal), do: pick_week(modal, params["date"])
  def apply("schedule_calendar_new_weekly", _params, modal), do: new_weekly(modal)
  def apply("schedule_calendar_new_exception", _params, modal), do: new_exception(modal)

  def apply("schedule_calendar_add_exception", params, modal),
    do: add_exception(modal, params["exception_id"])

  def apply("schedule_calendar_save", params, modal), do: save_dialog(modal, params)
  def apply("schedule_calendar_delete", _params, modal), do: delete_block(modal)

  def apply("schedule_calendar_delete_exception", params, modal),
    do: delete_exception(modal, params["exception_id"])

  def apply("schedule_calendar_ask_delete_entry", params, modal),
    do: ask_delete_entry(modal, params)

  def apply("schedule_calendar_ask_delete_exception", params, modal),
    do: ask_delete_exception(modal, params)

  def apply("schedule_calendar_close_confirm", _params, modal),
    do: Map.put(modal, :calendar_confirm, nil)

  def apply("schedule_calendar_confirm_delete", _params, modal),
    do: confirm_pending_delete(modal)

  def apply(_event, _params, modal), do: modal

  defp drag(modal, %{"gesture" => gesture} = params)
       when gesture in ["move", "copy", "resize-start", "resize-end"] do
    rebase_block(modal, params, gesture)
  end

  defp drag(modal, params) do
    with {:ok, date} <- parse_date(params["date"]),
         {:ok, start_offset} <- minutes_to_offset(params["start_minutes"]),
         {:ok, end_offset} <- minutes_to_offset(params["end_minutes"]),
         :ok <- span_ok(start_offset, end_offset) do
      open_drag_create(modal, date, start_offset, end_offset)
    else
      _error -> modal
    end
  end

  defp open_drag_create(modal, date, start_offset, end_offset) do
    winner =
      ExceptionScheduleEditor.winning_event(
        modal.exception_draft,
        date,
        exception_calendars(modal)
      )

    if is_nil(modal.exception_error) && is_binary(exception_id(winner)) do
      open_add_exception(modal, winner, start_offset, end_offset)
    else
      open_weekly_dialog(modal, date, start_offset, end_offset, :create, nil, nil)
    end
  end

  defp exception_id(%{id: id}) when is_binary(id), do: id
  defp exception_id(_winner), do: nil

  defp exception_calendars(%{exception_calendars: calendars}) when is_map(calendars),
    do: calendars

  defp exception_calendars(_modal), do: %{}

  defp rebase_block(modal, params, gesture) do
    case gesture_offsets(params, gesture) do
      {:ok, start_offset, end_offset} ->
        case rebase_source(modal, params, gesture, start_offset, end_offset) do
          {:ok, updated} ->
            %{
              updated
              | calendar_menu: nil,
                calendar_dialog: nil,
                field_error: nil,
                submit_error: nil
            }

          {:error, _reason} ->
            modal
        end

      :error ->
        modal
    end
  end

  defp gesture_offsets(params, "resize-start") do
    case drag_offset(params, "start") do
      {:ok, start_offset} -> {:ok, start_offset, nil}
      _error -> :error
    end
  end

  defp gesture_offsets(params, "resize-end") do
    case drag_offset(params, "end") do
      {:ok, end_offset} -> {:ok, nil, end_offset}
      _error -> :error
    end
  end

  defp gesture_offsets(params, gesture) when gesture in ["move", "copy"] do
    with {:ok, start_offset} <- drag_offset(params, "start"),
         {:ok, end_offset} <- drag_offset(params, "end"),
         :ok <- span_ok(start_offset, end_offset) do
      {:ok, start_offset, end_offset}
    else
      _error -> :error
    end
  end

  defp gesture_offsets(_params, _gesture), do: :error

  defp rebase_source(
         modal,
         %{"source" => "exception", "exception_id" => id, "entry_id" => entry_id} = params,
         gesture,
         start_offset,
         end_offset
       )
       when is_binary(id) and id != "" and is_binary(entry_id) do
    source = {:exception, id}

    with {:ok, target} <- drop_target(modal, params, source, gesture) do
      apply_container_gesture(
        modal,
        source,
        target,
        entry_id,
        gesture,
        start_offset,
        end_offset
      )
    end
  end

  defp rebase_source(
         modal,
         %{"source" => "weekly", "weekday" => weekday, "entry_id" => entry_id} = params,
         gesture,
         start_offset,
         end_offset
       )
       when is_binary(entry_id) do
    with {:ok, source_weekday} <- parse_weekday(weekday),
         {:ok, target} <- drop_target(modal, params, {:weekly, source_weekday}, gesture) do
      apply_container_gesture(
        modal,
        {:weekly, source_weekday},
        target,
        entry_id,
        gesture,
        start_offset,
        end_offset
      )
    end
  end

  defp rebase_source(_modal, _params, _gesture, _start_offset, _end_offset),
    do: {:error, :not_found}

  # A drag that stays on its day keeps the schedule that was grabbed. Another
  # day uses the schedule drawn in that column. The same exception owns every
  # day it covers, so that drop only changes the time.
  defp resolve_drop(modal, source, drop_date, source_date) do
    target = visible_container(modal, drop_date)

    if source_date == drop_date or target == source do
      source
    else
      target
    end
  end

  defp drop_target(_modal, _params, source, gesture)
       when gesture in ["resize-start", "resize-end"] do
    {:ok, source}
  end

  defp drop_target(modal, params, source, gesture) when gesture in ["move", "copy"] do
    case target_date(params) do
      {:ok, date} -> {:ok, resolve_drop(modal, source, date, source_date(params))}
      :missing -> {:ok, source}
      :error -> {:error, :invalid_date}
    end
  end

  defp drop_target(_modal, _params, _source, _gesture), do: {:error, :invalid_span}

  defp visible_container(modal, %Date{} = date) do
    winner =
      ExceptionScheduleEditor.winning_event(
        modal.exception_draft,
        date,
        exception_calendars(modal)
      )

    visible_winner(modal.exception_error, exception_id(winner), date)
  end

  defp visible_winner(nil, id, _date) when is_binary(id), do: {:exception, id}
  defp visible_winner(_error, _id, %Date{} = date), do: {:weekly, Date.day_of_week(date)}

  defp target_date(%{"date" => value}) when is_binary(value) and value != "" do
    case parse_date(value) do
      {:ok, date} -> {:ok, date}
      _error -> :error
    end
  end

  defp target_date(_params), do: :missing

  defp source_date(%{"source_date" => value}) when is_binary(value) and value != "" do
    case parse_date(value) do
      {:ok, date} -> date
      _error -> nil
    end
  end

  defp source_date(_params), do: nil

  defp apply_container_gesture(
         modal,
         source,
         source,
         entry_id,
         gesture,
         start_offset,
         end_offset
       )
       when gesture in ["move", "resize-start", "resize-end"] do
    rebase_container(modal, source, entry_id, gesture, start_offset, end_offset)
  end

  defp apply_container_gesture(modal, source, source, entry_id, "copy", start_offset, end_offset) do
    duplicate_in(modal, source, entry_id, start_offset, end_offset)
  end

  defp apply_container_gesture(
         modal,
         source,
         target,
         entry_id,
         "copy",
         start_offset,
         end_offset
       )
       when source != target do
    transfer_between(modal, source, target, entry_id, :copy, start_offset, end_offset)
  end

  defp apply_container_gesture(
         modal,
         source,
         target,
         entry_id,
         "move",
         start_offset,
         end_offset
       )
       when source != target do
    transfer_between(modal, source, target, entry_id, :move, start_offset, end_offset)
  end

  defp apply_container_gesture(
         _modal,
         _source,
         _target,
         _entry_id,
         _gesture,
         _start_offset,
         _end_offset
       ),
       do: {:error, :invalid_span}

  defp rebase_container(modal, container, entry_id, gesture, start_offset, end_offset) do
    case rebase_entries(
           container_entries(modal, container),
           entry_id,
           gesture,
           start_offset,
           end_offset,
           modal.schedule_default,
           container_opts(container)
         ) do
      {:ok, entries} -> put_entries(modal, container, entries)
      {:error, reason} -> {:error, reason}
    end
  end

  defp duplicate_in(modal, container, entry_id, start_offset, end_offset) do
    with {:ok, entry} <- container_entry(modal, container, entry_id) do
      entries = container_entries(modal, container)

      if same_span?(entries, entry_id, start_offset, end_offset) do
        {:ok, modal}
      else
        place_window(modal, container, start_offset, end_offset, entry)
      end
    end
  end

  defp transfer_between(modal, source, target, entry_id, mode, start_offset, end_offset) do
    with {:ok, entry} <- container_entry(modal, source, entry_id),
         {:ok, cleared} <- remove_source(modal, source, entry_id, mode) do
      place_window(cleared, target, start_offset, end_offset, entry)
    end
  end

  defp remove_source(modal, _container, _entry_id, :copy), do: {:ok, modal}

  defp remove_source(modal, container, entry_id, :move) do
    case ScheduleRange.delete(
           container_entries(modal, container),
           entry_id,
           modal.schedule_default,
           container_opts(container)
         ) do
      {:ok, entries} -> put_entries(modal, container, entries)
      {:error, reason} -> {:error, reason}
    end
  end

  defp place_window(modal, container, start_offset, end_offset, entry) do
    case ScheduleRange.place(
           container_entries(modal, container),
           start_offset,
           end_offset,
           entry.value,
           entry_kind(entry, modal),
           modal.schedule_default,
           container_opts(container)
         ) do
      {:ok, entries} -> put_entries(modal, container, entries)
      {:error, reason} -> {:error, reason}
    end
  end

  defp container_entry(modal, container, entry_id) do
    fetch_entry(container_entries(modal, container), entry_id)
  end

  defp container_entries(modal, {:weekly, weekday}) do
    ScheduleCalendar.day_entries(modal.draft, weekday)
  end

  defp container_entries(modal, {:exception, id}) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      nil -> []
      event -> event.entries
    end
  end

  defp container_opts({:exception, _id}), do: @exception_absent
  defp container_opts({:weekly, _weekday}), do: []

  defp put_entries(modal, {:weekly, weekday}, entries) do
    {:ok, %{modal | draft: ScheduleCalendar.put_day_entries(modal.draft, weekday, entries)}}
  end

  defp put_entries(modal, {:exception, id}, entries) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      nil ->
        {:error, :not_found}

      event ->
        draft =
          ExceptionScheduleEditor.replace_event(modal.exception_draft, %{event | entries: entries})

        {:ok, %{modal | exception_draft: draft}}
    end
  end

  defp fetch_entry(entries, entry_id) do
    case Enum.find(entries, &(&1.id == entry_id)) do
      nil -> {:error, :not_found}
      entry -> {:ok, entry}
    end
  end

  defp entry_kind(%{value_kind: kind}, _modal) when not is_nil(kind), do: kind
  defp entry_kind(_entry, modal), do: modal.value_kind

  defp same_span?(entries, entry_id, start_offset, end_offset) do
    match?(
      {:ok, ^start_offset, ^end_offset, _value},
      ScheduleRange.entry_span(entries, entry_id)
    )
  end

  defp rebase_entries(entries, entry_id, gesture, start_offset, end_offset, default_value, opts)

  defp rebase_entries(entries, entry_id, "move", start_offset, end_offset, default_value, opts) do
    ScheduleRange.move(entries, entry_id, start_offset, end_offset, default_value, opts)
  end

  defp rebase_entries(
         entries,
         entry_id,
         "resize-start",
         start_offset,
         _end_offset,
         default_value,
         opts
       ) do
    ScheduleRange.resize_start(entries, entry_id, start_offset, default_value, opts)
  end

  defp rebase_entries(
         entries,
         entry_id,
         "resize-end",
         _start_offset,
         end_offset,
         default_value,
         opts
       ) do
    ScheduleRange.resize_end(entries, entry_id, end_offset, default_value, opts)
  end

  defp rebase_entries(
         _entries,
         _entry_id,
         _gesture,
         _start_offset,
         _end_offset,
         _default_value,
         _opts
       ),
       do: {:error, :invalid_span}

  defp open_menu(modal, params) do
    with {:ok, date} <- parse_date(params["date"]),
         {:ok, minutes} <- parse_minutes(params["minutes"]),
         {:ok, x} <- parse_non_neg(params["x"]),
         {:ok, y} <- parse_non_neg(params["y"]) do
      exceptions =
        modal.exception_draft
        |> ExceptionScheduleEditor.matching_events(date, modal.exception_calendars)
        |> Enum.map(fn event ->
          %{id: event.id, period: event.period, priority: event.priority}
        end)

      %{
        modal
        | calendar_menu: %{
            date: Date.to_iso8601(date),
            minutes: minutes,
            x: x,
            y: y,
            exceptions: exceptions
          }
      }
    else
      _error -> modal
    end
  end

  defp open_edit(modal, %{"source" => "weekly"} = params) do
    case parse_weekday(params["weekday"]) do
      {:ok, weekday} -> open_weekly_edit(modal, weekday, params["entry_id"])
      _error -> modal
    end
  end

  defp open_edit(modal, %{"source" => "exception"} = params) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, params["exception_id"]) do
      nil -> modal
      event -> open_exception_edit(modal, event, params["entry_id"])
    end
  end

  defp open_edit(modal, _params), do: modal

  defp open_empty_exception(modal, event_id) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, event_id) do
      nil ->
        modal

      event ->
        {start_date, end_date} = period_date_inputs(event.period, modal.calendar_week)

        open_exception_dialog(modal, %{
          mode: :edit,
          title: :exception_edit,
          exception_id: event.id,
          entry_id: nil,
          period_editable?: ExceptionScheduleEditor.period_editable?(event.period),
          start_date: start_date,
          end_date: end_date,
          start_offset: 0,
          end_offset: @minute_hundredths,
          priority: event.priority,
          value: nil
        })
    end
  end

  defp open_weekly_edit(modal, weekday, entry_id) do
    entries = ScheduleCalendar.day_entries(modal.draft, weekday)

    case block_span(entries, entry_id, modal.schedule_default) do
      nil ->
        modal

      {start_offset, end_offset, value} ->
        date = Date.add(modal.calendar_week, weekday - 1)
        open_weekly_dialog(modal, date, start_offset, end_offset, :edit, entry_id, value)
    end
  end

  defp new_weekly(%{calendar_menu: %{date: date, minutes: minutes}} = modal) do
    case parse_date(date) do
      {:ok, parsed} ->
        {start_offset, end_offset} = default_span(minutes)
        open_weekly_dialog(modal, parsed, start_offset, end_offset, :create, nil, nil)

      _date ->
        modal
    end
  end

  defp new_weekly(modal), do: modal

  defp new_exception(%{exception_error: error} = modal) when not is_nil(error), do: modal

  defp new_exception(%{calendar_menu: %{date: date, minutes: minutes}} = modal) do
    case parse_date(date) do
      {:ok, parsed} ->
        {start_offset, end_offset} = default_span(minutes)

        open_exception_dialog(modal, %{
          mode: :create,
          title: :exception_create,
          exception_id: nil,
          entry_id: nil,
          period_editable?: true,
          start_date: Date.to_iso8601(parsed),
          end_date: Date.to_iso8601(parsed),
          start_offset: start_offset,
          end_offset: end_offset,
          priority: 16,
          value: nil
        })

      _date ->
        modal
    end
  end

  defp new_exception(modal), do: modal

  defp add_exception(%{exception_error: error} = modal, _event_id) when not is_nil(error),
    do: modal

  defp add_exception(%{calendar_menu: %{minutes: minutes}} = modal, event_id) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, event_id) do
      nil ->
        modal

      event ->
        {start_offset, end_offset} = default_span(minutes)
        open_add_exception(modal, event, start_offset, end_offset)
    end
  end

  defp add_exception(modal, _event_id), do: modal

  defp open_add_exception(modal, event, start_offset, end_offset) do
    {start_date, end_date} = period_date_inputs(event.period, modal.calendar_week)

    open_exception_dialog(modal, %{
      mode: :create,
      title: :exception_add,
      exception_id: event.id,
      entry_id: nil,
      period_editable?: ExceptionScheduleEditor.period_editable?(event.period),
      start_date: start_date,
      end_date: end_date,
      start_offset: start_offset,
      end_offset: end_offset,
      priority: event.priority,
      value: nil
    })
  end

  defp open_exception_edit(modal, event, entry_id) do
    case exception_span(event.entries, entry_id) do
      nil ->
        modal

      {start_offset, end_offset, value} ->
        {start_date, end_date} = period_date_inputs(event.period, modal.calendar_week)

        open_exception_dialog(modal, %{
          mode: :edit,
          title: :window_edit,
          exception_id: event.id,
          entry_id: entry_id,
          period_editable?: ExceptionScheduleEditor.period_editable?(event.period),
          start_date: start_date,
          end_date: end_date,
          start_offset: start_offset,
          end_offset: end_offset,
          priority: event.priority,
          value: value
        })
    end
  end

  defp shift_week(modal, "prev") do
    %{
      modal
      | calendar_week: ScheduleCalendar.shift_week(modal.calendar_week, :prev),
        calendar_menu: nil
    }
  end

  defp shift_week(modal, "next") do
    %{
      modal
      | calendar_week: ScheduleCalendar.shift_week(modal.calendar_week, :next),
        calendar_menu: nil
    }
  end

  defp shift_week(modal, "today") do
    today = ScheduleCalendar.beginning_of_week(DateTime.to_date(Timezone.now()))
    %{modal | calendar_week: today, calendar_menu: nil}
  end

  defp shift_week(modal, _shift), do: modal

  defp pick_week(modal, date) do
    case parse_date(date) do
      {:ok, parsed} ->
        %{
          modal
          | calendar_week: ScheduleCalendar.beginning_of_week(parsed),
            calendar_menu: nil
        }

      _date ->
        modal
    end
  end

  defp save_dialog(%{calendar_dialog: %{kind: :weekly} = dialog} = modal, params) do
    save_weekly(modal, dialog, params)
  end

  defp save_dialog(%{calendar_dialog: %{kind: :exception} = dialog} = modal, params) do
    save_exception(modal, dialog, params)
  end

  defp save_dialog(modal, _params), do: modal

  defp save_weekly(modal, dialog, params) do
    value = param_value(params)

    with {:ok, weekday} <- parse_weekday(params["weekday"]),
         {:ok, start_offset} <- time_offset(params["start_time"]),
         {:ok, end_offset} <- time_offset(params["end_time"]),
         :ok <- span_ok(start_offset, end_offset),
         :ok <- validate_value(value, modal.value_kind),
         {:ok, draft} <-
           place_weekly(modal, dialog, weekday, start_offset, end_offset, value) do
      %{modal | draft: draft, calendar_dialog: nil, field_error: nil, submit_error: nil}
    else
      {:error, reason} -> put_dialog_error(modal, dialog, params, reason)
    end
  end

  defp save_exception(modal, %{title: :exception_edit} = dialog, params) do
    with {:ok, priority} <- parse_priority(params["priority"]),
         {:ok, period} <- dialog_period(modal, dialog, params),
         {:ok, event} <- fetch_event(modal, dialog.exception_id),
         {:ok, draft} <- replace_exception_meta(modal, event, period, priority) do
      %{modal | exception_draft: draft, calendar_dialog: nil, submit_error: nil}
    else
      {:error, reason} -> put_dialog_error(modal, dialog, params, reason)
    end
  end

  defp save_exception(modal, %{title: title} = dialog, params)
       when title in [:exception_add, :window_edit] do
    value = param_value(params)

    with {:ok, start_offset} <- time_offset(params["start_time"]),
         {:ok, end_offset} <- time_offset(params["end_time"]),
         :ok <- span_ok(start_offset, end_offset),
         :ok <- validate_value(value, modal.value_kind),
         {:ok, event} <- fetch_event(modal, dialog.exception_id),
         {:ok, draft} <-
           place_exception(
             modal,
             dialog,
             event.period,
             event.priority,
             start_offset,
             end_offset,
             value
           ) do
      %{modal | exception_draft: draft, calendar_dialog: nil, submit_error: nil}
    else
      {:error, reason} -> put_dialog_error(modal, dialog, params, reason)
    end
  end

  defp save_exception(modal, dialog, params) do
    value = param_value(params)

    with {:ok, priority} <- parse_priority(params["priority"]),
         {:ok, start_offset} <- time_offset(params["start_time"]),
         {:ok, end_offset} <- time_offset(params["end_time"]),
         :ok <- span_ok(start_offset, end_offset),
         :ok <- validate_value(value, modal.value_kind),
         {:ok, period} <- dialog_period(modal, dialog, params),
         {:ok, draft} <-
           place_exception(modal, dialog, period, priority, start_offset, end_offset, value) do
      %{modal | exception_draft: draft, calendar_dialog: nil, submit_error: nil}
    else
      {:error, reason} -> put_dialog_error(modal, dialog, params, reason)
    end
  end

  defp fetch_event(modal, id) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      nil -> {:error, :not_found}
      event -> {:ok, event}
    end
  end

  defp replace_exception_meta(modal, event, period, priority) do
    updated = %{event | period: period, priority: priority}
    {:ok, ExceptionScheduleEditor.replace_event(modal.exception_draft, updated)}
  end

  defp ask_delete_entry(modal, %{"source" => "weekly", "entry_id" => entry_id} = params)
       when is_binary(entry_id) and entry_id != "" do
    case parse_weekday(params["weekday"]) do
      {:ok, weekday} ->
        if entry_present?(ScheduleCalendar.day_entries(modal.draft, weekday), entry_id) do
          put_confirm(modal, %{
            kind: :entry,
            source: :weekly,
            entry_id: entry_id,
            weekday: weekday,
            exception_id: nil
          })
        else
          modal
        end

      {:error, _reason} ->
        modal
    end
  end

  defp ask_delete_entry(
         modal,
         %{"source" => "exception", "entry_id" => entry_id, "exception_id" => id}
       )
       when is_binary(entry_id) and entry_id != "" and is_binary(id) and id != "" do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      %{entries: entries} ->
        if entry_present?(entries, entry_id) do
          put_confirm(modal, %{
            kind: :entry,
            source: :exception,
            entry_id: entry_id,
            weekday: nil,
            exception_id: id
          })
        else
          modal
        end

      _event ->
        modal
    end
  end

  defp ask_delete_entry(modal, _params), do: modal

  defp ask_delete_exception(%{exception_error: error} = modal, _params) when not is_nil(error),
    do: modal

  defp ask_delete_exception(modal, %{"exception_id" => id}) when is_binary(id) and id != "" do
    ask_drop_exception(modal, id)
  end

  defp ask_delete_exception(%{calendar_dialog: %{exception_id: id}} = modal, _params)
       when is_binary(id) and id != "" do
    ask_drop_exception(modal, id)
  end

  defp ask_delete_exception(modal, _params), do: modal

  defp ask_drop_exception(modal, id) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      %{period: %{kind: kind}} when kind != :calendar_reference ->
        put_confirm(modal, %{kind: :exception, exception_id: id})

      _event ->
        modal
    end
  end

  defp confirm_pending_delete(
         %{calendar_confirm: %{kind: :entry, source: :weekly} = confirm} = modal
       ) do
    draft =
      remove_weekly_entry(modal.draft, confirm.weekday, confirm.entry_id, modal.schedule_default)

    %{
      modal
      | draft: draft,
        calendar_confirm: nil,
        calendar_dialog: close_entry_dialog(modal.calendar_dialog, confirm.entry_id),
        field_error: nil,
        submit_error: nil
    }
  end

  defp confirm_pending_delete(
         %{
           calendar_confirm:
             %{kind: :entry, source: :exception, exception_id: id, entry_id: entry_id} = _confirm
         } = modal
       ) do
    draft =
      case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
        nil ->
          modal.exception_draft

        event ->
          entries = delete_entries(event.entries, entry_id, modal.schedule_default)

          ExceptionScheduleEditor.replace_event(modal.exception_draft, %{event | entries: entries})
      end

    %{
      modal
      | exception_draft: draft,
        calendar_confirm: nil,
        calendar_dialog: close_entry_dialog(modal.calendar_dialog, entry_id),
        submit_error: nil
    }
  end

  defp confirm_pending_delete(%{calendar_confirm: %{kind: :exception, exception_id: id}} = modal) do
    modal
    |> drop_exception(id)
    |> Map.put(:calendar_confirm, nil)
  end

  defp confirm_pending_delete(modal), do: Map.put(modal, :calendar_confirm, nil)

  defp put_confirm(modal, confirm), do: Map.put(modal, :calendar_confirm, confirm)

  defp close_entry_dialog(%{entry_id: entry_id}, entry_id) when is_binary(entry_id), do: nil
  defp close_entry_dialog(dialog, _entry_id), do: dialog

  defp entry_present?(entries, entry_id) when is_list(entries) and is_binary(entry_id) do
    Enum.any?(entries, &(&1.id == entry_id))
  end

  defp delete_block(%{calendar_dialog: %{kind: :weekly, mode: :edit} = dialog} = modal) do
    draft =
      remove_weekly_entry(modal.draft, dialog.weekday, dialog.entry_id, modal.schedule_default)

    %{modal | draft: draft, calendar_dialog: nil, field_error: nil, submit_error: nil}
  end

  defp delete_block(
         %{
           calendar_dialog: %{kind: :exception, mode: :edit, exception_id: id, entry_id: entry_id}
         } = modal
       )
       when is_binary(entry_id) and entry_id != "" do
    draft =
      case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
        nil ->
          modal.exception_draft

        event ->
          entries = delete_entries(event.entries, entry_id, modal.schedule_default)

          ExceptionScheduleEditor.replace_event(modal.exception_draft, %{event | entries: entries})
      end

    %{modal | exception_draft: draft, calendar_dialog: nil, submit_error: nil}
  end

  defp delete_block(modal), do: modal

  defp delete_exception(modal, id) when is_binary(id) and id != "" do
    drop_exception(modal, id)
  end

  defp delete_exception(%{calendar_dialog: %{exception_id: id}} = modal, _id)
       when is_binary(id) do
    drop_exception(modal, id)
  end

  defp delete_exception(modal, _id), do: modal

  defp drop_exception(%{exception_error: error} = modal, _id) when not is_nil(error), do: modal

  defp drop_exception(modal, id) do
    if calendar_reference?(modal.exception_draft, id) do
      modal
    else
      %{
        modal
        | exception_draft: ExceptionScheduleEditor.delete_event(modal.exception_draft, id),
          calendar_dialog: nil,
          calendar_menu: nil,
          submit_error: nil
      }
    end
  end

  defp calendar_reference?(draft, id) do
    match?(
      %{period: %{kind: :calendar_reference}},
      ExceptionScheduleEditor.find_event(draft, id)
    )
  end

  defp place_weekly(modal, dialog, weekday, start_offset, end_offset, value) do
    draft =
      if dialog.mode == :edit and is_binary(dialog.entry_id) do
        remove_weekly_entry(modal.draft, dialog.weekday, dialog.entry_id, modal.schedule_default)
      else
        modal.draft
      end

    entries = ScheduleCalendar.day_entries(draft, weekday)

    case ScheduleRange.place(
           entries,
           start_offset,
           end_offset,
           value,
           modal.value_kind,
           modal.schedule_default
         ) do
      {:ok, updated} -> {:ok, ScheduleCalendar.put_day_entries(draft, weekday, updated)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp place_exception(
         modal,
         %{exception_id: nil} = _dialog,
         period,
         priority,
         start_offset,
         end_offset,
         value
       ) do
    case ScheduleRange.place(
           [],
           start_offset,
           end_offset,
           value,
           modal.value_kind,
           modal.schedule_default,
           @exception_absent
         ) do
      {:ok, entries} ->
        event = ExceptionScheduleEditor.new_event(priority, period, entries)
        {:ok, ExceptionScheduleEditor.append_event(modal.exception_draft, event)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp place_exception(modal, dialog, period, priority, start_offset, end_offset, value) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, dialog.exception_id) do
      nil ->
        {:error, :not_found}

      event ->
        entries =
          if dialog.mode == :edit and is_binary(dialog.entry_id) do
            delete_entries(event.entries, dialog.entry_id, modal.schedule_default)
          else
            event.entries
          end

        case ScheduleRange.place(
               entries,
               start_offset,
               end_offset,
               value,
               modal.value_kind,
               modal.schedule_default,
               @exception_absent
             ) do
          {:ok, updated} ->
            replacement = %{event | entries: updated, priority: priority, period: period}

            {:ok, ExceptionScheduleEditor.replace_event(modal.exception_draft, replacement)}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp dialog_period(modal, %{period_editable?: false, exception_id: id}, _params)
       when is_binary(id) do
    case ExceptionScheduleEditor.find_event(modal.exception_draft, id) do
      nil -> {:error, :not_found}
      event -> {:ok, event.period}
    end
  end

  defp dialog_period(_modal, _dialog, params) do
    with {:ok, start_date} <- parse_date(params["start_date"]),
         {:ok, end_date} <- parse_date(params["end_date"]),
         :ok <- date_order(start_date, end_date) do
      {:ok, ExceptionScheduleEditor.date_period(start_date, end_date)}
    end
  end

  defp remove_weekly_entry(draft, weekday, entry_id, default_value) do
    entries = ScheduleCalendar.day_entries(draft, weekday)

    case ScheduleRange.delete(entries, entry_id, default_value) do
      {:ok, updated} -> ScheduleCalendar.put_day_entries(draft, weekday, updated)
      {:error, _reason} -> draft
    end
  end

  defp delete_entries(entries, entry_id, default_value) do
    case ScheduleRange.delete(entries, entry_id, default_value, @exception_absent) do
      {:ok, updated} -> updated
      {:error, _reason} -> entries
    end
  end

  defp open_weekly_dialog(modal, date, start_offset, end_offset, mode, entry_id, value) do
    weekday = Date.day_of_week(date)

    %{
      modal
      | calendar_menu: nil,
        calendar_dialog: %{
          kind: :weekly,
          mode: mode,
          title: if(mode == :edit, do: :weekly_edit, else: :weekly_create),
          entry_id: entry_id,
          exception_id: nil,
          weekday: weekday,
          period_editable?: false,
          start_date: Date.to_iso8601(date),
          end_date: Date.to_iso8601(date),
          start_time: WeeklyScheduleEditor.hundredths_to_time(start_offset),
          end_time: WeeklyScheduleEditor.hundredths_to_time(end_offset),
          priority: 16,
          value: value || WeeklyScheduleEditor.default_entry_value(modal.value_kind),
          error: nil
        }
    }
  end

  defp open_exception_dialog(modal, attrs) do
    %{
      modal
      | calendar_menu: nil,
        calendar_dialog: %{
          kind: :exception,
          mode: attrs.mode,
          title: attrs.title,
          entry_id: attrs.entry_id,
          exception_id: attrs.exception_id,
          weekday: Date.day_of_week(modal.calendar_week),
          period_editable?: attrs.period_editable?,
          start_date: attrs.start_date,
          end_date: attrs.end_date,
          start_time: WeeklyScheduleEditor.hundredths_to_time(attrs.start_offset),
          end_time: WeeklyScheduleEditor.hundredths_to_time(attrs.end_offset),
          priority: priority_or_default(attrs.priority),
          value: attrs.value || WeeklyScheduleEditor.default_entry_value(modal.value_kind),
          error: nil
        }
    }
  end

  defp block_span(entries, entry_id, default_value) do
    blocks = ScheduleRange.blocks(entries, default_value)

    case Enum.find(blocks, &(&1.entry_id == entry_id and &1.kind == :entry)) do
      nil -> nil
      block -> {block.offset, block.end_offset, block.value}
    end
  end

  defp exception_span(entries, entry_id) do
    case ScheduleRange.entry_span(entries, entry_id) do
      {:ok, start_offset, end_offset, value} -> {start_offset, end_offset, value}
      {:error, _reason} -> nil
    end
  end

  defp default_span(minutes) do
    start_minutes = minutes |> max(0) |> min(23 * 60 + 45)
    end_minutes = min(start_minutes + 60, 24 * 60)
    {start_minutes * @minute_hundredths, end_minutes * @minute_hundredths}
  end

  defp period_date_inputs(
         %{kind: kind, start_date: %Date{} = start_date, end_date: %Date{} = end_date},
         _week
       )
       when kind in [:date, :date_range] do
    {Date.to_iso8601(start_date), Date.to_iso8601(end_date)}
  end

  defp period_date_inputs(_period, %Date{} = week) do
    iso = Date.to_iso8601(week)
    {iso, iso}
  end

  defp put_dialog_error(modal, dialog, params, reason) do
    %{
      modal
      | calendar_dialog: %{
          dialog
          | error: reason,
            weekday: weekday_or(params["weekday"], dialog.weekday),
            start_date: Map.get(params, "start_date", dialog.start_date),
            end_date: Map.get(params, "end_date", dialog.end_date),
            start_time: Map.get(params, "start_time", dialog.start_time),
            end_time: Map.get(params, "end_time", dialog.end_time),
            priority: priority_or(params["priority"], dialog.priority),
            value: Map.get(params, "value", dialog.value)
        }
    }
  end

  defp load_draft(nil, _value_kind), do: {ExceptionScheduleEditor.empty_draft(), :missing}

  defp load_draft(%{value: value}, value_kind) do
    case ExceptionScheduleEditor.from_bacnet(value, value_kind) do
      {:ok, draft} ->
        {draft, nil}

      {:error, :unsupported_exception_schedule} ->
        {ExceptionScheduleEditor.empty_draft(), :unsupported}
    end
  end

  defp default_value(properties) do
    case Enum.find(properties, &match?(%{property: :schedule_default}, &1)) do
      %{value: value} -> WeeklyScheduleEditor.format_entry_value(value)
      _missing -> "null"
    end
  end

  defp load_calendars(device_id, %{events: events}) when is_integer(device_id) do
    events
    |> Enum.flat_map(&calendar_identifier/1)
    |> Enum.uniq()
    |> Map.new(fn oid -> {oid, calendar_record(device_id, oid)} end)
  end

  defp load_calendars(_device_id, _draft), do: %{}

  defp calendar_identifier(%{
         period: %{kind: :calendar_reference, calendar_id: %ObjectIdentifier{} = oid}
       }) do
    [oid]
  end

  defp calendar_identifier(_event), do: []

  defp calendar_record(device_id, oid) do
    properties = calendar_properties(device_id, oid)
    object = cached_object(device_id, oid)

    %{
      dates: date_list_value(properties),
      name: property_text(properties, :object_name) || field_text(object, :name),
      description: property_text(properties, :description) || field_text(object, :description)
    }
  end

  defp calendar_properties(device_id, oid) do
    if :ets.whereis(:bacview_properties) == :undefined do
      []
    else
      DeviceSession.get_properties(device_id, oid)
    end
  end

  defp date_list_value(properties) do
    Enum.find_value(properties, [], fn
      %{property: :date_list, value: value} when is_list(value) -> value
      _property -> nil
    end)
  end

  defp property_text(properties, property) when is_list(properties) do
    found = Enum.find_value(properties, &text_row(&1, property))
    present_text(found)
  end

  defp text_row(%{property: property, value: value}, property) when is_binary(value), do: value
  defp text_row(_row, _property), do: nil

  defp cached_object(device_id, %ObjectIdentifier{type: type, instance: instance}) do
    if :ets.whereis(:bacview_objects) == :undefined do
      nil
    else
      case :ets.lookup(:bacview_objects, device_id) do
        [{^device_id, objects}] when is_list(objects) ->
          Enum.find(objects, fn object ->
            object_type(object) == type and object_instance(object) == instance
          end)

        _missing ->
          nil
      end
    end
  end

  defp object_type(%{type: type}), do: type
  defp object_type(_object), do: nil

  defp object_instance(%{instance: instance}), do: instance
  defp object_instance(_object), do: nil

  defp field_text(object, key) when is_map(object) do
    present_text(Map.get(object, key))
  end

  defp field_text(_object, _key), do: nil

  defp present_text(value) when is_binary(value) do
    trimmed = String.trim(Text.sanitize_utf8(value))
    if trimmed == "", do: nil, else: trimmed
  end

  defp present_text(_value), do: nil

  defp validate_value(value, value_kind) do
    entry = %{id: "check", time: "00:00", value: value, value_kind: value_kind}

    case WeeklyScheduleEditor.time_values_from_entries([entry], value_kind) do
      {:ok, _values} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp param_value(params) do
    params |> Map.get("value", "") |> to_string() |> String.trim()
  end

  defp parse_date(value) when is_binary(value) do
    case Date.from_iso8601(String.trim(value)) do
      {:ok, date} -> {:ok, date}
      _date -> {:error, :invalid_date}
    end
  end

  defp parse_date(_value), do: {:error, :invalid_date}

  defp parse_weekday(value) do
    case Integer.parse(to_string(value)) do
      {weekday, ""} when weekday in 1..7 -> {:ok, weekday}
      _value -> {:error, :invalid_weekday}
    end
  end

  defp parse_priority(value) do
    case Integer.parse(to_string(value)) do
      {priority, ""} when priority in 1..16 -> {:ok, priority}
      _value -> {:error, :invalid_priority}
    end
  end

  defp parse_minutes(value) do
    case Integer.parse(to_string(value)) do
      {minutes, ""} when minutes >= 0 and minutes <= 1_440 -> {:ok, minutes}
      _value -> :error
    end
  end

  defp parse_non_neg(value) do
    case Integer.parse(to_string(value || "0")) do
      {number, ""} when number >= 0 -> {:ok, number}
      _value -> :error
    end
  end

  defp minutes_to_offset(value) do
    case parse_minutes(value) do
      {:ok, minutes} -> {:ok, minutes * @minute_hundredths}
      :error -> {:error, :invalid_span}
    end
  end

  defp drag_offset(params, which) do
    hundredths = params["#{which}_hundredths"]

    if is_binary(hundredths) and hundredths != "" do
      parse_hundredths(hundredths)
    else
      minutes_to_offset(params["#{which}_minutes"])
    end
  end

  defp parse_hundredths(value) do
    day_end = WeeklyScheduleEditor.day_end_hundredths()

    case Integer.parse(value) do
      {offset, ""} when offset >= 0 and offset <= day_end -> {:ok, offset}
      _value -> {:error, :invalid_span}
    end
  end

  defp time_offset(value) do
    case WeeklyScheduleEditor.time_to_hundredths(to_string(value || "")) do
      {:ok, offset} -> {:ok, offset}
      {:error, reason} -> {:error, reason}
    end
  end

  defp span_ok(start_offset, end_offset)
       when is_integer(start_offset) and is_integer(end_offset) do
    day_end = WeeklyScheduleEditor.day_end_hundredths()

    if start_offset < end_offset and end_offset <= day_end do
      :ok
    else
      {:error, :invalid_span}
    end
  end

  defp span_ok(_start_offset, _end_offset), do: {:error, :invalid_span}

  defp date_order(%Date{} = start_date, %Date{} = end_date) do
    if Date.compare(end_date, start_date) == :lt do
      {:error, :invalid_date_range}
    else
      :ok
    end
  end

  defp priority_or_default(priority) when priority in 1..16, do: priority
  defp priority_or_default(_priority), do: 16

  defp priority_or(value, fallback) do
    case parse_priority(value) do
      {:ok, priority} -> priority
      _value -> fallback
    end
  end

  defp weekday_or(value, fallback) do
    case parse_weekday(value) do
      {:ok, weekday} -> weekday
      _value -> fallback
    end
  end

  defp export_weekly_json(%{draft: draft, value_kind: value_kind, property: %{value: value}}) do
    with {:ok, array} <- WeeklyScheduleEditor.to_bacnet(draft, value, value_kind) do
      WeeklyScheduleEditor.encode_json(array)
    end
  end

  defp export_weekly_json(_modal), do: {:error, :invalid_schedule_value}

  defp import_weekly_json(%{draft_json: json, property: %{value: value}}) do
    with {:ok, array} <- WeeklyScheduleEditor.decode_json(json, value) do
      {:ok, WeeklyScheduleEditor.from_bacnet(array)}
    end
  end

  defp import_weekly_json(_modal), do: {:error, :invalid_json_value}
end
