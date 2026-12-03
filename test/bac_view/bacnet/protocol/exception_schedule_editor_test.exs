defmodule BacView.BACnet.Protocol.ExceptionScheduleEditorTest do
  use ExUnit.Case, async: true

  alias BACnet.Protocol.ApplicationTags.Encoding
  alias BACnet.Protocol.BACnetArray
  alias BACnet.Protocol.BACnetDate
  alias BACnet.Protocol.BACnetTime
  alias BACnet.Protocol.CalendarEntry
  alias BACnet.Protocol.DateRange
  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.ObjectsUtility
  alias BACnet.Protocol.SpecialEvent
  alias BACnet.Protocol.TimeValue
  alias BACnet.Protocol.WeekNDay

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor

  test "round-trips a single date and a date range" do
    events = [
      event(date_period(~D[2026-12-03]), 16, 7),
      event(range_period(~D[2026-12-01], ~D[2026-12-05]), 10, 8)
    ]

    assert {:ok, draft} = ExceptionScheduleEditor.from_bacnet(events, :unsigned_integer)
    assert {:ok, encoded} = ExceptionScheduleEditor.to_bacnet(draft, :unsigned_integer)

    assert_events(encoded, events)
    assert Enum.map(draft.events, & &1.period.kind) == [:date, :date_range]

    assert Enum.map(draft.events, &ExceptionScheduleEditor.period_editable?(&1.period)) == [
             true,
             true
           ]
  end

  test "preserves weekNDay, calendar references, and wildcard dates" do
    week = %WeekNDay{month: 12, week_of_month: 1, weekday: 4}

    week_period = %CalendarEntry{
      type: :week_n_day,
      date: nil,
      date_range: nil,
      week_n_day: week
    }

    pattern = %CalendarEntry{
      type: :date,
      date: %BACnetDate{year: :unspecified, month: 12, day: 25, weekday: :unspecified},
      date_range: nil,
      week_n_day: nil
    }

    calendar = %ObjectIdentifier{type: :calendar, instance: 3}

    events = [
      event(week_period, 9, 6),
      %SpecialEvent{period: calendar, list: [time_value(1, 0)], priority: 4},
      event(pattern, 16, 12)
    ]

    assert {:ok, draft} = ExceptionScheduleEditor.from_bacnet(events, :unsigned_integer)
    assert {:ok, encoded} = ExceptionScheduleEditor.to_bacnet(draft, :unsigned_integer)
    assert_events(encoded, events)

    refute Enum.any?(draft.events, &ExceptionScheduleEditor.period_editable?(&1.period))
  end

  test "the lowest priority wins and an earlier entry breaks a tie" do
    later = event(date_period(~D[2026-12-03]), 8, 11)
    earlier = event(date_period(~D[2026-12-03]), 8, 6)
    stronger = event(date_period(~D[2026-12-03]), 2, 9)

    assert {:ok, tied} = ExceptionScheduleEditor.from_bacnet([earlier, later], :unsigned_integer)
    winner = ExceptionScheduleEditor.winning_event(tied, ~D[2026-12-03], %{})
    assert winner.order == 0
    assert hd(winner.entries).time == "06:00"

    assert {:ok, ranked} =
             ExceptionScheduleEditor.from_bacnet([later, stronger], :unsigned_integer)

    ranked_winner = ExceptionScheduleEditor.winning_event(ranked, ~D[2026-12-03], %{})
    assert ranked_winner.priority == 2
  end

  test "matches weekNDay, date ranges, and calendar date lists" do
    assert Date.day_of_week(~D[2026-12-03]) == 4

    week = %WeekNDay{month: 12, week_of_month: 1, weekday: 4}

    week_event =
      event(
        %CalendarEntry{type: :week_n_day, date: nil, date_range: nil, week_n_day: week},
        16,
        8
      )

    range_event = event(range_period(~D[2026-05-01], ~D[2026-05-03]), 16, 8)

    assert {:ok, draft} =
             ExceptionScheduleEditor.from_bacnet([week_event, range_event], :unsigned_integer)

    [week_draft, range_draft] = draft.events

    assert ExceptionScheduleEditor.matches?(week_draft, ~D[2026-12-03], %{})
    refute ExceptionScheduleEditor.matches?(week_draft, ~D[2026-12-10], %{})
    assert ExceptionScheduleEditor.matches?(range_draft, ~D[2026-05-02], %{})
    refute ExceptionScheduleEditor.matches?(range_draft, ~D[2026-05-04], %{})

    calendar_id = %ObjectIdentifier{type: :calendar, instance: 7}

    {:ok, calendar_draft} =
      ExceptionScheduleEditor.from_bacnet(
        [
          %SpecialEvent{period: calendar_id, list: [time_value(0, 0)], priority: 1}
        ],
        :unsigned_integer
      )

    calendars = %{calendar_id => [date_period(~D[2026-12-03])]}
    [calendar_event] = calendar_draft.events

    assert ExceptionScheduleEditor.matches?(calendar_event, ~D[2026-12-03], calendars)
    refute ExceptionScheduleEditor.matches?(calendar_event, ~D[2026-12-04], calendars)

    rich = %{
      calendar_id => %{
        dates: [date_period(~D[2026-12-03])],
        name: "Feiertage",
        description: "Gesetzliche Feiertage"
      }
    }

    assert ExceptionScheduleEditor.matches?(calendar_event, ~D[2026-12-03], rich)
    refute ExceptionScheduleEditor.matches?(calendar_event, ~D[2026-12-04], rich)
  end

  test "rejects a value that is not an exception schedule" do
    assert ExceptionScheduleEditor.from_bacnet(:nope, :unsigned_integer) ==
             {:error, :unsupported_exception_schedule}
  end

  test "encodes a variable BACnetArray that property casting accepts" do
    events = [event(date_period(~D[2026-12-03]), 16, 7)]
    schedule = %ObjectIdentifier{type: :schedule, instance: 1}

    assert {:ok, draft} = ExceptionScheduleEditor.from_bacnet(events, :unsigned_integer)
    assert {:ok, encoded} = ExceptionScheduleEditor.to_bacnet(draft, :unsigned_integer)
    assert %BACnetArray{fixed_size: nil} = encoded

    assert {:ok, encodings} =
             ObjectsUtility.cast_value_to_property(schedule, :exception_schedule, encoded)

    assert Enum.all?(encodings, &match?(%Encoding{}, &1))

    assert {:error, {:invalid_property_value, {:exception_schedule, ^events}}} =
             ObjectsUtility.cast_value_to_property(schedule, :exception_schedule, events)
  end

  test "an empty draft encodes to an empty variable array" do
    assert {:ok, encoded} =
             ExceptionScheduleEditor.to_bacnet(
               ExceptionScheduleEditor.empty_draft(),
               :unsigned_integer
             )

    assert %BACnetArray{fixed_size: nil, size: 0} = encoded

    assert {:ok, []} =
             ObjectsUtility.cast_value_to_property(
               %ObjectIdentifier{type: :schedule, instance: 1},
               :exception_schedule,
               encoded
             )
  end

  test "changed? treats an equivalent list or array as unchanged" do
    events = [event(date_period(~D[2026-12-03]), 16, 7)]
    assert {:ok, draft} = ExceptionScheduleEditor.from_bacnet(events, :unsigned_integer)
    assert {:ok, encoded} = ExceptionScheduleEditor.to_bacnet(draft, :unsigned_integer)

    refute ExceptionScheduleEditor.changed?(draft, encoded, :unsigned_integer)

    refute ExceptionScheduleEditor.changed?(
             draft,
             BACnetArray.to_list(encoded),
             :unsigned_integer
           )

    refute ExceptionScheduleEditor.changed?(
             ExceptionScheduleEditor.empty_draft(),
             nil,
             :unsigned_integer
           )

    assert ExceptionScheduleEditor.changed?(
             ExceptionScheduleEditor.empty_draft(),
             encoded,
             :unsigned_integer
           )
  end

  defp assert_events(encoded, original) do
    assert %BACnetArray{fixed_size: nil} = encoded
    assert BACnetArray.size(encoded) == length(original)

    pairs = Enum.zip(BACnetArray.to_list(encoded), original)

    Enum.each(pairs, fn {encoded_event, original_event} ->
      assert encoded_event.period == original_event.period
      assert encoded_event.priority == original_event.priority
      assert Enum.map(encoded_event.list, & &1.time) == Enum.map(original_event.list, & &1.time)

      encoded_numbers = Enum.map(encoded_event.list, &value_number/1)
      original_numbers = Enum.map(original_event.list, &value_number/1)
      assert encoded_numbers == original_numbers
    end)
  end

  defp value_number(%TimeValue{value: {:unsigned_integer, number}}), do: number

  defp value_number(%TimeValue{value: %Encoding{type: :unsigned_integer, value: number}}),
    do: number

  defp event(period, priority, hour) do
    %SpecialEvent{period: period, list: [time_value(hour, 0)], priority: priority}
  end

  defp time_value(hour, minute) do
    %TimeValue{
      time: %BACnetTime{hour: hour, minute: minute, second: 0, hundredth: 0},
      value: {:unsigned_integer, 2}
    }
  end

  defp date_period(%Date{} = date) do
    %CalendarEntry{
      type: :date,
      date: BACnetDate.from_date(date),
      date_range: nil,
      week_n_day: nil
    }
  end

  defp range_period(%Date{} = start_date, %Date{} = end_date) do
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
