defmodule BacView.BACnet.Protocol.ScheduleCalendarTest do
  use ExUnit.Case, async: true

  alias BACnet.Protocol.BACnetArray
  alias BACnet.Protocol.BACnetDate
  alias BACnet.Protocol.BACnetTime
  alias BACnet.Protocol.CalendarEntry
  alias BACnet.Protocol.DailySchedule
  alias BACnet.Protocol.DateRange
  alias BACnet.Protocol.SpecialEvent
  alias BACnet.Protocol.TimeValue

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.ScheduleCalendar
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  test "an active exception shares the day with the weekly schedule" do
    weekly = weekly_draft(8, 1)

    assert {:ok, exceptions} =
             ExceptionScheduleEditor.from_bacnet(
               [date_event(~D[2026-12-03], 16, 9, 2)],
               :unsigned_integer
             )

    week = ScheduleCalendar.week_view(weekly, exceptions, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    monday = Enum.find(week.days, &(&1.date == ~D[2026-11-30]))
    nine = hour_offset(9)

    assert thursday.exception_id

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.lane == :exception and block.value == "2" and
               block.offset == nine and block.resizable?
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.value == "1" and block.lane == :full and
               block.end_offset == nine and block.preview?
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.value == "1" and block.lane == :weekly and
               block.offset == nine and block.preview?
           end)

    refute monday.exception_id

    assert Enum.any?(monday.blocks, fn block ->
             block.source == :weekly and block.kind == :entry and block.value == "1" and
               block.lane == :full and block.resizable? and not block.preview?
           end)
  end

  test "an empty exception keeps the weekly schedule at full width" do
    weekly = weekly_draft(8, 1)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        []
      )

    week = ScheduleCalendar.week_view(weekly, %{events: [event]}, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))

    assert thursday.exception_id == event.id
    assert thursday.tone == 0
    refute Enum.any?(thursday.blocks, &(&1.source == :exception))

    assert Enum.all?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :full and block.preview?
           end)

    assert Enum.any?(thursday.blocks, &(&1.kind == :entry and &1.value == "1"))
  end

  test "an explicit null exception value stays visible beside the weekly schedule" do
    weekly = weekly_draft(0, 1)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [entry("08:00", "2", "on"), entry("12:00", "null", "off")]
      )

    week = ScheduleCalendar.week_view(weekly, %{events: [event]}, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    eight = hour_offset(8)
    noon = hour_offset(12)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.offset == eight and block.end_offset == noon and
               block.value == "2" and block.lane == :exception
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.offset == noon and block.value == "null" and
               block.lane == :exception and block.kind == :entry
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :full and block.end_offset == eight
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :weekly and block.offset == eight and
               block.end_offset == hour_offset(24) and block.value == "1"
           end)
  end

  test "an exception that starts at midnight uses the full column" do
    weekly = weekly_draft(8, 1)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [entry("00:00", "2", "all")]
      )

    week = ScheduleCalendar.week_view(weekly, %{events: [event]}, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.lane == :full and block.offset == 0 and
               block.value == "2" and block.resizable?
           end)

    refute Enum.any?(thursday.blocks, &(&1.source == :weekly))
  end

  test "an explicit null after a value keeps the weekly schedule beside the exception" do
    weekly = weekly_draft(0, 1)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [entry("00:00", "1", "on"), entry("12:00", "null", "off")]
      )

    week = ScheduleCalendar.week_view(weekly, %{events: [event]}, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    noon = hour_offset(12)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.offset == 0 and block.end_offset == noon and
               block.value == "1" and block.lane == :exception
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.offset == noon and
               block.end_offset == hour_offset(24) and block.value == "null" and
               block.lane == :exception
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :weekly and block.offset == 0 and
               block.end_offset == hour_offset(24)
           end)

    refute Enum.any?(thursday.blocks, &(&1.lane == :full))
  end

  test "an explicit null from midnight does not cover the column" do
    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [entry("00:00", "null", "off")]
      )

    week =
      ScheduleCalendar.week_view(weekly_draft(0, 1), %{events: [event]}, ~D[2026-11-30], "1", %{})

    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.value == "null" and block.lane == :exception and
               block.offset == 0 and block.end_offset == hour_offset(24)
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :weekly and block.offset == 0
           end)

    refute Enum.any?(thursday.blocks, &(&1.lane == :full))
  end

  test "an explicit null on a higher exception hides the lower one there" do
    period = ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03])
    higher = ExceptionScheduleEditor.new_event(10, period, [entry("09:00", "null", "high")])
    lower = ExceptionScheduleEditor.new_event(16, period, [entry("09:00", "5", "low")])

    exceptions =
      %{events: []}
      |> ExceptionScheduleEditor.append_event(higher)
      |> ExceptionScheduleEditor.append_event(lower)

    week =
      ScheduleCalendar.week_view(weekly_draft(8, 1), exceptions, ~D[2026-11-30], "0", %{})

    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    nine = hour_offset(9)
    [higher_event, lower_event] = exceptions.events

    assert Enum.any?(thursday.blocks, fn block ->
             block.exception_id == higher_event.id and block.value == "null" and
               block.offset == nine and block.lane == :exception
           end)

    refute Enum.any?(thursday.blocks, &(&1.exception_id == lower_event.id))
  end

  test "a lower-priority exception shows where a higher one is null" do
    weekly = weekly_draft(8, 1)
    period = ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03])
    higher = ExceptionScheduleEditor.new_event(10, period, [])
    lower = ExceptionScheduleEditor.new_event(16, period, [entry("09:00", "5", "low")])

    exceptions =
      %{events: []}
      |> ExceptionScheduleEditor.append_event(higher)
      |> ExceptionScheduleEditor.append_event(lower)

    week = ScheduleCalendar.week_view(weekly, exceptions, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    nine = hour_offset(9)
    [higher_event, lower_event] = exceptions.events

    assert thursday.exception_id == higher_event.id

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.exception_id == lower_event.id and
               block.value == "5" and block.offset == nine and block.lane == :exception
           end)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :weekly and block.lane == :weekly and block.offset == nine
           end)
  end

  test "an exception value equal to the schedule default stays active" do
    weekly = weekly_draft(8, 1)

    event =
      ExceptionScheduleEditor.new_event(
        10,
        ExceptionScheduleEditor.date_period(~D[2026-12-03], ~D[2026-12-03]),
        [entry("09:00", "0", "default")]
      )

    week = ScheduleCalendar.week_view(weekly, %{events: [event]}, ~D[2026-11-30], "0", %{})
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))
    nine = hour_offset(9)

    assert Enum.any?(thursday.blocks, fn block ->
             block.source == :exception and block.value == "0" and block.offset == nine and
               block.lane == :exception and block.resizable?
           end)
  end

  test "days won by the same exception share a tone" do
    assert {:ok, exceptions} =
             ExceptionScheduleEditor.from_bacnet(
               [
                 date_event(~D[2026-12-01], ~D[2026-12-02], 16, 9, 2),
                 date_event(~D[2026-12-03], 10, 10, 3)
               ],
               :unsigned_integer
             )

    weekly = WeeklyScheduleEditor.from_bacnet(BACnetArray.new(7, %DailySchedule{schedule: []}))
    week = ScheduleCalendar.week_view(weekly, exceptions, ~D[2026-11-30], "0", %{})

    tuesday = Enum.find(week.days, &(&1.date == ~D[2026-12-01]))
    wednesday = Enum.find(week.days, &(&1.date == ~D[2026-12-02]))
    thursday = Enum.find(week.days, &(&1.date == ~D[2026-12-03]))

    assert tuesday.tone == wednesday.tone
    assert tuesday.exception_id == wednesday.exception_id
    assert thursday.tone != tuesday.tone
  end

  test "shifts the visible week from Monday" do
    assert ScheduleCalendar.beginning_of_week(~D[2026-12-03]) == ~D[2026-11-30]
    assert ScheduleCalendar.shift_week(~D[2026-11-30], :next) == ~D[2026-12-07]
    assert ScheduleCalendar.shift_week(~D[2026-11-30], :prev) == ~D[2026-11-23]
  end

  defp weekly_draft(hour, number) do
    daily = %DailySchedule{schedule: [time_value(hour, number)]}
    WeeklyScheduleEditor.from_bacnet(BACnetArray.new(7, daily))
  end

  defp date_event(%Date{} = start_date, %Date{} = end_date, priority, hour, number) do
    %SpecialEvent{
      period: range_period(start_date, end_date),
      list: [time_value(hour, number)],
      priority: priority
    }
  end

  defp date_event(%Date{} = date, priority, hour, number) do
    %SpecialEvent{
      period: %CalendarEntry{
        type: :date,
        date: BACnetDate.from_date(date),
        date_range: nil,
        week_n_day: nil
      },
      list: [time_value(hour, number)],
      priority: priority
    }
  end

  defp hour_offset(hour), do: hour * 60 * 6_000

  defp entry(time, value, id) do
    %{id: id, time: time, value: value, value_kind: :unsigned_integer}
  end

  defp time_value(hour, number) do
    %TimeValue{
      time: %BACnetTime{hour: hour, minute: 0, second: 0, hundredth: 0},
      value: {:unsigned_integer, number}
    }
  end

  defp range_period(start_date, end_date) do
    %CalendarEntry{
      type: :date_range,
      date: nil,
      date_range: %DateRange{
        start_date: BACnetDate.from_date(start_date),
        end_date: BACnetDate.from_date(end_date)
      },
      week_n_day: nil
    }
  end
end
