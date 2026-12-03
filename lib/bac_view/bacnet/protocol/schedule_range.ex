defmodule BacView.BACnet.Protocol.ScheduleRange do
  @moduledoc false

  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  @day_end 8_640_000

  @type entry :: WeeklyScheduleEditor.entry()

  @type block :: %{
          kind: :gap | :entry,
          entry_id: String.t() | nil,
          value: String.t(),
          value_kind: WeeklyScheduleEditor.value_kind() | nil,
          offset: non_neg_integer(),
          end_offset: pos_integer(),
          standard?: boolean()
        }

  @doc """
  Turns sorted time/value points into display blocks.

  The gap before the first point uses `default_value`. A point whose value
  equals `default_value` is a gap as well. Each other point runs until the
  next point or midnight.
  """
  @spec blocks([entry()], String.t()) :: [block()]
  def blocks(entries, default_value) when is_list(entries) and is_binary(default_value) do
    sorted = valid_entries(entries)

    gap =
      case sorted do
        [%{offset: offset} | _rest] when offset > 0 ->
          [gap_block(0, offset, default_value)]

        [] ->
          [gap_block(0, @day_end, default_value)]

        _sorted ->
          []
      end

    spans =
      sorted
      |> Enum.with_index()
      |> Enum.flat_map(fn {entry, index} ->
        end_offset = next_offset(sorted, index)

        cond do
          end_offset <= entry.offset ->
            []

          same_value?(entry.value, default_value) ->
            [gap_block(entry.offset, end_offset, default_value)]

          true ->
            [
              %{
                kind: :entry,
                entry_id: entry.id,
                value: entry.value,
                value_kind: entry.value_kind,
                offset: entry.offset,
                end_offset: end_offset,
                standard?: false
              }
            ]
        end
      end)

    gap ++ spans
  end

  @doc """
  Inserts a block from `start_offset` until `end_offset`.

  The point at the start takes `value` unless that value is already in effect.
  Unless a point already starts at the end, the value in effect just before
  the end is written there. Before the first point, that value is
  `default_value`. Pass `absent: value` when nothing is in effect before the
  first point, as on an exception schedule. The first stored point is then
  kept even when it equals `default_value` or is NULL.
  """
  @spec place([entry()], non_neg_integer(), pos_integer(), String.t(), term(), String.t()) ::
          {:ok, [entry()]} | {:error, term()}
  @spec place(
          [entry()],
          non_neg_integer(),
          pos_integer(),
          String.t(),
          term(),
          String.t(),
          keyword()
        ) ::
          {:ok, [entry()]} | {:error, term()}
  def place(entries, start_offset, end_offset, value, value_kind, default_value, opts \\ [])
      when is_list(entries) and is_binary(value) and is_binary(default_value) and is_list(opts) do
    with :ok <- validate_span(start_offset, end_offset) do
      mode = range_mode(default_value, opts)
      {valid, invalid} = split_entries(entries)
      resume = value_before(valid, start_offset, mode.absent, value_kind)
      covered = value_before(valid, end_offset, mode.absent, value_kind)

      kept =
        Enum.reject(valid, fn entry ->
          case time_offset(entry) do
            offset when is_integer(offset) ->
              offset >= start_offset and offset < end_offset

            _offset ->
              false
          end
        end)

      updated =
        if same_value?(value, resume.value) do
          kept
        else
          start_entry = new_entry(start_offset, value, value_kind)

          if end_offset < @day_end and not entry_at?(kept, end_offset) and
               not same_value?(covered.value, value) do
            boundary = new_entry(end_offset, covered.value, covered.value_kind)
            [start_entry, boundary | kept]
          else
            [start_entry | kept]
          end
        end

      {:ok, invalid ++ coalesce(updated, mode.baseline)}
    end
  end

  @doc """
  Removes one stored point. A following point that only restored the previous
  value is removed with it.
  """
  @spec delete([entry()], String.t(), String.t()) :: {:ok, [entry()]} | {:error, term()}
  @spec delete([entry()], String.t(), String.t(), keyword()) ::
          {:ok, [entry()]} | {:error, term()}
  def delete(entries, entry_id, default_value, opts \\ [])
      when is_list(entries) and is_binary(entry_id) and is_binary(default_value) and
             is_list(opts) do
    mode = range_mode(default_value, opts)
    {valid, invalid} = split_entries(entries)

    case Enum.find(valid, &(&1.id == entry_id)) do
      nil ->
        if Enum.any?(invalid, &(&1.id == entry_id)) do
          {:ok, Enum.reject(entries, &(&1.id == entry_id))}
        else
          {:error, :not_found}
        end

      entry ->
        offset = time_offset(entry)
        resume = value_before(valid, offset, mode.absent, entry.value_kind)

        rest =
          valid
          |> Enum.reject(&(&1.id == entry_id))
          |> drop_restoring_boundary(offset, resume.value)

        {:ok, invalid ++ coalesce(rest, mode.baseline)}
    end
  end

  @doc """
  Moves the start of one block. The previous value extends or yields so the
  block keeps its end.
  """
  @spec resize_start([entry()], String.t(), non_neg_integer(), String.t()) ::
          {:ok, [entry()]} | {:error, term()}
  @spec resize_start([entry()], String.t(), non_neg_integer(), String.t(), keyword()) ::
          {:ok, [entry()]} | {:error, term()}
  def resize_start(entries, entry_id, start_offset, default_value, opts \\ [])
      when is_list(entries) and is_binary(entry_id) and is_binary(default_value) and
             is_list(opts) do
    with {:ok, entry, current_start, end_offset} <- block_bounds(entries, entry_id),
         :ok <- validate_span(start_offset, end_offset) do
      if start_offset == current_start do
        {:ok, entries}
      else
        slide_start(entries, entry, start_offset, end_offset, range_mode(default_value, opts))
      end
    end
  end

  @doc """
  Moves the end of one block. The following value starts at the new end.
  Extending the block keeps the value that was already in effect there.
  """
  @spec resize_end([entry()], String.t(), pos_integer(), String.t()) ::
          {:ok, [entry()]} | {:error, term()}
  @spec resize_end([entry()], String.t(), pos_integer(), String.t(), keyword()) ::
          {:ok, [entry()]} | {:error, term()}
  def resize_end(entries, entry_id, end_offset, default_value, opts \\ [])
      when is_list(entries) and is_binary(entry_id) and is_binary(default_value) and
             is_list(opts) do
    with {:ok, entry, start_offset, current_end} <- block_bounds(entries, entry_id),
         :ok <- validate_span(start_offset, end_offset) do
      if end_offset == current_end do
        {:ok, entries}
      else
        slide_end(
          entries,
          entry,
          start_offset,
          current_end,
          end_offset,
          range_mode(default_value, opts)
        )
      end
    end
  end

  @doc """
  Lifts one block and places the same value on a new span.

  The time it leaves is filled by the value that preceded it. At the new
  end, the value already in effect there is restored.
  """
  @spec move([entry()], String.t(), non_neg_integer(), pos_integer(), String.t()) ::
          {:ok, [entry()]} | {:error, term()}
  @spec move([entry()], String.t(), non_neg_integer(), pos_integer(), String.t(), keyword()) ::
          {:ok, [entry()]} | {:error, term()}
  def move(entries, entry_id, start_offset, end_offset, default_value, opts \\ [])
      when is_list(entries) and is_binary(entry_id) and is_binary(default_value) and
             is_list(opts) do
    with {:ok, entry, current_start, current_end} <- block_bounds(entries, entry_id),
         :ok <- validate_span(start_offset, end_offset) do
      if start_offset == current_start and end_offset == current_end do
        {:ok, entries}
      else
        relocate(entries, entry, start_offset, end_offset, default_value, opts)
      end
    end
  end

  @doc """
  Returns the stored span of one point, including NULL and a value equal to
  the schedule default.
  """
  @spec entry_span([entry()], String.t()) ::
          {:ok, non_neg_integer(), pos_integer(), String.t()} | {:error, term()}
  def entry_span(entries, entry_id) when is_list(entries) and is_binary(entry_id) do
    case block_bounds(entries, entry_id) do
      {:ok, entry, start_offset, end_offset} ->
        {:ok, start_offset, end_offset, entry.value}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc false
  @spec same_value?(term(), term()) :: boolean()
  def same_value?(left, right) do
    left_text = normalize_value(left)
    right_text = normalize_value(right)
    left_text == right_text or decimal_equal?(left_text, right_text)
  end

  @doc false
  @spec new_id() :: String.t()
  def new_id(), do: "e#{System.unique_integer([:positive])}"

  defp gap_block(offset, end_offset, default_value) do
    %{
      kind: :gap,
      entry_id: nil,
      value: default_value,
      value_kind: nil,
      offset: offset,
      end_offset: end_offset,
      standard?: true
    }
  end

  defp next_offset(sorted, index) do
    case Enum.at(sorted, index + 1) do
      %{offset: next} -> next
      nil -> @day_end
    end
  end

  defp block_bounds(entries, entry_id) do
    sorted = valid_entries(entries)

    case Enum.find_index(sorted, &(&1.id == entry_id)) do
      nil ->
        {:error, :not_found}

      index ->
        entry = Enum.at(sorted, index)
        end_offset = next_offset(sorted, index)

        if end_offset > entry.offset do
          {:ok, entry, entry.offset, end_offset}
        else
          {:error, :invalid_span}
        end
    end
  end

  defp slide_start(entries, entry, new_start, end_offset, mode) do
    {valid, invalid} = split_entries(entries)
    sorted = sort_entries(valid)

    kept =
      Enum.reject(sorted, fn item ->
        item.id == entry.id or (item.offset >= new_start and item.offset < end_offset)
      end)

    previous = value_before(kept, new_start, mode.absent, entry.value_kind)

    updated =
      if same_value?(entry.value, previous.value) do
        kept
      else
        [retimed(entry, new_start) | kept]
      end

    {:ok, invalid ++ coalesce(updated, mode.baseline)}
  end

  defp slide_end(entries, entry, start_offset, current_end, new_end, mode) do
    {valid, invalid} = split_entries(entries)
    sorted = sort_entries(valid)
    boundary = end_boundary(sorted, entry, current_end, new_end, mode)

    kept =
      Enum.reject(sorted, fn item ->
        covered = item.offset > start_offset and item.offset < new_end
        slid = new_end < current_end and item.offset == current_end
        covered or slid
      end)

    updated =
      if new_end < @day_end and not entry_at?(kept, new_end) and
           not same_value?(boundary.value, entry.value) do
        [new_entry(new_end, boundary.value, boundary.value_kind) | kept]
      else
        kept
      end

    {:ok, invalid ++ coalesce(updated, mode.baseline)}
  end

  defp end_boundary(sorted, entry, current_end, new_end, mode) do
    if new_end < current_end do
      case Enum.find(sorted, &(&1.offset > entry.offset)) do
        nil -> value_before(sorted, entry.offset, mode.absent, entry.value_kind)
        next_entry -> %{value: next_entry.value, value_kind: next_entry.value_kind}
      end
    else
      value_before(sorted, new_end, mode.absent, entry.value_kind)
    end
  end

  defp relocate(entries, entry, start_offset, end_offset, default_value, opts) do
    with {:ok, cleared} <- delete(entries, entry.id, default_value, opts) do
      place(cleared, start_offset, end_offset, entry.value, entry.value_kind, default_value, opts)
    end
  end

  defp retimed(entry, offset) do
    entry
    |> Map.put(:time, WeeklyScheduleEditor.hundredths_to_time(offset))
    |> Map.put(:offset, offset)
  end

  defp validate_span(start_offset, end_offset)
       when is_integer(start_offset) and is_integer(end_offset) and start_offset >= 0 and
              start_offset < end_offset and end_offset <= @day_end,
       do: :ok

  defp validate_span(_start_offset, _end_offset), do: {:error, :invalid_span}

  defp split_entries(entries) do
    Enum.split_with(entries, fn entry ->
      case WeeklyScheduleEditor.time_to_hundredths(entry.time) do
        {:ok, offset} when offset < @day_end -> true
        _entry -> false
      end
    end)
  end

  defp valid_entries(entries) do
    {valid, _invalid} = split_entries(entries)
    sort_entries(valid)
  end

  defp sort_entries(entries) do
    entries
    |> Enum.map(fn entry ->
      {:ok, offset} = WeeklyScheduleEditor.time_to_hundredths(entry.time)
      Map.put(entry, :offset, offset)
    end)
    |> Enum.sort_by(& &1.offset)
    |> dedupe_offsets([])
    |> Enum.reverse()
  end

  defp dedupe_offsets([], acc), do: acc

  defp dedupe_offsets([entry | rest], []), do: dedupe_offsets(rest, [entry])

  defp dedupe_offsets([entry | rest], [previous | tail]) do
    if entry.offset == previous.offset do
      dedupe_offsets(rest, [entry | tail])
    else
      dedupe_offsets(rest, [entry, previous | tail])
    end
  end

  defp value_before(entries, offset, default_value, fallback_kind) do
    sorted = sort_entries(entries)

    previous =
      sorted
      |> Enum.filter(&(&1.offset < offset))
      |> List.last()

    case previous do
      nil -> %{value: default_value, value_kind: fallback_kind}
      entry -> %{value: entry.value, value_kind: entry.value_kind}
    end
  end

  defp entry_at?(entries, offset) do
    Enum.any?(entries, fn entry ->
      case Map.get(entry, :offset) do
        ^offset -> true
        _missing -> time_offset(entry) == offset
      end
    end)
  end

  defp time_offset(entry) do
    case WeeklyScheduleEditor.time_to_hundredths(entry.time) do
      {:ok, offset} -> offset
      _entry -> nil
    end
  end

  defp drop_restoring_boundary(entries, offset, resume_value) do
    sorted = sort_entries(entries)

    case Enum.find(sorted, &(&1.offset > offset)) do
      %{id: id, value: value} ->
        if same_value?(value, resume_value) do
          Enum.reject(entries, &(&1.id == id))
        else
          entries
        end

      nil ->
        entries
    end
  end

  defp coalesce(entries, baseline) do
    sorted = sort_entries(entries)

    {kept, _previous} =
      Enum.reduce(sorted, {[], baseline}, fn entry, {acc, previous} ->
        if drop_coalesced?(entry.value, previous) do
          {acc, previous}
        else
          {[strip_offset(entry) | acc], entry.value}
        end
      end)

    Enum.reverse(kept)
  end

  defp drop_coalesced?(_value, :none), do: false
  defp drop_coalesced?(value, previous), do: same_value?(value, previous)

  defp range_mode(default_value, opts) do
    case Keyword.get(opts, :absent) do
      absent when is_binary(absent) -> %{absent: absent, baseline: :none}
      _other -> %{absent: default_value, baseline: default_value}
    end
  end

  defp strip_offset(entry), do: Map.delete(entry, :offset)

  defp new_entry(offset, value, value_kind) do
    %{
      id: new_id(),
      time: WeeklyScheduleEditor.hundredths_to_time(offset),
      value: value,
      value_kind: value_kind,
      offset: offset
    }
  end

  defp normalize_value(value) do
    text = value |> to_string() |> String.trim()

    if text == "" or String.downcase(text) == "null" do
      "null"
    else
      text
    end
  end

  defp decimal_equal?(left, right) do
    (String.contains?(left, ".") or String.contains?(right, ".")) and
      numeric_text?(left) and numeric_text?(right) and float_text_equal?(left, right)
  end

  defp numeric_text?(text) do
    match?({_number, ""}, Float.parse(text))
  end

  defp float_text_equal?(left, right) do
    {left_number, ""} = Float.parse(left)
    {right_number, ""} = Float.parse(right)
    abs(left_number - right_number) < 1.0e-6
  end
end
