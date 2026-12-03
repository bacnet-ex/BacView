defmodule BacView.BACnet.Protocol.ExceptionScheduleEditor do
  @moduledoc false

  alias BACnet.Protocol.BACnetArray
  alias BACnet.Protocol.BACnetDate
  alias BACnet.Protocol.CalendarEntry
  alias BACnet.Protocol.DateRange
  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.SpecialEvent
  alias BACnet.Protocol.WeekNDay

  alias BacView.BACnet.Protocol.PropertyWriter
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  @type period :: %{
          kind: :date | :date_range | :week_n_day | :calendar_reference | :pattern,
          start_date: Date.t() | nil,
          end_date: Date.t() | nil,
          week_n_day: WeekNDay.t() | nil,
          calendar_id: ObjectIdentifier.t() | nil,
          source: term()
        }

  @type event :: %{
          id: String.t(),
          priority: integer(),
          order: non_neg_integer(),
          entries: [WeeklyScheduleEditor.entry()],
          period: period()
        }

  @type draft :: %{events: [event()]}

  @spec from_bacnet(term(), WeeklyScheduleEditor.value_kind()) ::
          {:ok, draft()} | {:error, :unsupported_exception_schedule}
  def from_bacnet(value, value_kind) do
    case coerce_events(value) do
      {:ok, events} ->
        draft = %{
          events:
            events
            |> Enum.with_index()
            |> Enum.map(fn {event, index} -> event_to_draft(event, index, value_kind) end)
        }

        {:ok, draft}

      :error ->
        {:error, :unsupported_exception_schedule}
    end
  end

  @spec to_bacnet(draft(), WeeklyScheduleEditor.value_kind()) ::
          {:ok, BACnetArray.t(SpecialEvent.t())} | {:error, term()}
  def to_bacnet(%{events: events}, value_kind) when is_list(events) do
    events
    |> Enum.reduce_while({:ok, []}, fn event, {:ok, acc} ->
      case event_to_bacnet(event, value_kind) do
        {:ok, special} -> {:cont, {:ok, [special | acc]}}
        {:error, _reason} = err -> {:halt, err}
      end
    end)
    |> case do
      {:ok, reversed} ->
        specials = Enum.reverse(reversed)
        {:ok, BACnetArray.from_list(specials)}

      {:error, _reason} = err ->
        err
    end
  end

  def to_bacnet(_draft, _value_kind), do: {:error, :unsupported_exception_schedule}

  @spec empty_draft() :: draft()
  def empty_draft(), do: %{events: []}

  @spec changed?(draft(), term(), WeeklyScheduleEditor.value_kind()) :: boolean()
  def changed?(draft, original, value_kind) do
    case to_bacnet(draft, value_kind) do
      {:ok, encoded} ->
        not PropertyWriter.values_match?(
          encoded,
          normalize_original(original),
          :exception_schedule
        )

      {:error, _reason} ->
        true
    end
  end

  @spec matches?(event(), Date.t(), map()) :: boolean()
  def matches?(%{period: period}, %Date{} = date, calendars) when is_map(calendars) do
    period_matches?(period, date, calendars)
  end

  def matches?(_event, _date, _calendars), do: false

  @spec matching_events(draft(), Date.t(), map()) :: [event()]
  def matching_events(%{events: events}, %Date{} = date, calendars) when is_list(events) do
    Enum.filter(events, &matches?(&1, date, calendars))
  end

  def matching_events(_draft, _date, _calendars), do: []

  @spec winning_event(draft(), Date.t(), map()) :: event() | nil
  def winning_event(draft, %Date{} = date, calendars) do
    draft
    |> matching_events(date, calendars)
    |> Enum.sort_by(fn event -> {event.priority, event.order} end)
    |> List.first()
  end

  @spec period_editable?(period()) :: boolean()
  def period_editable?(%{kind: kind}) when kind in [:date, :date_range], do: true
  def period_editable?(_period), do: false

  @spec date_period(Date.t(), Date.t()) :: period()
  def date_period(%Date{} = start_date, %Date{} = start_date) do
    base_period(:date, start_date, start_date)
  end

  def date_period(%Date{} = start_date, %Date{} = end_date) do
    base_period(:date_range, start_date, end_date)
  end

  @spec new_event(1..16, period(), [WeeklyScheduleEditor.entry()]) :: event()
  def new_event(priority, period, entries) when priority in 1..16 and is_list(entries) do
    %{
      id: "exn#{System.unique_integer([:positive])}",
      priority: priority,
      order: 0,
      entries: entries,
      period: period
    }
  end

  @spec append_event(draft(), event()) :: draft()
  def append_event(%{events: events} = draft, event) do
    order =
      events
      |> Enum.map(& &1.order)
      |> Enum.max(fn -> -1 end)
      |> Kernel.+(1)

    # credo:disable-for-next-line Credo.Check.Refactor.AppendSingleItem
    %{draft | events: events ++ [%{event | order: order}]}
  end

  @spec replace_event(draft(), event()) :: draft()
  def replace_event(%{events: events} = draft, %{id: id} = event) do
    %{
      draft
      | events:
          Enum.map(events, fn existing ->
            if existing.id == id, do: event, else: existing
          end)
    }
  end

  @spec delete_event(draft(), String.t()) :: draft()
  def delete_event(%{events: events} = draft, event_id) do
    %{draft | events: Enum.reject(events, &(&1.id == event_id))}
  end

  @spec find_event(draft(), String.t()) :: event() | nil
  def find_event(%{events: events}, event_id) when is_list(events) do
    Enum.find(events, &(&1.id == event_id))
  end

  def find_event(_draft, _event_id), do: nil

  defp event_to_draft(%SpecialEvent{} = event, index, value_kind) do
    entries =
      event.list
      |> List.wrap()
      |> WeeklyScheduleEditor.entries_from_time_values("ex#{index}")
      |> align_entries(value_kind)

    %{
      id: "ex#{index}",
      priority: event.priority,
      order: index,
      entries: entries,
      period: period_from_bacnet(event.period)
    }
  end

  defp align_entries(entries, value_kind) do
    day = %{index: 1, weekday: :monday, label: "Montag", entries: entries}

    %{days: [%{entries: aligned}]} =
      WeeklyScheduleEditor.align_entry_value_kinds(%{days: [day]}, value_kind)

    aligned
  end

  defp event_to_bacnet(event, value_kind) do
    with {:ok, period} <- period_to_bacnet(event.period),
         {:ok, list} <- WeeklyScheduleEditor.time_values_from_entries(event.entries, value_kind),
         {:ok, priority} <- encode_priority(event.priority) do
      {:ok, %SpecialEvent{period: period, list: list, priority: priority}}
    end
  end

  defp encode_priority(priority) when priority in 1..16, do: {:ok, priority}
  defp encode_priority(_priority), do: {:error, :invalid_priority}

  defp period_from_bacnet(%CalendarEntry{type: :date, date: %BACnetDate{} = date} = entry) do
    case specific_date(date) do
      {:ok, elixir_date} -> base_period(:date, elixir_date, elixir_date, entry)
      :error -> pattern_period(entry)
    end
  end

  defp period_from_bacnet(
         %CalendarEntry{type: :date_range, date_range: %DateRange{} = range} = entry
       ) do
    with {:ok, start_date} <- specific_date(range.start_date),
         {:ok, end_date} <- specific_date(range.end_date) do
      base_period(:date_range, start_date, end_date, entry)
    else
      _error -> pattern_period(entry)
    end
  end

  defp period_from_bacnet(
         %CalendarEntry{type: :week_n_day, week_n_day: %WeekNDay{} = week} = entry
       ) do
    %{
      kind: :week_n_day,
      start_date: nil,
      end_date: nil,
      week_n_day: week,
      calendar_id: nil,
      source: entry
    }
  end

  defp period_from_bacnet(%ObjectIdentifier{} = oid) do
    %{
      kind: :calendar_reference,
      start_date: nil,
      end_date: nil,
      week_n_day: nil,
      calendar_id: oid,
      source: oid
    }
  end

  defp period_from_bacnet(other), do: pattern_period(other)

  defp specific_date(%BACnetDate{} = date) do
    if BACnetDate.fully_specific?(date) do
      BACnetDate.to_date(date)
    else
      :error
    end
  end

  defp specific_date(_date), do: :error

  defp base_period(kind, start_date, end_date, source \\ nil) do
    %{
      kind: kind,
      start_date: start_date,
      end_date: end_date,
      week_n_day: nil,
      calendar_id: nil,
      source: source
    }
  end

  defp pattern_period(source) do
    %{
      kind: :pattern,
      start_date: nil,
      end_date: nil,
      week_n_day: nil,
      calendar_id: nil,
      source: source
    }
  end

  defp period_to_bacnet(%{kind: :date, start_date: %Date{} = date}) do
    {:ok, calendar_date(date)}
  end

  defp period_to_bacnet(%{
         kind: :date_range,
         start_date: %Date{} = start_date,
         end_date: %Date{} = end_date
       }) do
    {:ok,
     %CalendarEntry{
       type: :date_range,
       date: nil,
       date_range: %DateRange{
         start_date: BACnetDate.from_date(start_date),
         end_date: BACnetDate.from_date(end_date)
       },
       week_n_day: nil
     }}
  end

  defp period_to_bacnet(%{kind: :week_n_day, source: %CalendarEntry{} = source}),
    do: {:ok, source}

  defp period_to_bacnet(%{kind: :calendar_reference, source: %ObjectIdentifier{} = source}),
    do: {:ok, source}

  defp period_to_bacnet(%{kind: :pattern, source: source})
       when not is_nil(source),
       do: {:ok, source}

  defp period_to_bacnet(_period), do: {:error, :invalid_exception_period}

  defp calendar_date(%Date{} = date) do
    %CalendarEntry{
      type: :date,
      date: BACnetDate.from_date(date),
      date_range: nil,
      week_n_day: nil
    }
  end

  defp period_matches?(%{kind: :date, start_date: %Date{} = date}, %Date{} = day, _calendars) do
    Date.compare(date, day) == :eq
  end

  defp period_matches?(
         %{kind: :date_range, start_date: %Date{} = start_date, end_date: %Date{} = end_date},
         %Date{} = day,
         _calendars
       ) do
    Date.compare(day, start_date) != :lt and Date.compare(day, end_date) != :gt
  end

  defp period_matches?(
         %{kind: :week_n_day, week_n_day: %WeekNDay{} = week},
         %Date{} = day,
         _calendars
       ) do
    week_n_day_matches?(week, day)
  end

  defp period_matches?(
         %{kind: :calendar_reference, calendar_id: %ObjectIdentifier{} = oid},
         day,
         calendars
       ) do
    calendars
    |> Map.get(oid, [])
    |> calendar_dates()
    |> Enum.any?(&entry_matches?(&1, day))
  end

  defp period_matches?(%{kind: :pattern, source: source}, %Date{} = day, _calendars) do
    entry_matches?(source, day)
  end

  defp period_matches?(_period, _day, _calendars), do: false

  defp calendar_dates(dates) when is_list(dates), do: dates
  defp calendar_dates(%{dates: dates}) when is_list(dates), do: dates
  defp calendar_dates(_other), do: []

  defp entry_matches?(%CalendarEntry{type: :date, date: %BACnetDate{} = date}, %Date{} = day) do
    date_pattern_matches?(date, day)
  end

  defp entry_matches?(
         %CalendarEntry{
           type: :date_range,
           date_range: %DateRange{start_date: start_date, end_date: end_date}
         },
         %Date{} = day
       ) do
    date_in_range?(day, start_date, end_date)
  end

  defp entry_matches?(
         %CalendarEntry{type: :week_n_day, week_n_day: %WeekNDay{} = week},
         %Date{} = day
       ) do
    week_n_day_matches?(week, day)
  end

  defp entry_matches?(_entry, _day), do: false

  defp date_pattern_matches?(%BACnetDate{} = pattern, %Date{} = day) do
    year_match?(pattern.year, day.year) and month_match?(pattern.month, day.month) and
      day_match?(pattern.day, day) and weekday_match?(pattern.weekday, day)
  end

  defp date_in_range?(%Date{} = day, %BACnetDate{} = start_date, %BACnetDate{} = end_date) do
    cond do
      BACnetDate.fully_specific?(start_date) and BACnetDate.fully_specific?(end_date) ->
        specific_range_matches?(day, start_date, end_date)

      not endpoint_constraints_match?(start_date, day) ->
        false

      not endpoint_constraints_match?(end_date, day) ->
        false

      true ->
        compare_pattern(day, start_date) != :lt and compare_pattern(day, end_date) != :gt
    end
  end

  defp date_in_range?(_day, _start_date, _end_date), do: false

  defp specific_range_matches?(day, start_date, end_date) do
    with {:ok, first} <- BACnetDate.to_date(start_date),
         {:ok, last} <- BACnetDate.to_date(end_date) do
      Date.compare(day, first) != :lt and Date.compare(day, last) != :gt
    else
      _error -> false
    end
  end

  defp week_n_day_matches?(%WeekNDay{} = week, %Date{} = day) do
    month_match?(week.month, day.month) and week_of_month_match?(week.week_of_month, day) and
      weekday_match?(week.weekday, day)
  end

  defp year_match?(:unspecified, _year), do: true
  defp year_match?(year, year) when is_integer(year), do: true
  defp year_match?(_pattern, _year), do: false

  defp month_match?(:unspecified, _month), do: true
  defp month_match?(:even, month), do: rem(month, 2) == 0
  defp month_match?(:odd, month), do: rem(month, 2) == 1
  defp month_match?(month, month) when is_integer(month), do: true
  defp month_match?(_pattern, _month), do: false

  defp day_match?(:unspecified, _day), do: true
  defp day_match?(:even, %Date{day: day}), do: rem(day, 2) == 0
  defp day_match?(:odd, %Date{day: day}), do: rem(day, 2) == 1
  defp day_match?(:last, %Date{} = date), do: date.day == Date.days_in_month(date)
  defp day_match?(day, %Date{day: day}) when is_integer(day), do: true
  defp day_match?(_pattern, _day), do: false

  defp weekday_match?(:unspecified, _day), do: true

  defp weekday_match?(weekday, %Date{} = day) when is_integer(weekday) do
    Date.day_of_week(day) == weekday
  end

  defp weekday_match?(_weekday, _day), do: false

  defp week_of_month_match?(:unspecified, _day), do: true

  defp week_of_month_match?(week, %Date{} = day) when week in 1..5 do
    last_day = min(week * 7, Date.days_in_month(day))
    day.day >= (week - 1) * 7 + 1 and day.day <= last_day
  end

  defp week_of_month_match?(6, %Date{} = day) do
    day.day > Date.days_in_month(day) - 7
  end

  defp week_of_month_match?(_week, _day), do: false

  defp endpoint_constraints_match?(%BACnetDate{} = pattern, %Date{} = day) do
    constrained_month?(pattern.month, day.month) and constrained_day?(pattern.day, day)
  end

  defp constrained_month?(month, _candidate) when is_integer(month) or month == :unspecified,
    do: true

  defp constrained_month?(:even, month), do: rem(month, 2) == 0
  defp constrained_month?(:odd, month), do: rem(month, 2) == 1
  defp constrained_month?(_month, _candidate), do: false

  defp constrained_day?(day, _date) when is_integer(day) or day == :unspecified, do: true
  defp constrained_day?(:even, %Date{day: day}), do: rem(day, 2) == 0
  defp constrained_day?(:odd, %Date{day: day}), do: rem(day, 2) == 1
  defp constrained_day?(:last, %Date{} = date), do: date.day == Date.days_in_month(date)
  defp constrained_day?(_day, _date), do: false

  defp compare_pattern(%Date{} = day, %BACnetDate{} = pattern) do
    cond do
      year_order(day.year, pattern.year) != :eq -> year_order(day.year, pattern.year)
      month_order(day.month, pattern.month) != :eq -> month_order(day.month, pattern.month)
      true -> day_order(day, pattern.day)
    end
  end

  defp year_order(_year, :unspecified), do: :eq

  defp year_order(year, pattern) when is_integer(pattern) and is_integer(year) do
    number_order(year, pattern)
  end

  defp year_order(_year, _pattern), do: :eq

  defp month_order(_month, :unspecified), do: :eq

  defp month_order(month, pattern) when is_integer(pattern) and is_integer(month) do
    number_order(month, pattern)
  end

  defp month_order(_month, _pattern), do: :eq

  defp day_order(_day, :unspecified), do: :eq
  defp day_order(_day, :even), do: :eq
  defp day_order(_day, :odd), do: :eq

  defp day_order(%Date{} = day, :last) do
    number_order(day.day, Date.days_in_month(day))
  end

  defp day_order(%Date{day: day}, pattern) when is_integer(pattern) do
    number_order(day, pattern)
  end

  defp day_order(_day, _pattern), do: :eq

  defp number_order(left, right) when left < right, do: :lt
  defp number_order(left, right) when left > right, do: :gt
  defp number_order(_left, _right), do: :eq

  defp normalize_original(nil), do: BACnetArray.from_list([])
  defp normalize_original(events) when is_list(events), do: BACnetArray.from_list(events)
  defp normalize_original(%BACnetArray{} = array), do: array
  defp normalize_original(other), do: other

  defp coerce_events(nil), do: {:ok, []}

  defp coerce_events(events) when is_list(events) do
    if Enum.all?(events, &match?(%SpecialEvent{}, &1)) do
      {:ok, events}
    else
      :error
    end
  end

  defp coerce_events(%BACnetArray{} = array) do
    array |> BACnetArray.to_list() |> coerce_events()
  end

  defp coerce_events(_value), do: :error
end
