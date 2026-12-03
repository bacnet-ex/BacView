defmodule BacView.BACnet.Protocol.ScheduleRangeTest do
  use ExUnit.Case, async: true

  alias BacView.BACnet.Protocol.ScheduleRange
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  test "places a block and restores the schedule default at the end" do
    assert {:ok, entries} = place([], 7, 19, "2")

    assert Enum.map(entries, &{&1.time, &1.value}) == [{"07:00", "2"}, {"19:00", "0"}]
  end

  test "a block inside an existing one restores the previous value" do
    assert {:ok, base} = place([], 7, 19, "2")
    assert {:ok, split} = place(base, 10, 12, "3")

    assert Enum.map(split, &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"10:00", "3"},
             {"12:00", "2"},
             {"19:00", "0"}
           ]
  end

  test "deleting a block also removes the point that only restored the previous value" do
    assert {:ok, split} = place([], 7, 19, "2")
    assert {:ok, split} = place(split, 10, 12, "3")
    ten = Enum.find(split, &(&1.time == "10:00"))

    assert {:ok, deleted} = ScheduleRange.delete(split, ten.id, "0")
    assert Enum.map(deleted, &{&1.time, &1.value}) == [{"07:00", "2"}, {"19:00", "0"}]
  end

  test "a block that ends at midnight does not insert another point" do
    assert {:ok, entries} = place([], 22, 24, "1")
    assert Enum.map(entries, & &1.time) == ["22:00"]
  end

  test "does not insert a point when the new value is already in effect" do
    assert {:ok, entries} = place([], 8, 10, "0")
    assert entries == []
  end

  test "keeps entries whose time cannot be parsed" do
    invalid = %{id: "bad", time: "nope", value: "9", value_kind: :unsigned_integer}

    assert {:ok, entries} = place([invalid], 1, 2, "4")
    assert Enum.any?(entries, &(&1.id == "bad"))
  end

  test "same_value? matches decimal text and leaves bitstrings alone" do
    assert ScheduleRange.same_value?("1", "1.0")
    assert ScheduleRange.same_value?(" null ", "NULL")
    refute ScheduleRange.same_value?("10", "010")
  end

  test "blocks mark the leading default and an explicit default as gaps" do
    assert {:ok, entries} = place([], 7, 19, "2")
    blocks = ScheduleRange.blocks(entries, "0")

    assert [
             %{kind: :gap, standard?: true, value: "0"},
             %{kind: :entry, standard?: false, value: "2"},
             %{kind: :gap, standard?: true, value: "0"}
           ] = Enum.map(blocks, &Map.take(&1, [:kind, :standard?, :value]))
  end

  test "a later block restores the value already covering its end" do
    assert {:ok, first} = place([], 4, 12, "null", "1")
    assert Enum.map(first, &{&1.time, &1.value}) == [{"04:00", "null"}, {"12:00", "1"}]

    assert {:ok, second} = place(first, 12, 15, "2", "1")

    assert Enum.map(second, &{&1.time, &1.value}) == [
             {"04:00", "null"},
             {"12:00", "2"},
             {"15:00", "1"}
           ]
  end

  test "dragging the end earlier pulls the following item with it" do
    assert {:ok, entries} = place([], 7, 12, "2")
    assert {:ok, entries} = place(entries, 12, 15, "3")
    start = Enum.find(entries, &(&1.time == "07:00"))

    assert {:ok, resized} = ScheduleRange.resize_end(entries, start.id, hours(10), "0")

    assert Enum.map(resized, &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"10:00", "3"},
             {"15:00", "0"}
           ]
  end

  test "dragging the end later keeps the value that was already there" do
    assert {:ok, entries} = place([], 7, 12, "2")
    assert {:ok, entries} = place(entries, 12, 18, "3")
    start = Enum.find(entries, &(&1.time == "07:00"))

    assert {:ok, resized} = ScheduleRange.resize_end(entries, start.id, hours(15), "0")

    assert Enum.map(resized, &{&1.time, &1.value}) == [
             {"07:00", "2"},
             {"15:00", "3"},
             {"18:00", "0"}
           ]
  end

  test "dragging the start later extends the previous value" do
    assert {:ok, entries} = place([], 7, 19, "2")
    start = Enum.find(entries, &(&1.time == "07:00"))

    assert {:ok, resized} = ScheduleRange.resize_start(entries, start.id, hours(8), "0")
    assert Enum.map(resized, &{&1.time, &1.value}) == [{"08:00", "2"}, {"19:00", "0"}]
  end

  test "dragging the start earlier covers the previous item" do
    assert {:ok, entries} = place([], 7, 19, "2")
    assert {:ok, entries} = place(entries, 10, 12, "3")
    three = Enum.find(entries, &(&1.time == "10:00"))

    assert {:ok, resized} = ScheduleRange.resize_start(entries, three.id, hours(7), "0")

    assert Enum.map(resized, &{&1.time, &1.value}) == [
             {"07:00", "3"},
             {"12:00", "2"},
             {"19:00", "0"}
           ]
  end

  test "an exception keeps a first value equal to the schedule default" do
    assert {:ok, entries} =
             ScheduleRange.place(
               [],
               hours(1),
               hours(2),
               "1",
               :unsigned_integer,
               "1",
               absent: "null"
             )

    assert Enum.map(entries, &{&1.time, &1.value}) == [{"01:00", "1"}, {"02:00", "null"}]
  end

  test "an exception keeps a leading null when a later block is added" do
    leading = [
      %{id: "n", time: "00:00", value: "null", value_kind: :unsigned_integer},
      %{id: "t", time: "08:00", value: "2", value_kind: :unsigned_integer}
    ]

    assert {:ok, updated} =
             ScheduleRange.place(
               leading,
               hours(10),
               hours(12),
               "1",
               :unsigned_integer,
               "1",
               absent: "null"
             )

    assert Enum.map(updated, &{&1.time, &1.value}) == [
             {"00:00", "null"},
             {"08:00", "2"},
             {"10:00", "1"},
             {"12:00", "2"}
           ]
  end

  test "deleting an exception block also removes a null that only closed it" do
    assert {:ok, entries} =
             ScheduleRange.place(
               [],
               hours(8),
               hours(9),
               "4",
               :unsigned_integer,
               "0",
               absent: "null"
             )

    assert Enum.map(entries, &{&1.time, &1.value}) == [{"08:00", "4"}, {"09:00", "null"}]
    start = Enum.find(entries, &(&1.time == "08:00"))

    assert {:ok, deleted} = ScheduleRange.delete(entries, start.id, "0", absent: "null")
    assert deleted == []
  end

  test "entry_span includes a null point and a default-valued point" do
    entries = [
      %{id: "n", time: "04:00", value: "null", value_kind: :unsigned_integer},
      %{id: "d", time: "07:15", value: "1", value_kind: :unsigned_integer}
    ]

    assert {:ok, null_start, null_end, "null"} = ScheduleRange.entry_span(entries, "n")
    assert null_start == hours(4)
    assert null_end == hours(7) + 15 * 6_000

    assert {:ok, default_start, default_end, "1"} = ScheduleRange.entry_span(entries, "d")
    assert default_start == hours(7) + 15 * 6_000
    assert default_end == hours(24)
  end

  test "moving a block leaves the previous value behind and restores the destination" do
    assert {:ok, entries} = place([], 7, 12, "2")
    assert {:ok, entries} = place(entries, 12, 18, "3")
    two = Enum.find(entries, &(&1.time == "07:00"))

    assert {:ok, moved} = ScheduleRange.move(entries, two.id, hours(14), hours(19), "0")

    assert Enum.map(moved, &{&1.time, &1.value}) == [
             {"12:00", "3"},
             {"14:00", "2"},
             {"19:00", "0"}
           ]
  end

  defp place(entries, start_hour, end_hour, value, default \\ "0") do
    ScheduleRange.place(
      entries,
      hours(start_hour),
      hours(end_hour),
      value,
      :unsigned_integer,
      default
    )
  end

  defp hours(24), do: WeeklyScheduleEditor.day_end_hundredths()
  defp hours(hour), do: hour * 60 * 6_000
end
