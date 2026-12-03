defmodule BacView.BACnet.Protocol.ScheduleCalendar do
  @moduledoc false

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.ScheduleRange
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  @type block :: %{
          kind: :gap | :entry,
          entry_id: String.t() | nil,
          value: String.t(),
          value_kind: WeeklyScheduleEditor.value_kind() | nil,
          offset: non_neg_integer(),
          end_offset: pos_integer(),
          standard?: boolean(),
          source: :weekly | :exception,
          exception_id: String.t() | nil,
          tone: non_neg_integer() | nil,
          lane: :full | :weekly | :exception,
          preview?: boolean(),
          resizable?: boolean()
        }

  @type day_view :: %{
          date: Date.t(),
          weekday: pos_integer(),
          exception_id: String.t() | nil,
          tone: non_neg_integer() | nil,
          blocks: [block()]
        }

  @type week_view :: %{
          week_start: Date.t(),
          days: [day_view()]
        }

  @spec beginning_of_week(Date.t()) :: Date.t()
  def beginning_of_week(%Date{} = date), do: Date.beginning_of_week(date, :monday)

  @spec shift_week(Date.t(), :prev | :next) :: Date.t()
  def shift_week(%Date{} = week_start, :prev), do: Date.add(week_start, -7)
  def shift_week(%Date{} = week_start, :next), do: Date.add(week_start, 7)

  @doc """
  Builds one week for the calendar.

  The header is the highest-priority exception that matches the day. Stored
  time-values of the highest exception that has already started are drawn,
  including an explicit NULL. Before the first of those points the weekly
  schedule fills the column. From the first point through midnight the two
  schedules share the column. The exception fills the column only when
  non-NULL values run from midnight to midnight. An explicit NULL returns
  to the weekly schedule, so that span stays beside it and does not count
  as coverage.
  """
  @spec week_view(map(), map(), Date.t(), String.t(), map()) :: week_view()
  def week_view(weekly_draft, exception_draft, %Date{} = week_start, default_value, calendars)
      when is_binary(default_value) and is_map(calendars) do
    days =
      Enum.map(0..6, fn offset ->
        date = Date.add(week_start, offset)
        weekday = Date.day_of_week(date)
        events = ranked_events(exception_draft, date, calendars)
        weekly_entries = day_entries(weekly_draft, weekday)

        %{
          date: date,
          weekday: weekday,
          exception_id: header_id(events),
          tone: nil,
          blocks: day_blocks(weekly_entries, events, default_value)
        }
      end)

    %{week_start: week_start, days: assign_tones(days)}
  end

  @spec value_tones([block()]) :: %{optional(String.t()) => non_neg_integer()}
  def value_tones(blocks) when is_list(blocks) do
    tones =
      blocks
      |> Enum.reject(&(&1.kind == :gap or &1.standard? or &1.source != :weekly))
      |> Enum.map(& &1.value)
      |> Enum.uniq()
      |> Enum.with_index()

    Map.new(tones, fn {value, index} -> {value, rem(index, 6)} end)
  end

  @spec day_entries(map(), pos_integer()) :: [WeeklyScheduleEditor.entry()]
  def day_entries(weekly_draft, weekday) when weekday in 1..7 do
    weekly_draft
    |> WeeklyScheduleEditor.draft_days()
    |> Enum.find_value([], fn day ->
      if day.index == weekday, do: day.entries
    end)
  end

  @spec put_day_entries(map(), pos_integer(), [WeeklyScheduleEditor.entry()]) :: map()
  def put_day_entries(%{days: days} = draft, weekday, entries) when weekday in 1..7 do
    %{
      draft
      | days:
          Enum.map(days, fn day ->
            if day.index == weekday, do: %{day | entries: entries}, else: day
          end)
    }
  end

  defp ranked_events(draft, date, calendars) do
    draft
    |> ExceptionScheduleEditor.matching_events(date, calendars)
    |> Enum.sort_by(fn event -> {event.priority, event.order} end)
  end

  defp header_id([%{id: id} | _rest]), do: id
  defp header_id(_events), do: nil

  defp day_blocks(weekly_entries, events, default_value) do
    prepared = Enum.map(events, fn event -> {event, timed_entries(event.entries)} end)
    segments = segments(prepared)
    exception = exception_pieces(segments)

    if covers_whole_day?(exception) do
      Enum.map(exception, fn block -> %{block | lane: :full} end)
    else
      weekly = weekly_pieces(weekly_entries, default_value, segments, events != [])
      weekly ++ exception
    end
  end

  defp covers_whole_day?(blocks) do
    limit = day_end()

    case Enum.sort_by(blocks, & &1.offset) do
      [%{offset: 0} = first | rest] ->
        covering?(first) and reaches_midnight?(rest, first.end_offset, limit)

      _blocks ->
        false
    end
  end

  defp covering?(%{value: value}), do: not WeeklyScheduleEditor.null_input?(value)

  defp reaches_midnight?([], covered, limit), do: covered == limit

  defp reaches_midnight?([%{offset: offset} = block | rest], covered, limit) do
    if offset == covered and covering?(block) do
      reaches_midnight?(rest, block.end_offset, limit)
    else
      false
    end
  end

  defp segments(prepared) do
    prepared
    |> boundaries()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.map(fn [start_offset, end_offset] ->
      {start_offset, end_offset, winner_at(prepared, start_offset)}
    end)
  end

  defp boundaries(prepared) do
    offsets =
      Enum.flat_map(prepared, fn {_event, entries} ->
        Enum.map(entries, & &1.offset)
      end)

    Enum.sort(Enum.uniq([0, day_end() | offsets]))
  end

  defp winner_at(prepared, offset) do
    Enum.find_value(prepared, fn {event, entries} ->
      case current_entry(entries, offset) do
        entry when is_map(entry) -> {event, entry, entries}
        _missing -> nil
      end
    end)
  end

  defp current_entry(entries, offset) do
    covered = Enum.filter(entries, &(&1.offset <= offset))
    List.last(covered)
  end

  defp weekly_pieces(entries, default_value, segments, preview?) do
    spans = lane_spans(segments)
    blocks = ScheduleRange.blocks(entries, default_value)
    Enum.flat_map(blocks, &clip_block(&1, spans, preview?))
  end

  defp lane_spans(segments) do
    spans =
      Enum.map(segments, fn {start_offset, end_offset, winner} ->
        lane = if winner, do: :weekly, else: :full
        {start_offset, end_offset, lane}
      end)

    merge_spans(spans)
  end

  defp merge_spans(spans) do
    spans
    |> Enum.reduce([], &push_span/2)
    |> Enum.reverse()
  end

  defp push_span({start_offset, end_offset, lane}, []), do: [{start_offset, end_offset, lane}]

  defp push_span({start_offset, end_offset, lane}, [{prev_start, prev_end, prev_lane} | rest]) do
    if prev_end == start_offset and prev_lane == lane do
      [{prev_start, end_offset, lane} | rest]
    else
      [{start_offset, end_offset, lane}, {prev_start, prev_end, prev_lane} | rest]
    end
  end

  defp clip_block(block, spans, preview?) do
    Enum.flat_map(spans, fn {start_offset, end_offset, lane} ->
      clip_start = max(block.offset, start_offset)
      clip_end = min(block.end_offset, end_offset)

      if clip_start < clip_end do
        [clipped_block(block, clip_start, clip_end, lane, preview?)]
      else
        []
      end
    end)
  end

  defp clipped_block(block, clip_start, clip_end, lane, preview?) do
    %{
      kind: block.kind,
      entry_id: block.entry_id,
      value: block.value,
      value_kind: block.value_kind,
      offset: clip_start,
      end_offset: clip_end,
      standard?: block.standard?,
      source: :weekly,
      exception_id: nil,
      tone: nil,
      lane: lane,
      preview?: preview?,
      resizable?: block.kind == :entry and not preview?
    }
  end

  defp exception_pieces(segments) do
    segments
    |> Enum.reduce([], &push_exception_segment/2)
    |> Enum.reverse()
    |> Enum.map(&exception_block/1)
  end

  defp push_exception_segment({_start_offset, _end_offset, nil}, acc), do: acc

  defp push_exception_segment({start_offset, end_offset, {event, entry, entries}}, acc) do
    push_exception(acc, {start_offset, end_offset, event, entry, entries})
  end

  defp push_exception([], segment), do: [segment]

  defp push_exception(
         [{prev_start, prev_end, prev_event, prev_entry, prev_entries} | rest],
         {start_offset, end_offset, event, entry, entries}
       ) do
    if prev_end == start_offset and prev_event.id == event.id and prev_entry.id == entry.id do
      [{prev_start, end_offset, event, entry, entries} | rest]
    else
      [
        {start_offset, end_offset, event, entry, entries},
        {prev_start, prev_end, prev_event, prev_entry, prev_entries}
        | rest
      ]
    end
  end

  defp exception_block({start_offset, end_offset, event, entry, entries}) do
    %{
      kind: :entry,
      entry_id: entry.id,
      value: entry.value,
      value_kind: entry.value_kind,
      offset: start_offset,
      end_offset: end_offset,
      standard?: false,
      source: :exception,
      exception_id: event.id,
      tone: nil,
      lane: :exception,
      preview?: false,
      resizable?: start_offset == entry.offset and end_offset == natural_end(entries, entry)
    }
  end

  defp natural_end(entries, entry) do
    Enum.find_value(entries, day_end(), fn item ->
      if item.offset > entry.offset, do: item.offset
    end)
  end

  defp timed_entries(entries) when is_list(entries) do
    limit = day_end()
    timed = Enum.reduce(entries, %{}, fn entry, acc -> put_timed_entry(acc, entry, limit) end)
    values = Map.values(timed)
    Enum.sort_by(values, & &1.offset)
  end

  defp timed_entries(_entries), do: []

  defp put_timed_entry(acc, %{time: time} = entry, limit) do
    case WeeklyScheduleEditor.time_to_hundredths(time) do
      {:ok, offset} when is_integer(offset) and offset >= 0 and offset < limit ->
        Map.put(acc, offset, Map.put(entry, :offset, offset))

      _other ->
        acc
    end
  end

  defp put_timed_entry(acc, _entry, _limit), do: acc

  defp day_end(), do: WeeklyScheduleEditor.day_end_hundredths()

  defp assign_tones(days) do
    tones = tone_map(days)

    Enum.map(days, fn day ->
      blocks = Enum.map(day.blocks, &paint_block(&1, tones))
      %{day | tone: Map.get(tones, day.exception_id), blocks: blocks}
    end)
  end

  defp tone_map(days) do
    tones =
      days
      |> Enum.flat_map(&tone_ids/1)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.with_index()

    Map.new(tones, fn {id, index} -> {id, rem(index, 6)} end)
  end

  defp tone_ids(day) do
    [day.exception_id | Enum.map(day.blocks, & &1.exception_id)]
  end

  defp paint_block(block, tones) do
    %{block | tone: Map.get(tones, block.exception_id)}
  end
end
