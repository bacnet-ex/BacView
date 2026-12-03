defmodule BacViewWeb.ScheduleCalendarComponentTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias BACnet.Protocol.BACnetArray
  alias BACnet.Protocol.BACnetDate
  alias BACnet.Protocol.CalendarEntry
  alias BACnet.Protocol.DailySchedule
  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.SpecialEvent

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.PropertyDisplay
  alias BacView.BACnet.Protocol.ScheduleCalendar
  alias BacView.BACnet.Protocol.ScheduleRange
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor
  alias BacViewWeb.ScheduleCalendar, as: CalendarComponent
  alias BacViewWeb.WriteWeeklyScheduleModal

  test "renders the week grid and a weekly block" do
    html = render_component(&CalendarComponent.calendar/1, calendar_assigns())

    assert html =~ ~s(id="schedule-calendar")
    assert html =~ ~s(id="schedule-calendar-grid")
    assert html =~ ~s(phx-hook="ScheduleCalendar")
    assert html =~ ~s(id="schedule-calendar-scroll")

    [before_scroll, after_scroll] =
      String.split(html, ~s(id="schedule-calendar-scroll"), parts: 2)

    assert before_scroll =~ ~s(id="schedule-cal-head-2026-12-03")
    assert after_scroll =~ ~s(id="schedule-cal-day-2026-12-03")
    refute after_scroll =~ ~s(id="schedule-cal-head-)
    assert html =~ ~s(id="schedule-cal-day-2026-12-03")
    assert html =~ ~s(id="schedule-cal-block-2026-12-03-)
    assert html =~ ~s(id="schedule-cal-block-delete-2026-12-03-)
    assert html =~ "schedule_calendar_ask_delete_entry"
    assert html =~ "bac-cal-block-delete"
    assert html =~ "Zeitfenster löschen"
    assert html =~ "(2)"
    refute html =~ "is-standard"
    refute html =~ ~s(id="schedule-calendar-confirm")
  end

  test "confirms deleting an active block and an exception day" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        []
      )

    base = calendar_assigns()

    assigns = Map.put(base, :exception_draft, %{events: [event]})
    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ ~s(id="schedule-cal-exception-delete-2026-12-04")
    assert html =~ "schedule_calendar_ask_delete_exception"
    refute html =~ "schedule_calendar_delete_exception"

    confirmed =
      Map.put(assigns, :confirm, %{kind: :exception, exception_id: event.id})

    confirmed_html = render_component(&CalendarComponent.calendar/1, confirmed)

    assert confirmed_html =~ ~s(id="schedule-calendar-confirm")
    assert confirmed_html =~ "Ausnahme löschen"
    assert confirmed_html =~ "Diese Ausnahme aus dem Entwurf entfernen?"
    assert confirmed_html =~ ~s(id="schedule-calendar-confirm-delete")
    assert confirmed_html =~ ~s(id="schedule-calendar-confirm-cancel")
    refute confirmed_html =~ "window.confirm"
  end

  test "uses a multistate label once and offers to delete an exception from its row" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        []
      )

    base = calendar_assigns()

    assigns =
      base
      |> Map.put(:value_options, [
        %{value: "2", label: "2 (Tag)"},
        %{value: "0", label: "0 (Nacht)"}
      ])
      |> Map.put(:exception_draft, %{events: [event]})

    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ "2 (Tag)"
    refute html =~ "(2) 2 (Tag)"
    assert html =~ ~s(id="schedule-cal-exception-delete-2026-12-04")
    assert html =~ "schedule_calendar_ask_delete_exception"
    assert html =~ "0 (Nacht)"
  end

  test "does not offer to delete a calendar reference" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}

    {:ok, calendar_draft} =
      ExceptionScheduleEditor.from_bacnet(
        [%SpecialEvent{period: calendar_id, list: [], priority: 10}],
        :unsigned_integer
      )

    date_event =
      ExceptionScheduleEditor.new_event(
        11,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        []
      )

    [calendar_event] = calendar_draft.events
    base = calendar_assigns()

    assigns =
      base
      |> Map.put(
        :exception_draft,
        ExceptionScheduleEditor.append_event(calendar_draft, date_event)
      )
      |> Map.put(:exception_calendars, %{
        calendar_id => %{
          dates: [calendar_date(~D[2026-12-02])],
          name: "Feiertage",
          description: "Gesetzliche Feiertage"
        }
      })

    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ "Kalender 5"
    refute html =~ "calendar:5"
    assert html =~ ~s(title="Feiertage\nGesetzliche Feiertage")
    assert html =~ "P10"
    assert html =~ "P11"
    assert html =~ ~s(id="schedule-cal-exception-open-2026-12-02")
    assert html =~ ~s(id="schedule-cal-exception-open-2026-12-04")
    refute html =~ ~s(id="schedule-cal-exception-delete-2026-12-02")
    assert html =~ ~s(id="schedule-cal-exception-delete-2026-12-04")

    properties =
      Map.put(assigns, :dialog, dialog_map(:exception_edit, calendar_event.id, false, 10))

    properties_html = render_component(&CalendarComponent.calendar/1, properties)

    assert properties_html =~ "Ausnahme bearbeiten"
    assert properties_html =~ "Kalender 5"
    assert properties_html =~ ~s(id="schedule-calendar-calendar-name")
    assert properties_html =~ "Feiertage"
    refute properties_html =~ "Name:"
    assert properties_html =~ ~s(id="schedule-calendar-calendar-description")
    assert properties_html =~ "Gesetzliche Feiertage"
    refute properties_html =~ "Beschreibung:"
    assert properties_html =~ ~s(id="schedule-calendar-priority")
    refute properties_html =~ ~s(id="schedule-calendar-window-fields")
    refute properties_html =~ ~s(id="schedule-calendar-delete-exception")

    [date_event_saved] = Enum.filter(assigns.exception_draft.events, &(&1.id == date_event.id))

    adding =
      Map.put(assigns, :dialog, dialog_map(:exception_add, date_event_saved.id, true, 11))

    adding_html = render_component(&CalendarComponent.calendar/1, adding)

    assert adding_html =~ "Neuer Eintrag in der Ausnahme erstellen"
    assert adding_html =~ "Priorität 11"
    assert adding_html =~ ~s(id="schedule-calendar-window-fields")
    assert adding_html =~ ~s(id="schedule-calendar-delete-exception")
    refute adding_html =~ ~s(id="schedule-calendar-priority")
    refute adding_html =~ ~s(id="schedule-calendar-delete")
    refute adding_html =~ ~s(id="schedule-calendar-calendar-name")

    calendar_entry =
      Map.put(assigns, :dialog, dialog_map(:exception_add, calendar_event.id, false, 10))

    calendar_entry_html = render_component(&CalendarComponent.calendar/1, calendar_entry)

    assert calendar_entry_html =~ "Neuer Eintrag in der Ausnahme erstellen"
    assert calendar_entry_html =~ "Kalender 5"
    assert calendar_entry_html =~ "Feiertage"
    assert calendar_entry_html =~ "Gesetzliche Feiertage"
    refute calendar_entry_html =~ "Name:"
    refute calendar_entry_html =~ "Beschreibung:"
    assert calendar_entry_html =~ ~s(id="schedule-calendar-window-fields")

    creating = Map.put(assigns, :dialog, dialog_map(:exception_create, nil, true, 16))
    creating_html = render_component(&CalendarComponent.calendar/1, creating)

    assert creating_html =~ "Neue Ausnahme"
    assert creating_html =~ ~s(id="schedule-calendar-exception-fields")
    assert creating_html =~ ~s(id="schedule-calendar-window-fields")
    assert creating_html =~ ~s(id="schedule-calendar-priority")
    refute creating_html =~ ~s(id="schedule-calendar-delete-exception")

    editing =
      Map.put(
        assigns,
        :dialog,
        dialog_map(:window_edit, date_event_saved.id, true, 11, "block-1")
      )

    editing_html = render_component(&CalendarComponent.calendar/1, editing)

    assert editing_html =~ "Zeitfenster bearbeiten"
    assert editing_html =~ ~s(id="schedule-calendar-delete")
    refute editing_html =~ ~s(id="schedule-calendar-priority")
  end

  test "an empty exception previews the weekly schedule under a colored header" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        []
      )

    assigns = Map.put(calendar_assigns(), :exception_draft, %{events: [event]})
    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ ~s(id="schedule-cal-exception-open-2026-12-03")
    assert html =~ "bac-cal-exception tone-0"
    assert html =~ "is-preview"
    assert html =~ "bac-cal-lane-full"
    assert html =~ ~s(data-resizable="false")
    assert html =~ "07:00–19:00 (2)\nAus dem Wochenplan"
    refute html =~ "bac-cal-lane-exception"
    refute html =~ "data-exception-tone"
    refute html =~ "schedule-cal-block-delete-2026-12-03"
  end

  test "an active exception is drawn at half width beside the weekly schedule" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [%{id: "ex-1", time: "09:00", value: "5", value_kind: :unsigned_integer}]
      )

    assigns = Map.put(calendar_assigns(), :exception_draft, %{events: [event]})
    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ "bac-cal-lane-exception"
    assert html =~ "bac-cal-lane-weekly"
    assert html =~ ~s(data-source="exception")
    assert html =~ "schedule-cal-block-delete-2026-12-03-ex-1-"
    assert html =~ "is-preview"
    assert html =~ ~s(data-resizable="true")
  end

  test "a whole-day exception is full width and a null entry stays visible" do
    covered =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [%{id: "all", time: "00:00", value: "5", value_kind: :unsigned_integer}]
      )

    covered_assigns = %{calendar_assigns() | exception_draft: %{events: [covered]}}
    covered_html = render_component(&CalendarComponent.calendar/1, covered_assigns)

    assert covered_html =~
             ~s(id="schedule-cal-block-2026-12-03-#{covered.id}-all-0" class="bac-cal-block bac-cal-lane-full")

    refute covered_html =~ "bac-cal-lane-exception"

    nulled =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [
          %{id: "on", time: "08:00", value: "2", value_kind: :unsigned_integer},
          %{id: "off", time: "12:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    nulled_assigns = %{calendar_assigns() | exception_draft: %{events: [nulled]}}
    html = render_component(&CalendarComponent.calendar/1, nulled_assigns)

    noon = 12 * 60 * 6_000

    assert html =~
             ~s(id="schedule-cal-block-2026-12-03-#{nulled.id}-off-#{noon}" class="bac-cal-block bac-cal-lane-exception is-null")

    assert html =~ "NULL"
    assert html =~ "bac-cal-lane-weekly"
  end

  test "renders the context menu for a weekly item and a new exception" do
    assigns =
      Map.put(calendar_assigns(), :menu, %{
        date: "2026-12-03",
        minutes: 480,
        x: 20,
        y: 40,
        exceptions: []
      })

    html = render_component(&CalendarComponent.calendar/1, assigns)

    assert html =~ ~s(id="schedule-calendar-menu")
    assert html =~ ~s(id="schedule-calendar-menu-weekly")
    assert html =~ ~s(id="schedule-calendar-menu-exception")
    assert html =~ "03.12.2026"
  end

  test "the weekly schedule modal can show calendar mode" do
    array = BACnetArray.new(7, %DailySchedule{schedule: []})

    html =
      render_component(&WriteWeeklyScheduleModal.modal/1,
        object: %{name: "Schedule", type: :schedule, instance: 1},
        property: %{
          property: :weekly_schedule,
          property_name: "weekly_schedule",
          value: array,
          value_display: PropertyDisplay.build(nil)
        },
        mode: :calendar,
        draft: WeeklyScheduleEditor.from_bacnet(array),
        value_kind: :unsigned_integer,
        draft_json: "[]",
        schedule_default: "0",
        exception_draft: ExceptionScheduleEditor.empty_draft(),
        calendar_week: ~D[2026-11-30],
        locale: "de",
        locale_version: 1
      )

    assert html =~ ~s(id="weekly-schedule-mode-calendar")
    assert html =~ ~s(id="schedule-calendar")
    refute html =~ ~s(id="weekly-schedule-day-form")
  end

  defp dialog_map(title, exception_id, period_editable?, priority, entry_id \\ nil) do
    %{
      kind: :exception,
      mode: if(title == :window_edit, do: :edit, else: :create),
      title: title,
      entry_id: entry_id,
      exception_id: exception_id,
      weekday: 5,
      period_editable?: period_editable?,
      start_date: "2026-12-04",
      end_date: "2026-12-04",
      start_time: "08:00",
      end_time: "09:00",
      priority: priority,
      value: "2",
      error: nil
    }
  end

  defp calendar_date(%Date{} = date) do
    %CalendarEntry{
      type: :date,
      date: BACnetDate.from_date(date),
      date_range: nil,
      week_n_day: nil
    }
  end

  defp calendar_assigns() do
    array = BACnetArray.new(7, %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)

    {:ok, entries} =
      ScheduleRange.place([], 7 * 60 * 6_000, 19 * 60 * 6_000, "2", :unsigned_integer, "0")

    %{
      draft: ScheduleCalendar.put_day_entries(draft, 4, entries),
      exception_draft: ExceptionScheduleEditor.empty_draft(),
      schedule_default: "0",
      value_kind: :unsigned_integer,
      week_start: ~D[2026-11-30],
      locale: "de",
      locale_version: 1
    }
  end
end
