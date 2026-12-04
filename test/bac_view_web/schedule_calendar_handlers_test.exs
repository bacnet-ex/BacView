defmodule BacViewWeb.ScheduleCalendarHandlersTest do
  use ExUnit.Case, async: true

  alias BACnet.Protocol.BACnetArray
  alias BACnet.Protocol.BACnetDate
  alias BACnet.Protocol.CalendarEntry
  alias BACnet.Protocol.DailySchedule
  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.SpecialEvent

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.ScheduleCalendar
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor
  alias BacView.Test.BacnetEtsLock
  alias BacViewWeb.ScheduleCalendarHandlers

  test "loads a referenced calendar name, description, and date list" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}

    BacnetEtsLock.with_tables(
      [
        {:bacview_properties, [:named_table, :set, :public, read_concurrency: true]},
        {:bacview_objects, [:named_table, :set, :public, read_concurrency: true]}
      ],
      fn ->
        :ets.insert(
          :bacview_properties,
          {{1, :calendar, 5},
           [
             %{property: :description, value: " Gesetzliche Feiertage "},
             %{property: :date_list, value: [calendar_date(~D[2026-12-05])]}
           ]}
        )

        :ets.insert(:bacview_objects, {
          1,
          [
            %{
              type: :calendar,
              instance: 5,
              name: "Feiertage",
              description: "from the object list"
            }
          ]
        })

        state =
          ScheduleCalendarHandlers.initial_calendar(
            [
              %{
                property: :exception_schedule,
                value: [%SpecialEvent{period: calendar_id, list: [], priority: 10}]
              }
            ],
            1,
            :unsigned_integer
          )

        assert state.exception_calendars[calendar_id] == %{
                 dates: [calendar_date(~D[2026-12-05])],
                 name: "Feiertage",
                 description: "Gesetzliche Feiertage"
               }
      end
    )
  end

  test "drag opens the weekly dialog with the snapped range" do
    updated =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "420", "end_minutes" => "1140"},
        modal()
      )

    assert updated.calendar_dialog.kind == :weekly
    assert updated.calendar_dialog.mode == :create
    assert updated.calendar_dialog.weekday == 4
    assert updated.calendar_dialog.start_time == "07:00"
    assert updated.calendar_dialog.end_time == "19:00"
  end

  test "moving a weekly block updates its span without opening a dialog" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    moved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{
          "gesture" => "move",
          "source" => "weekly",
          "weekday" => "4",
          "entry_id" => start.id,
          "date" => "2026-12-03",
          "start_hundredths" => Integer.to_string(8 * 60 * 6_000),
          "end_hundredths" => Integer.to_string(20 * 60 * 6_000)
        },
        saved
      )

    assert moved.calendar_dialog == nil

    assert Enum.map(ScheduleCalendar.day_entries(moved.draft, 4), &{&1.time, &1.value}) == [
             {"08:00", "2"},
             {"20:00", "0"}
           ]
  end

  test "resizing a weekly block moves only the dragged edge" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    resized =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{
          "gesture" => "resize-end",
          "source" => "weekly",
          "weekday" => "4",
          "entry_id" => start.id,
          "end_minutes" => "1080"
        },
        saved
      )

    assert Enum.map(ScheduleCalendar.day_entries(resized.draft, 4), &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"18:00", "0"}
           ]

    [later | _rest] = ScheduleCalendar.day_entries(resized.draft, 4)

    started =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{
          "gesture" => "resize-start",
          "source" => "weekly",
          "weekday" => "4",
          "entry_id" => later.id,
          "start_minutes" => "480"
        },
        resized
      )

    assert Enum.map(ScheduleCalendar.day_entries(started.draft, 4), &{&1.time, &1.value}) == [
             {"08:00", "2"},
             {"18:00", "0"}
           ]
  end

  test "moving a weekly block to another day leaves the source day" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    moved =
      drag_block(saved, %{
        "gesture" => "move",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "source_date" => "2026-12-03",
        "date" => "2026-12-04",
        "start_hundredths" => Integer.to_string(hours(8)),
        "end_hundredths" => Integer.to_string(hours(20))
      })

    assert moved.calendar_dialog == nil
    assert ScheduleCalendar.day_entries(moved.draft, 4) == []

    assert Enum.map(ScheduleCalendar.day_entries(moved.draft, 5), &{&1.time, &1.value}) == [
             {"08:00", "2"},
             {"20:00", "0"}
           ]
  end

  test "ctrl-drag copies a weekly block onto another day" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)
    source = Enum.map(ScheduleCalendar.day_entries(saved.draft, 4), &{&1.time, &1.value})

    copied =
      drag_block(saved, %{
        "gesture" => "copy",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "source_date" => "2026-12-03",
        "date" => "2026-11-30",
        "start_hundredths" => Integer.to_string(hours(7)),
        "end_hundredths" => Integer.to_string(hours(19))
      })

    assert Enum.map(ScheduleCalendar.day_entries(copied.draft, 4), &{&1.time, &1.value}) == source

    assert Enum.map(ScheduleCalendar.day_entries(copied.draft, 1), &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"19:00", "0"}
           ]
  end

  test "ctrl-drag on the same day adds a second window" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    copied =
      drag_block(saved, %{
        "gesture" => "copy",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "source_date" => "2026-12-03",
        "date" => "2026-12-03",
        "start_hundredths" => Integer.to_string(hours(20)),
        "end_hundredths" => Integer.to_string(hours(22))
      })

    assert Enum.map(ScheduleCalendar.day_entries(copied.draft, 4), &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"19:00", "0"},
             {"20:00", "2"},
             {"22:00", "0"}
           ]
  end

  test "copying a block onto its own span leaves the draft unchanged" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    copied =
      drag_block(saved, %{
        "gesture" => "copy",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "date" => "2026-12-03",
        "start_hundredths" => Integer.to_string(hours(7)),
        "end_hundredths" => Integer.to_string(hours(19))
      })

    assert copied.draft == saved.draft
  end

  test "a weekly block dropped on an exception day is written into that exception" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        []
      )

    draft = ExceptionScheduleEditor.append_event(saved.exception_draft, event)
    current = %{saved | exception_draft: draft, exception_snapshot: draft}

    moved =
      drag_block(current, %{
        "gesture" => "move",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "source_date" => "2026-12-03",
        "date" => "2026-12-04",
        "start_hundredths" => Integer.to_string(hours(8)),
        "end_hundredths" => Integer.to_string(hours(20))
      })

    assert ScheduleCalendar.day_entries(moved.draft, 4) == []
    assert [updated] = moved.exception_draft.events
    assert updated.id == event.id

    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [
             {"08:00", "2"},
             {"20:00", "null"}
           ]
  end

  test "an invalid drop date leaves the weekly draft unchanged" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    ignored =
      drag_block(saved, %{
        "gesture" => "move",
        "source" => "weekly",
        "weekday" => "4",
        "entry_id" => start.id,
        "date" => "nope",
        "start_hundredths" => Integer.to_string(hours(8)),
        "end_hundredths" => Integer.to_string(hours(20))
      })

    assert ignored.draft == saved.draft
  end

  test "saving a later weekly block restores the schedule default at its end" do
    base = modal(schedule_default: "1")
    first = save_span(base, "240", "720", "04:00", "12:00", "null")
    second = save_span(first, "720", "900", "12:00", "15:00", "2")

    assert Enum.map(ScheduleCalendar.day_entries(second.draft, 4), &{&1.time, &1.value}) == [
             {"04:00", "null"},
             {"12:00", "2"},
             {"15:00", "1"}
           ]
  end

  test "saving a weekly dialog stores the start and the return to default" do
    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "420", "end_minutes" => "1140"},
        modal()
      )

    saved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{"weekday" => "4", "start_time" => "07:00", "end_time" => "19:00", "value" => "2"},
        opened
      )

    assert saved.calendar_dialog == nil

    assert Enum.map(ScheduleCalendar.day_entries(saved.draft, 4), &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"19:00", "0"}
           ]
  end

  test "deleting a weekly block removes the restoring point" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    editing =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_edit",
        %{"source" => "weekly", "weekday" => "4", "entry_id" => start.id},
        saved
      )

    deleted = ScheduleCalendarHandlers.apply("schedule_calendar_delete", %{}, editing)
    assert ScheduleCalendar.day_entries(deleted.draft, 4) == []
  end

  test "the trash icon asks before removing a weekly block" do
    saved = save_weekly()
    [start | _rest] = ScheduleCalendar.day_entries(saved.draft, 4)

    asked =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_ask_delete_entry",
        %{"source" => "weekly", "entry_id" => start.id, "weekday" => "4"},
        saved
      )

    assert asked.draft == saved.draft
    assert asked.calendar_confirm.kind == :entry
    assert asked.calendar_confirm.entry_id == start.id

    cancelled = ScheduleCalendarHandlers.apply("schedule_calendar_close_confirm", %{}, asked)
    assert cancelled.calendar_confirm == nil
    assert cancelled.draft == saved.draft

    deleted = ScheduleCalendarHandlers.apply("schedule_calendar_confirm_delete", %{}, asked)
    assert deleted.calendar_confirm == nil
    assert ScheduleCalendar.day_entries(deleted.draft, 4) == []
  end

  test "removing an exception asks before changing the draft" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)

    asked =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_ask_delete_exception",
        %{"exception_id" => event.id},
        saved
      )

    assert asked.exception_draft == saved.exception_draft
    assert asked.calendar_confirm == %{kind: :exception, exception_id: event.id}

    deleted = ScheduleCalendarHandlers.apply("schedule_calendar_confirm_delete", %{}, asked)
    assert deleted.calendar_confirm == nil
    assert deleted.exception_draft.events == []
    assert deleted.calendar_dialog == nil
  end

  test "a new exception defaults to priority 16 and can gain another block" do
    opened = open_menu("2026-12-03", "480")
    created = ScheduleCalendarHandlers.apply("schedule_calendar_new_exception", %{}, opened)

    assert created.calendar_dialog.kind == :exception
    assert created.calendar_dialog.priority == 16
    assert created.calendar_dialog.start_time == "08:00"
    assert created.calendar_dialog.end_time == "09:00"

    saved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "start_date" => "2026-12-03",
          "end_date" => "2026-12-05",
          "start_time" => "08:00",
          "end_time" => "09:00",
          "priority" => "10",
          "value" => "4"
        },
        created
      )

    assert [event] = saved.exception_draft.events
    assert event.priority == 10
    assert event.period.kind == :date_range
    assert ScheduleCalendarHandlers.exception_changed?(saved)

    menu = open_menu(saved, "2026-12-04", "600")
    assert [listed] = menu.calendar_menu.exceptions

    adding =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_add_exception",
        %{"exception_id" => listed.id},
        menu
      )

    assert adding.calendar_dialog.exception_id == event.id
    assert adding.calendar_dialog.priority == 10
    assert adding.calendar_dialog.start_time == "10:00"
    assert adding.calendar_dialog.end_time == "11:00"

    deleted =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_delete_exception",
        %{"exception_id" => event.id},
        saved
      )

    assert deleted.exception_draft.events == []
    assert deleted.calendar_dialog == nil
  end

  test "deleting a calendar reference leaves the exception schedule unchanged" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}

    {:ok, draft} =
      ExceptionScheduleEditor.from_bacnet(
        [%SpecialEvent{period: calendar_id, list: [], priority: 10}],
        :unsigned_integer
      )

    [event] = draft.events
    current = modal(exception_draft: draft, exception_snapshot: draft)

    deleted =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_delete_exception",
        %{"exception_id" => event.id},
        current
      )

    assert deleted == current

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_open_exception",
        %{"exception_id" => event.id},
        current
      )

    refused = ScheduleCalendarHandlers.apply("schedule_calendar_delete_exception", %{}, opened)

    assert refused.exception_draft == draft
    assert refused.calendar_dialog == opened.calendar_dialog
    refute ScheduleCalendarHandlers.exception_changed?(refused)

    asked =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_ask_delete_exception",
        %{"exception_id" => event.id},
        current
      )

    assert asked.calendar_confirm == nil
    assert asked.exception_draft == draft
  end

  test "dragging an exception day opens the add-to-exception dialog" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "600", "end_minutes" => "720"},
        saved
      )

    assert opened.calendar_dialog.kind == :exception
    assert opened.calendar_dialog.title == :exception_add
    assert opened.calendar_dialog.mode == :create
    assert opened.calendar_dialog.exception_id == event.id
    assert opened.calendar_dialog.priority == event.priority
    assert opened.calendar_dialog.start_time == "10:00"
    assert opened.calendar_dialog.end_time == "12:00"
    assert opened.draft == saved.draft
    assert opened.exception_draft == saved.exception_draft

    saved_block =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "start_date" => "2026-12-01",
          "end_date" => "2026-12-02",
          "start_time" => "10:00",
          "end_time" => "12:00",
          "priority" => "1",
          "value" => "2"
        },
        opened
      )

    assert saved_block.draft == saved.draft
    assert [updated] = saved_block.exception_draft.events
    assert updated.priority == event.priority
    assert updated.period == event.period

    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [
             {"08:00", "4"},
             {"09:00", "null"},
             {"10:00", "2"},
             {"12:00", "null"}
           ]

    weekly_day =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-04", "start_minutes" => "600", "end_minutes" => "720"},
        saved
      )

    assert weekly_day.calendar_dialog.kind == :weekly
  end

  test "the exception row edits priority and period without changing blocks" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)
    entries = Enum.map(event.entries, &{&1.time, &1.value})

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_open_exception",
        %{"exception_id" => event.id},
        saved
      )

    assert opened.calendar_dialog.title == :exception_edit
    assert opened.calendar_dialog.period_editable? == true

    updated =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "priority" => "4",
          "start_date" => "2026-12-03",
          "end_date" => "2026-12-06"
        },
        opened
      )

    assert [changed] = updated.exception_draft.events
    assert changed.priority == 4
    assert changed.period.kind == :date_range
    assert changed.period.end_date == ~D[2026-12-06]
    assert Enum.map(changed.entries, &{&1.time, &1.value}) == entries
    assert updated.draft == saved.draft
  end

  test "editing a calendar reference changes only its priority" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}

    {:ok, draft} =
      ExceptionScheduleEditor.from_bacnet(
        [%SpecialEvent{period: calendar_id, list: [], priority: 10}],
        :unsigned_integer
      )

    [event] = draft.events

    current =
      modal(
        exception_draft: draft,
        exception_snapshot: draft,
        exception_calendars: %{calendar_id => [calendar_date(~D[2026-12-03])]}
      )

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_open_exception",
        %{"exception_id" => event.id},
        current
      )

    assert opened.calendar_dialog.title == :exception_edit
    refute opened.calendar_dialog.period_editable?

    updated =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{"priority" => "3"},
        opened
      )

    assert [changed] = updated.exception_draft.events
    assert changed.priority == 3
    assert changed.period.kind == :calendar_reference
    assert changed.entries == event.entries
  end

  test "dragging an empty exception day adds to that exception" do
    event =
      ExceptionScheduleEditor.new_event(
        16,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        []
      )

    draft = ExceptionScheduleEditor.append_event(ExceptionScheduleEditor.empty_draft(), event)
    current = modal(exception_draft: draft, exception_snapshot: draft)

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-04", "start_minutes" => "60", "end_minutes" => "180"},
        current
      )

    assert opened.calendar_dialog.kind == :exception
    assert opened.calendar_dialog.exception_id == event.id
    assert opened.calendar_dialog.start_time == "01:00"
    assert opened.calendar_dialog.end_time == "03:00"
  end

  test "dragging a calendar reference day adds to that reference" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}

    {:ok, draft} =
      ExceptionScheduleEditor.from_bacnet(
        [%SpecialEvent{period: calendar_id, list: [], priority: 10}],
        :unsigned_integer
      )

    [event] = draft.events

    current =
      modal(
        exception_draft: draft,
        exception_snapshot: draft,
        exception_calendars: %{calendar_id => [calendar_date(~D[2026-12-03])]}
      )

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "120", "end_minutes" => "240"},
        current
      )

    assert opened.calendar_dialog.kind == :exception
    assert opened.calendar_dialog.exception_id == event.id
    assert opened.calendar_dialog.period_editable? == false
    assert opened.calendar_dialog.start_time == "02:00"
    assert opened.calendar_dialog.end_time == "04:00"
    assert opened.draft == current.draft
  end

  test "resizing an exception block updates that exception" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)
    entry = hd(event.entries)

    resized =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{
          "gesture" => "resize-end",
          "source" => "exception",
          "exception_id" => event.id,
          "entry_id" => entry.id,
          "end_minutes" => "600"
        },
        saved
      )

    assert [updated] = resized.exception_draft.events
    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [{"08:00", "4"}, {"10:00", "null"}]
    assert resized.draft == saved.draft
  end

  test "resizing ignores a drop date on another day" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)
    entry = hd(event.entries)

    resized =
      drag_block(saved, %{
        "gesture" => "resize-end",
        "source" => "exception",
        "exception_id" => event.id,
        "entry_id" => entry.id,
        "source_date" => "2026-12-03",
        "date" => "2026-12-05",
        "end_hundredths" => Integer.to_string(hours(10))
      })

    assert [updated] = resized.exception_draft.events
    assert updated.period == event.period
    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [{"08:00", "4"}, {"10:00", "null"}]
    assert resized.draft == saved.draft
  end

  test "dragging an exception block across days of that exception only changes the time" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-04]),
        [
          %{id: "on", time: "08:00", value: "4", value_kind: :unsigned_integer},
          %{id: "back", time: "09:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    draft = ExceptionScheduleEditor.append_event(ExceptionScheduleEditor.empty_draft(), event)
    current = modal(exception_draft: draft, exception_snapshot: draft)

    moved =
      drag_block(current, %{
        "gesture" => "move",
        "source" => "exception",
        "exception_id" => event.id,
        "entry_id" => "on",
        "source_date" => "2026-12-03",
        "date" => "2026-12-04",
        "start_hundredths" => Integer.to_string(hours(10)),
        "end_hundredths" => Integer.to_string(hours(12))
      })

    assert [updated] = moved.exception_draft.events
    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [{"10:00", "4"}, {"12:00", "null"}]
    assert moved.draft == current.draft
  end

  test "ctrl-drag copies an exception window onto a weekly day" do
    saved = save_exception()
    event = hd(saved.exception_draft.events)
    entry = hd(event.entries)
    source = Enum.map(event.entries, &{&1.time, &1.value})

    copied =
      drag_block(saved, %{
        "gesture" => "copy",
        "source" => "exception",
        "exception_id" => event.id,
        "entry_id" => entry.id,
        "source_date" => "2026-12-03",
        "date" => "2026-12-04",
        "start_hundredths" => Integer.to_string(hours(10)),
        "end_hundredths" => Integer.to_string(hours(12))
      })

    assert [unchanged] = copied.exception_draft.events
    assert Enum.map(unchanged.entries, &{&1.time, &1.value}) == source

    assert Enum.map(ScheduleCalendar.day_entries(copied.draft, 5), &{&1.time, &1.value}) == [
             {"10:00", "4"},
             {"12:00", "0"}
           ]
  end

  test "moving an exception window onto another exception leaves the source" do
    source_event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [
          %{id: "on", time: "08:00", value: "4", value_kind: :unsigned_integer},
          %{id: "back", time: "09:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    target_event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-04], ~D[2026-12-04]),
        [
          %{id: "day", time: "12:00", value: "2", value_kind: :unsigned_integer},
          %{id: "night", time: "13:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    empty = ExceptionScheduleEditor.empty_draft()
    with_source = ExceptionScheduleEditor.append_event(empty, source_event)
    draft = ExceptionScheduleEditor.append_event(with_source, target_event)

    current = modal(exception_draft: draft, exception_snapshot: draft)

    moved =
      drag_block(current, %{
        "gesture" => "move",
        "source" => "exception",
        "exception_id" => source_event.id,
        "entry_id" => "on",
        "source_date" => "2026-12-03",
        "date" => "2026-12-04",
        "start_hundredths" => Integer.to_string(hours(15)),
        "end_hundredths" => Integer.to_string(hours(16))
      })

    [cleared, target] = moved.exception_draft.events
    assert cleared.id == source_event.id
    assert cleared.entries == []
    assert target.id == target_event.id

    assert Enum.map(target.entries, &{&1.time, &1.value}) == [
             {"12:00", "2"},
             {"13:00", "null"},
             {"15:00", "4"},
             {"16:00", "null"}
           ]
  end

  test "a same-day drag keeps a lower exception instead of hopping to the winner" do
    lower =
      ExceptionScheduleEditor.new_event(
        16,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [
          %{id: "on", time: "08:00", value: "4", value_kind: :unsigned_integer},
          %{id: "back", time: "09:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    winner =
      ExceptionScheduleEditor.new_event(
        1,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [
          %{id: "day", time: "12:00", value: "2", value_kind: :unsigned_integer},
          %{id: "night", time: "13:00", value: "null", value_kind: :unsigned_integer}
        ]
      )

    empty = ExceptionScheduleEditor.empty_draft()
    with_lower = ExceptionScheduleEditor.append_event(empty, lower)
    draft = ExceptionScheduleEditor.append_event(with_lower, winner)

    current = modal(exception_draft: draft, exception_snapshot: draft)

    moved =
      drag_block(current, %{
        "gesture" => "move",
        "source" => "exception",
        "exception_id" => lower.id,
        "entry_id" => "on",
        "source_date" => "2026-12-03",
        "date" => "2026-12-03",
        "start_hundredths" => Integer.to_string(hours(10)),
        "end_hundredths" => Integer.to_string(hours(11))
      })

    [updated_lower, updated_winner] = moved.exception_draft.events
    assert updated_lower.id == lower.id

    assert Enum.map(updated_lower.entries, &{&1.time, &1.value}) == [
             {"10:00", "4"},
             {"11:00", "null"}
           ]

    assert Enum.map(updated_winner.entries, &{&1.time, &1.value}) == [
             {"12:00", "2"},
             {"13:00", "null"}
           ]
  end

  test "adding the schedule default on a calendar reference stays visible" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}
    current = calendar_reference_modal(calendar_id)
    event = hd(current.exception_draft.events)

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-05", "start_minutes" => "60", "end_minutes" => "120"},
        current
      )

    assert opened.calendar_dialog.title == :exception_add
    assert opened.calendar_dialog.exception_id == event.id
    refute opened.calendar_dialog.period_editable?

    edited =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_edit",
        %{"source" => "exception", "exception_id" => event.id, "entry_id" => "night"},
        current
      )

    assert edited.calendar_dialog.title == :window_edit
    assert edited.calendar_dialog.value == "1"
    assert edited.calendar_dialog.start_time == "07:15"
    assert edited.calendar_dialog.end_time == "24:00"

    saved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "start_date" => "2026-12-01",
          "end_date" => "2026-12-02",
          "start_time" => "01:00",
          "end_time" => "02:00",
          "priority" => "1",
          "value" => "1"
        },
        opened
      )

    assert [updated] = saved.exception_draft.events
    assert updated.priority == 10
    assert updated.period.kind == :calendar_reference

    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [
             {"01:00", "1"},
             {"02:00", "null"},
             {"04:00", "2"},
             {"07:15", "1"}
           ]

    saturday = saturday_blocks(saved)

    assert Enum.any?(saturday, fn block ->
             block.source == :exception and block.value == "1" and block.offset == hours(1) and
               block.end_offset == hours(2) and block.lane == :exception
           end)

    assert Enum.any?(saturday, fn block ->
             block.source == :exception and block.value == "null" and block.offset == hours(2) and
               block.lane == :exception
           end)
  end

  test "an explicit null added to a calendar reference stays visible" do
    calendar_id = %ObjectIdentifier{type: :calendar, instance: 5}
    current = calendar_reference_modal(calendar_id)

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-05", "start_minutes" => "300", "end_minutes" => "360"},
        current
      )

    saved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "start_time" => "05:00",
          "end_time" => "06:00",
          "priority" => "1",
          "value" => "null"
        },
        opened
      )

    assert [updated] = saved.exception_draft.events
    assert updated.period.kind == :calendar_reference

    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [
             {"04:00", "2"},
             {"05:00", "null"},
             {"06:00", "2"},
             {"07:15", "1"}
           ]

    null_entry = Enum.find(updated.entries, &(&1.time == "05:00"))

    edited =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_edit",
        %{
          "source" => "exception",
          "exception_id" => updated.id,
          "entry_id" => null_entry.id
        },
        saved
      )

    assert edited.calendar_dialog.title == :window_edit
    assert edited.calendar_dialog.value == "null"
    assert edited.calendar_dialog.start_time == "05:00"
    assert edited.calendar_dialog.end_time == "06:00"

    assert Enum.any?(saturday_blocks(saved), fn block ->
             block.source == :exception and block.value == "null" and block.offset == hours(5) and
               block.lane == :exception and block.kind == :entry
           end)
  end

  test "adding inside an exception restores a stored schedule default" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [
          %{id: "on", time: "08:00", value: "4", value_kind: :unsigned_integer},
          %{id: "back", time: "09:00", value: "0", value_kind: :unsigned_integer}
        ]
      )

    draft = ExceptionScheduleEditor.append_event(ExceptionScheduleEditor.empty_draft(), event)
    current = modal(exception_draft: draft, exception_snapshot: draft)

    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "600", "end_minutes" => "720"},
        current
      )

    saved =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_save",
        %{
          "start_date" => "2026-12-01",
          "end_date" => "2026-12-02",
          "start_time" => "10:00",
          "end_time" => "12:00",
          "priority" => "1",
          "value" => "2"
        },
        opened
      )

    assert [updated] = saved.exception_draft.events
    assert updated.priority == 10
    assert updated.period == event.period

    assert Enum.map(updated.entries, &{&1.time, &1.value}) == [
             {"08:00", "4"},
             {"09:00", "0"},
             {"10:00", "2"},
             {"12:00", "0"}
           ]
  end

  test "a missing exception schedule blocks a changed draft and allows an unchanged one" do
    unchanged = modal(exception_error: :missing)
    assert ScheduleCalendarHandlers.exception_ready?(unchanged) == :ok
    refute ScheduleCalendarHandlers.exception_changed?(unchanged)

    changed =
      modal(
        exception_error: :missing,
        exception_draft: %{events: [%{id: "changed"}]}
      )

    assert ScheduleCalendarHandlers.exception_ready?(changed) ==
             {:error, :missing_exception_schedule}

    refute ScheduleCalendarHandlers.exception_changed?(changed)

    opened = open_menu(unchanged, "2026-12-03", "480")

    assert opened ==
             ScheduleCalendarHandlers.apply("schedule_calendar_new_exception", %{}, opened)
  end

  test "switching between weekdays and calendar keeps the weekly draft" do
    draft = weekly_with_value()
    current = modal(mode: :weekdays, draft: draft, draft_json: "not-json")

    calendar = ScheduleCalendarHandlers.switch_mode(current, :calendar)
    assert calendar.mode == :calendar
    assert calendar.draft == draft
    assert calendar.json_error == nil

    weekdays = ScheduleCalendarHandlers.switch_mode(calendar, :weekdays)
    assert weekdays.draft == draft
  end

  test "switching through JSON keeps an entry on a day that was empty" do
    array = empty_array()
    draft = weekly_with_value()

    exported =
      ScheduleCalendarHandlers.switch_mode(
        modal(
          mode: :calendar,
          draft: draft,
          property: %{property: :weekly_schedule, value: array}
        ),
        :json
      )

    assert exported.mode == :json
    assert exported.json_error == nil

    imported = ScheduleCalendarHandlers.switch_mode(exported, :calendar)

    assert imported.mode == :calendar
    assert imported.json_error == nil

    monday = hd(WeeklyScheduleEditor.draft_days(imported.draft))
    assert Enum.any?(monday.entries, &(&1.value == "5"))
  end

  test "switching from JSON imports the weekly draft" do
    array = BACnetArray.new(7, %DailySchedule{schedule: []})
    assert {:ok, json} = WeeklyScheduleEditor.encode_json(array)

    imported =
      ScheduleCalendarHandlers.switch_mode(
        modal(
          mode: :json,
          draft_json: json,
          property: %{property: :weekly_schedule, value: array}
        ),
        :calendar
      )

    assert imported.mode == :calendar
    assert imported.draft == WeeklyScheduleEditor.from_bacnet(array)
  end

  test "week controls move the visible Monday" do
    next_week =
      ScheduleCalendarHandlers.apply("schedule_calendar_week", %{"shift" => "next"}, modal())

    assert next_week.calendar_week == ~D[2026-12-07]

    picked =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_pick_week",
        %{"date" => "2026-01-07"},
        modal()
      )

    assert picked.calendar_week == ~D[2026-01-05]
  end

  defp drag_block(modal, params) do
    ScheduleCalendarHandlers.apply("schedule_calendar_drag", params, modal)
  end

  defp save_span(current, start_minutes, end_minutes, start_time, end_time, value) do
    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{
          "date" => "2026-12-03",
          "start_minutes" => start_minutes,
          "end_minutes" => end_minutes
        },
        current
      )

    ScheduleCalendarHandlers.apply(
      "schedule_calendar_save",
      %{
        "weekday" => "4",
        "start_time" => start_time,
        "end_time" => end_time,
        "value" => value
      },
      opened
    )
  end

  defp save_exception() do
    opened = open_menu("2026-12-03", "480")
    created = ScheduleCalendarHandlers.apply("schedule_calendar_new_exception", %{}, opened)

    ScheduleCalendarHandlers.apply(
      "schedule_calendar_save",
      %{
        "start_date" => "2026-12-03",
        "end_date" => "2026-12-03",
        "start_time" => "08:00",
        "end_time" => "09:00",
        "priority" => "10",
        "value" => "4"
      },
      created
    )
  end

  defp save_weekly() do
    opened =
      ScheduleCalendarHandlers.apply(
        "schedule_calendar_drag",
        %{"date" => "2026-12-03", "start_minutes" => "420", "end_minutes" => "1140"},
        modal()
      )

    ScheduleCalendarHandlers.apply(
      "schedule_calendar_save",
      %{"weekday" => "4", "start_time" => "07:00", "end_time" => "19:00", "value" => "2"},
      opened
    )
  end

  defp calendar_reference_modal(calendar_id) do
    period = %{
      kind: :calendar_reference,
      start_date: nil,
      end_date: nil,
      week_n_day: nil,
      calendar_id: calendar_id,
      source: calendar_id
    }

    entries = [
      %{id: "morning", time: "04:00", value: "2", value_kind: :unsigned_integer},
      %{id: "night", time: "07:15", value: "1", value_kind: :unsigned_integer}
    ]

    event = ExceptionScheduleEditor.new_event(10, period, entries)
    draft = ExceptionScheduleEditor.append_event(ExceptionScheduleEditor.empty_draft(), event)

    modal(
      schedule_default: "1",
      exception_draft: draft,
      exception_snapshot: draft,
      exception_calendars: %{calendar_id => [calendar_date(~D[2026-12-05])]}
    )
  end

  defp saturday_blocks(modal) do
    week =
      ScheduleCalendar.week_view(
        modal.draft,
        modal.exception_draft,
        ~D[2026-11-30],
        modal.schedule_default,
        modal.exception_calendars
      )

    saturday = Enum.find(week.days, &(&1.date == ~D[2026-12-05]))
    saturday.blocks
  end

  defp hours(hour), do: hour * 60 * 6_000

  defp calendar_date(%Date{} = date) do
    %CalendarEntry{
      type: :date,
      date: BACnetDate.from_date(date),
      date_range: nil,
      week_n_day: nil
    }
  end

  defp open_menu(date, minutes), do: open_menu(modal(), date, minutes)

  defp open_menu(current, date, minutes) do
    ScheduleCalendarHandlers.apply(
      "schedule_calendar_menu",
      %{"date" => date, "minutes" => minutes, "x" => "12", "y" => "24"},
      current
    )
  end

  defp weekly_with_value() do
    draft = WeeklyScheduleEditor.from_bacnet(empty_array())
    monday = ScheduleCalendar.day_entries(draft, 1)

    {:ok, entries} =
      BacView.BACnet.Protocol.ScheduleRange.place(
        monday,
        8 * 60 * 6_000,
        9 * 60 * 6_000,
        "5",
        :unsigned_integer,
        "0"
      )

    ScheduleCalendar.put_day_entries(draft, 1, entries)
  end

  defp modal(overrides \\ []) do
    draft = WeeklyScheduleEditor.from_bacnet(empty_array())
    empty = ExceptionScheduleEditor.empty_draft()

    base = %{
      editor: :weekly_schedule,
      property: %{property: :weekly_schedule, value: empty_array()},
      mode: :weekdays,
      draft: draft,
      value_kind: :unsigned_integer,
      draft_json: "[]",
      field_error: nil,
      json_error: nil,
      submit_error: nil,
      exception_draft: empty,
      exception_snapshot: empty,
      exception_error: nil,
      exception_calendars: %{},
      schedule_default: "0",
      calendar_week: ~D[2026-11-30],
      calendar_menu: nil,
      calendar_dialog: nil,
      calendar_confirm: nil
    }

    Map.merge(base, Map.new(overrides))
  end

  defp empty_array(), do: BACnetArray.new(7, %DailySchedule{schedule: []})
end
