defmodule BacView.BACnet.Protocol.WeeklyScheduleEditorTest do
  use ExUnit.Case, async: true

  alias BACnet.Protocol.{
    BACnetArray,
    BACnetTime,
    DailySchedule,
    DeviceObjectPropertyRef,
    TimeValue
  }

  alias BACnet.Protocol.ApplicationTags.Encoding
  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.ObjectsUtility

  alias BacView.BACnet.Protocol.WeeklyScheduleEditor

  @schedule_object %{type: :schedule, instance: 1, name: "Schedule 1"}

  defp weekly_array(opts \\ []) do
    daily =
      Keyword.get(
        opts,
        :daily,
        %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 30, second: 0, hundredth: 0},
              value: {:real, 22.0}
            }
          ]
        }
      )

    BACnetArray.new(7, daily)
  end

  defp weekly_prop(array) do
    %{
      property: :weekly_schedule,
      property_name: "Weekly Schedule",
      value: array
    }
  end

  test "matches? for schedule weekly_schedule property" do
    assert WeeklyScheduleEditor.matches?(weekly_prop(weekly_array()), @schedule_object)
    refute WeeklyScheduleEditor.matches?(weekly_prop(weekly_array()), %{type: :analog_value})
    refute WeeklyScheduleEditor.matches?(%{property: :present_value, value: 1}, @schedule_object)
  end

  test "from_bacnet returns seven weekday drafts" do
    draft = WeeklyScheduleEditor.from_bacnet(weekly_array())

    assert length(draft.days) == 7

    assert Enum.map(draft.days, & &1.index) ==
             Enum.map(WeeklyScheduleEditor.weekdays(), & &1.index)

    assert hd(draft.days).label == "Montag"
    assert [entry] = hd(draft.days).entries
    assert entry.time == "08:30"
    assert String.starts_with?(entry.value, "22")
  end

  test "to_bacnet round-trips draft with fixed size seven" do
    array = weekly_array()
    draft = WeeklyScheduleEditor.from_bacnet(array)

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :real)
    assert BACnetArray.size(decoded) == 7
    assert {:ok, %DailySchedule{schedule: [%TimeValue{}]}} = BACnetArray.get_item(decoded, 1)
  end

  test "add and remove entries within a day" do
    draft = WeeklyScheduleEditor.from_bacnet(weekly_array())
    monday = hd(draft.days)
    monday = WeeklyScheduleEditor.add_entry(monday, :real)
    assert length(monday.entries) == 2

    [first | _] = monday.entries
    monday = WeeklyScheduleEditor.remove_entry(monday, first.id)
    assert length(monday.entries) == 1
  end

  test "apply_day_entries accepts flattened single-entry form params" do
    monday = hd(WeeklyScheduleEditor.from_bacnet(weekly_array()).days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"time" => "23:00", "id" => "1-0", "value" => "22"},
               :real
             )

    assert [entry] = updated.entries
    assert entry.time == "23:00"
    assert entry.value == "22"
  end

  test "apply_day_entries accepts list form params" do
    monday = hd(WeeklyScheduleEditor.from_bacnet(weekly_array()).days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               [%{"id" => "1-0", "time" => "23:00", "value" => "22"}],
               :real
             )

    assert [entry] = updated.entries
    assert entry.time == "23:00"
  end

  test "apply_day_entries accepts HH:MM:SS time values from time inputs" do
    monday = hd(WeeklyScheduleEditor.from_bacnet(weekly_array()).days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "23:00:00", "value" => "22"}},
               :real
             )

    assert [entry] = updated.entries
    assert entry.time == "23:00:00"
  end

  test "apply_day_entries accepts HH:MM:SS.hh hundredth precision" do
    monday = hd(WeeklyScheduleEditor.from_bacnet(weekly_array()).days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:15:30.45", "value" => "22"}},
               :real
             )

    assert [entry] = updated.entries
    assert entry.time == "08:15:30.45"
  end

  test "to_bacnet preserves seconds and hundredths in schedule entries" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "06:30:15.12", "value" => "21.5"}},
               :real
             )

    draft = %{draft | days: [updated | tl(draft.days)]}

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :real)

    assert {:ok,
            %DailySchedule{
              schedule: [
                %TimeValue{
                  time: %BACnetTime{hour: 6, minute: 30, second: 15, hundredth: 12},
                  value: %Encoding{type: :real}
                }
              ]
            }} = BACnetArray.get_item(decoded, 1)
  end

  test "from_bacnet formats seconds and hundredths for editing" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 9, minute: 5, second: 40, hundredth: 7},
              value: {:real, 1.0}
            }
          ]
        }
      )

    draft = WeeklyScheduleEditor.from_bacnet(array)
    [entry] = hd(draft.days).entries

    assert entry.time == "09:05:40.07"
  end

  test "to_bacnet sorts entries by full BACnet time precision" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{
                 "0" => %{"id" => "1-0", "time" => "08:00:01", "value" => "2"},
                 "1" => %{"id" => "1-1", "time" => "08:00:00.50", "value" => "1"}
               },
               :real
             )

    draft = %{draft | days: [updated | tl(draft.days)]}
    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :real)

    assert {:ok, %DailySchedule{schedule: schedule}} = BACnetArray.get_item(decoded, 1)

    assert Enum.map(schedule, fn %TimeValue{time: time, value: %Encoding{type: :real, value: v}} ->
             {time.second, time.hundredth, v}
           end) == [{0, 50, 1.0}, {1, 0, 2.0}]
  end

  test "rejects invalid time in day entries" do
    monday = hd(WeeklyScheduleEditor.from_bacnet(weekly_array()).days)

    assert {:error, :invalid_schedule_time} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "99:00", "value" => "1"}},
               :real
             )

    assert {:error, :invalid_schedule_time} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:00:60", "value" => "1"}},
               :real
             )

    assert {:error, :invalid_schedule_time} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:00:00.1234", "value" => "1"}},
               :real
             )
  end

  test "json round-trip preserves seven elements" do
    array = weekly_array()

    assert {:ok, json} = WeeklyScheduleEditor.encode_json(array)
    assert {:ok, decoded} = WeeklyScheduleEditor.decode_json(json, array)
    assert BACnetArray.size(decoded) == 7
  end

  test "json round-trip accepts an entry added on a day that was empty" do
    {:ok, value} = Encoding.create({:unsigned_integer, 2})

    wednesday = %DailySchedule{
      schedule: [
        %TimeValue{
          time: %BACnetTime{hour: 4, minute: 30, second: 0, hundredth: 0},
          value: value
        }
      ]
    }

    {:ok, array} =
      BACnetArray.set_item(BACnetArray.new(7, %DailySchedule{schedule: []}), 3, wednesday)

    draft = WeeklyScheduleEditor.from_bacnet(array)
    thursday = Enum.at(draft.days, 3)
    thursday = WeeklyScheduleEditor.add_entry(thursday, :unsigned_integer)
    days = List.replace_at(draft.days, 3, thursday)
    draft = %{draft | days: days}

    assert {:ok, encoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :unsigned_integer)
    assert {:ok, json} = WeeklyScheduleEditor.encode_json(encoded)
    assert {:ok, decoded} = WeeklyScheduleEditor.decode_json(json, array)

    assert {:ok, %DailySchedule{schedule: schedule}} = BACnetArray.get_item(decoded, 4)
    assert [%TimeValue{value: %Encoding{type: :unsigned_integer, value: 1}}] = schedule
  end

  test "json round-trip accepts real and null entries on an empty schedule" do
    array = BACnetArray.new(7, %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    monday = %{
      monday
      | entries: [
          %{id: "1-0", time: "08:00", value: "21.5", value_kind: :real},
          %{id: "1-1", time: "18:00", value: "null", value_kind: :real}
        ]
    }

    draft = %{draft | days: [monday | tl(draft.days)]}

    assert {:ok, encoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :real)
    assert {:ok, json} = WeeklyScheduleEditor.encode_json(encoded)
    assert {:ok, decoded} = WeeklyScheduleEditor.decode_json(json, array)

    assert {:ok, %DailySchedule{schedule: [morning, evening]}} = BACnetArray.get_item(decoded, 1)
    assert %TimeValue{value: %Encoding{type: :real, value: morning_value}} = morning
    assert morning_value == 21.5
    assert %TimeValue{value: %Encoding{type: :null, value: nil}} = evening
  end

  test "json rejects wrong element count for fixed weekly schedule" do
    array = weekly_array()

    json = """
    [
      {"schedule": []},
      {"schedule": []},
      {"schedule": []},
      {"schedule": []},
      {"schedule": []},
      {"schedule": []}
    ]
    """

    assert {:error, {:fixed_bacnet_array_size, 7, 6}} =
             WeeklyScheduleEditor.decode_json(json, array)
  end

  test "infer_value_kind uses analog references as real" do
    array = weekly_array(daily: %DailySchedule{schedule: []})

    properties = [
      %{
        property: :list_of_object_property_references,
        value:
          BACnetArray.from_list(
            [
              %DeviceObjectPropertyRef{
                object_identifier: %ObjectIdentifier{type: :analog_value, instance: 12},
                property_identifier: :present_value,
                property_array_index: nil,
                device_identifier: nil
              }
            ],
            false
          )
      },
      weekly_prop(array)
    ]

    assert :real = WeeklyScheduleEditor.infer_value_kind(properties, array)
  end

  test "infer_value_kind uses multi-state references as unsigned integer" do
    array = weekly_array(daily: %DailySchedule{schedule: []})

    properties = [
      %{
        property: :list_of_object_property_references,
        value:
          BACnetArray.from_list(
            [
              %DeviceObjectPropertyRef{
                object_identifier: %ObjectIdentifier{type: :multi_state_value, instance: 213},
                property_identifier: :present_value,
                property_array_index: nil,
                device_identifier: nil
              }
            ],
            false
          )
      },
      weekly_prop(array)
    ]

    assert :unsigned_integer = WeeklyScheduleEditor.infer_value_kind(properties, array)
  end

  test "schedule_target_object resolves first list_of_object_property_references target" do
    properties = [
      %{
        property: :list_of_object_property_references,
        value:
          BACnetArray.from_list(
            [
              %DeviceObjectPropertyRef{
                object_identifier: %ObjectIdentifier{type: :binary_value, instance: 7},
                property_identifier: :present_value,
                property_array_index: nil,
                device_identifier: nil
              }
            ],
            false
          )
      }
    ]

    device_objects = [
      %{type: :analog_value, instance: 1, name: "AV1"},
      %{type: :binary_value, instance: 7, name: "BV7", active_text: "On", inactive_text: "Off"}
    ]

    target = WeeklyScheduleEditor.schedule_target_object(properties, device_objects)
    assert target.instance == 7
    assert target.active_text == "On"
  end

  test "plain list of object property references resolves multistate state texts" do
    array = weekly_array(daily: %DailySchedule{schedule: []})

    reference = %DeviceObjectPropertyRef{
      object_identifier: %ObjectIdentifier{type: :multi_state_value, instance: 193},
      property_identifier: :present_value,
      property_array_index: nil,
      device_identifier: nil
    }

    properties = [
      %{property: :list_of_object_property_references, value: [reference]},
      %{
        property: :schedule_default,
        value: %Encoding{encoding: :primitive, extras: [], type: :real, value: 1.0}
      },
      weekly_prop(array)
    ]

    device_objects = [
      %{
        type: :multi_state_value,
        instance: 193,
        number_of_states: 2,
        state_text: ["Nacht", "Tag"]
      }
    ]

    assert :unsigned_integer = WeeklyScheduleEditor.infer_value_kind(properties, array)

    target = WeeklyScheduleEditor.schedule_target_object(properties, device_objects)

    assert WeeklyScheduleEditor.value_options(:unsigned_integer, target) == [
             %{value: "null", label: "NULL"},
             %{value: "1", label: "1 (Nacht)"},
             %{value: "2", label: "2 (Tag)"}
           ]
  end

  test "value_options for binary uses active/inactive text when present" do
    target = %{
      type: :binary_value,
      instance: 1,
      active_text: "Belegt",
      inactive_text: "Frei"
    }

    options =
      WeeklyScheduleEditor.value_options({:enumerated, :binary_present_value}, target)

    assert Enum.find(options, &(&1.value == "active")).label == "Belegt"
    assert Enum.find(options, &(&1.value == "inactive")).label == "Frei"
  end

  test "value_options for binary keeps default labels when texts missing" do
    target = %{type: :binary_value, instance: 1}

    with_target =
      WeeklyScheduleEditor.value_options({:enumerated, :binary_present_value}, target)

    without_target =
      WeeklyScheduleEditor.value_options({:enumerated, :binary_present_value}, nil)

    assert with_target == without_target
    assert Enum.map(with_target, & &1.value) == ["null", "active", "inactive"]
  end

  test "value_options for binary uses only the texts that are present" do
    target = %{type: :binary_output, instance: 2, active_text: "Läuft"}

    options =
      WeeklyScheduleEditor.value_options({:enumerated, :binary_present_value}, target)

    assert Enum.find(options, &(&1.value == "active")).label == "Läuft"
    assert Enum.find(options, &(&1.value == "inactive")).label == "inactive (0)"
  end

  test "value_options for multistate target is a state dropdown" do
    target = %{
      type: :multi_state_value,
      instance: 3,
      number_of_states: 3,
      state_text: ["Aus", "Bereit", "Störung"]
    }

    options = WeeklyScheduleEditor.value_options(:unsigned_integer, target)

    assert options == [
             %{value: "null", label: "NULL"},
             %{value: "1", label: "1 (Aus)"},
             %{value: "2", label: "2 (Bereit)"},
             %{value: "3", label: "3 (Störung)"}
           ]
  end

  test "value_options for unsigned without multistate target falls back to free input" do
    assert is_nil(WeeklyScheduleEditor.value_options(:unsigned_integer, nil))
    assert is_nil(WeeklyScheduleEditor.value_options(:unsigned_integer, %{type: :analog_value}))
    assert is_nil(WeeklyScheduleEditor.value_options(:real, nil))
  end

  test "infer_value_kind uses bitstring schedule_default with size" do
    bits = {true, false, true, false, false, false, false, false, false, false}
    array = weekly_array(daily: %DailySchedule{schedule: []})

    properties = [
      %{
        property: :schedule_default,
        value: %Encoding{encoding: :primitive, extras: [], type: :bitstring, value: bits}
      },
      weekly_prop(array)
    ]

    assert {:bitstring, 10} = WeeklyScheduleEditor.infer_value_kind(properties, array)
  end

  test "to_bacnet encodes bitstring values from 0/1 input" do
    bits = {true, false, true, false, false, false, false, false, false, false}
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:00", "value" => "1010000000"}},
               {:bitstring, 10}
             )

    draft = %{draft | days: [updated | tl(draft.days)]}

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, {:bitstring, 10})

    assert {:ok,
            %DailySchedule{
              schedule: [%TimeValue{value: %Encoding{type: :bitstring, value: ^bits}}]
            }} = BACnetArray.get_item(decoded, 1)
  end

  test "bitstring value rejects wrong length and character_string encoding path" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    monday = hd(WeeklyScheduleEditor.from_bacnet(array).days)

    assert {:error, {:bitstring_size_mismatch, 10, 2}} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:00", "value" => "10"}},
               {:bitstring, 10}
             )

    # Without bitstring kind, free text wrongly becomes character_string - the
    # regression this test guards against is fixed via infer_value_kind above.
    refute WeeklyScheduleEditor.infer_value_kind(
             [
               %{
                 property: :schedule_default,
                 value: %Encoding{
                   encoding: :primitive,
                   extras: [],
                   type: :bitstring,
                   value: {true, false, true, false, false, false, false, false, false, false}
                 }
               }
             ],
             array
           ) == :text
  end

  test "infer_value_kind covers remaining primitive ApplicationTags types" do
    array = weekly_array(daily: %DailySchedule{schedule: []})

    cases = [
      {:double, 1.25, :double},
      {:signed_integer, -7, :signed_integer},
      {:octet_string, <<1, 2, 3>>, :octet_string},
      {:date, BACnet.Protocol.BACnetDate.from_date(~D[2024-06-15]), :date},
      {:time, %BACnetTime{hour: 9, minute: 15, second: 0, hundredth: 0}, :time},
      {:object_identifier, %ObjectIdentifier{type: :analog_value, instance: 9},
       :object_identifier},
      {:character_string, "hello", :text}
    ]

    for {type, value, expected} <- cases do
      properties = [
        %{
          property: :schedule_default,
          value: %Encoding{encoding: :primitive, extras: [], type: type, value: value}
        }
      ]

      assert expected == WeeklyScheduleEditor.infer_value_kind(properties, array),
             "expected #{inspect(expected)} for #{type}"
    end
  end

  test "null schedule_default does not pin kind; falls through to weekly entries" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:signed_integer, -3}
            }
          ]
        }
      )

    properties = [
      %{
        property: :schedule_default,
        value: %Encoding{encoding: :primitive, extras: [], type: :null, value: nil}
      }
    ]

    assert :signed_integer = WeeklyScheduleEditor.infer_value_kind(properties, array)
  end

  test "null is accepted for every primitive value kind including referenced types" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    kinds = [
      :real,
      :double,
      :boolean,
      :unsigned_integer,
      :signed_integer,
      :text,
      :octet_string,
      :bitstring,
      {:bitstring, 8},
      {:enumerated, :binary_present_value},
      :date,
      :time,
      :object_identifier
    ]

    for kind <- kinds do
      assert {:ok, updated} =
               WeeklyScheduleEditor.apply_day_entries(
                 monday,
                 %{"0" => %{"id" => "1-0", "time" => "08:00", "value" => "null"}},
                 kind
               )

      draft = %{draft | days: [updated | tl(draft.days)]}
      assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, kind)

      assert {:ok,
              %DailySchedule{
                schedule: [%TimeValue{value: %Encoding{type: :null, value: nil}}]
              }} = BACnetArray.get_item(decoded, 1)
    end
  end

  test "encodes double, signed, octet_string, date, time, object_identifier" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    samples = [
      {:double, "1.5", :double, 1.5},
      {:signed_integer, "-12", :signed_integer, -12},
      {:octet_string, "01:02:FF", :octet_string, <<0x01, 0x02, 0xFF>>},
      {:date, "2024-06-15", :date, BACnet.Protocol.BACnetDate.from_date(~D[2024-06-15])},
      {:time, "09:30", :time, %BACnetTime{hour: 9, minute: 30, second: 0, hundredth: 0}},
      {:object_identifier, "analog_value:42", :object_identifier,
       %ObjectIdentifier{type: :analog_value, instance: 42}}
    ]

    for {kind, input, tag, expected} <- samples do
      assert {:ok, updated} =
               WeeklyScheduleEditor.apply_day_entries(
                 monday,
                 %{"0" => %{"id" => "1-0", "time" => "08:00", "value" => input}},
                 kind
               )

      draft = %{draft | days: [updated | tl(draft.days)]}
      assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, kind)

      assert {:ok,
              %DailySchedule{schedule: [%TimeValue{value: %Encoding{type: ^tag, value: value}}]}} =
               BACnetArray.get_item(decoded, 1)

      assert value == expected
    end
  end

  test "value_options include explicit NULL for dropdown kinds" do
    binary_opts =
      WeeklyScheduleEditor.value_options({:enumerated, :binary_present_value}, nil)

    assert hd(binary_opts).value == "null"
    assert hd(binary_opts).label == "NULL"

    bool_opts = WeeklyScheduleEditor.value_options(:boolean, nil)
    assert hd(bool_opts).value == "null"

    multi_opts =
      WeeklyScheduleEditor.value_options(:unsigned_integer, %{
        type: :multi_state_value,
        number_of_states: 2,
        state_text: ["A", "B"]
      })

    assert hd(multi_opts).value == "null"
  end

  test "to_bacnet encodes unsigned integer values for multi-state schedules" do
    array = weekly_array(daily: %DailySchedule{schedule: []})
    draft = WeeklyScheduleEditor.from_bacnet(array)
    monday = hd(draft.days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "08:00", "value" => "3"}},
               :unsigned_integer
             )

    draft = %{draft | days: [updated | tl(draft.days)]}

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :unsigned_integer)

    assert {:ok,
            %DailySchedule{
              schedule: [%TimeValue{value: %Encoding{type: :unsigned_integer, value: 3}}]
            }} =
             BACnetArray.get_item(decoded, 1)
  end

  test "align_entry_value_kinds remaps unsigned entries when references imply real" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: %Encoding{
                encoding: :primitive,
                extras: [],
                type: :unsigned_integer,
                value: 22
              }
            }
          ]
        }
      )

    draft =
      array
      |> WeeklyScheduleEditor.from_bacnet()
      |> WeeklyScheduleEditor.align_entry_value_kinds(:real)

    [entry] = hd(draft.days).entries
    assert entry.value_kind == :real

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :real)

    assert {:ok,
            %DailySchedule{
              schedule: [%TimeValue{value: %Encoding{type: :real, value: 22.0}}]
            }} =
             BACnetArray.get_item(decoded, 1)
  end

  test "align_entry_value_kinds remaps real entries when references imply unsigned integer" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: %Encoding{
                encoding: :primitive,
                extras: [],
                type: :real,
                value: 3.0
              }
            }
          ]
        }
      )

    draft =
      array
      |> WeeklyScheduleEditor.from_bacnet()
      |> WeeklyScheduleEditor.align_entry_value_kinds(:unsigned_integer)

    [entry] = hd(draft.days).entries
    assert entry.value_kind == :unsigned_integer

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, :unsigned_integer)

    assert {:ok,
            %DailySchedule{
              schedule: [%TimeValue{value: %Encoding{type: :unsigned_integer, value: 3}}]
            }} =
             BACnetArray.get_item(decoded, 1)
  end

  test "infer_value_kind prefers weekly schedule entry types over present_value" do
    enum_array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:enumerated, :active}
            }
          ]
        }
      )

    properties = [
      %{
        property: :present_value,
        value: %BACnet.Protocol.ApplicationTags.Encoding{
          type: :real,
          value: {:real, 1.0},
          encoding: :primitive,
          extras: []
        }
      },
      weekly_prop(enum_array)
    ]

    assert {:enumerated, :binary_present_value} =
             WeeklyScheduleEditor.infer_value_kind(properties, enum_array)
  end

  test "to_bacnet returns error for invalid values instead of raising" do
    array = weekly_array()
    draft = WeeklyScheduleEditor.from_bacnet(array)
    [monday | rest] = draft.days

    monday = %{
      monday
      | entries: [
          %{id: "1-0", time: "08:30", value: "not-a-number", value_kind: :real}
        ]
    }

    draft = %{draft | days: [monday | rest]}

    assert {:error, :invalid_schedule_value} =
             WeeklyScheduleEditor.to_bacnet(draft, array, :real)
  end

  test "to_bacnet round-trips schedules with null and real values" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:real, 22.0}
            },
            %TimeValue{
              time: %BACnetTime{hour: 18, minute: 0, second: 0, hundredth: 0},
              value: {:null, nil}
            }
          ]
        }
      )

    draft = WeeklyScheduleEditor.from_bacnet(array)
    value_kind = WeeklyScheduleEditor.infer_value_kind([], array)

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, value_kind)
    assert {:ok, json} = WeeklyScheduleEditor.encode_json(decoded)
    assert is_binary(json)

    assert {:ok, %DailySchedule{schedule: schedule}} = BACnetArray.get_item(decoded, 1)
    assert length(schedule) == 2

    assert Enum.any?(
             schedule,
             &match?(%TimeValue{value: %Encoding{type: :null, value: nil}}, &1)
           )
  end

  test "from_bacnet handles enumerated Encoding values without crashing" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: %Encoding{
                encoding: :primitive,
                extras: [],
                type: :enumerated,
                value: 0
              }
            }
          ]
        }
      )

    draft = WeeklyScheduleEditor.from_bacnet(array)
    [entry] = hd(draft.days).entries

    assert entry.time == "08:00"
    assert entry.value == "inactive"
    assert entry.value_kind == {:enumerated, :binary_present_value}
  end

  test "to_bacnet round-trips enumerated weekly schedule values" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:enumerated, :active}
            }
          ]
        }
      )

    draft = WeeklyScheduleEditor.from_bacnet(array)
    value_kind = WeeklyScheduleEditor.infer_value_kind([], array)

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, value_kind)

    assert {:ok, %DailySchedule{} = daily} = BACnetArray.get_item(decoded, 1)
    assert [%TimeValue{value: %Encoding{type: :enumerated, value: 1}}] = daily.schedule
    assert DailySchedule.valid?(daily)
  end

  test "to_bacnet encodes enumerated values as integer application tags" do
    draft = WeeklyScheduleEditor.from_bacnet(weekly_array(daily: %DailySchedule{schedule: []}))
    monday = hd(draft.days)

    assert {:ok, updated} =
             WeeklyScheduleEditor.apply_day_entries(
               monday,
               %{"0" => %{"id" => "1-0", "time" => "23:00", "value" => "inactive"}},
               {:enumerated, :binary_present_value}
             )

    draft = %{draft | days: [updated | tl(draft.days)]}
    array = weekly_array()

    assert {:ok, decoded} =
             WeeklyScheduleEditor.to_bacnet(draft, array, {:enumerated, :binary_present_value})

    assert {:ok,
            %DailySchedule{schedule: [%TimeValue{value: %Encoding{type: :enumerated, value: 0}}]}} =
             BACnetArray.get_item(decoded, 1)
  end

  test "validate_weekly_array rejects constructed schedule entry values" do
    invalid_daily = %DailySchedule{
      schedule: [
        %TimeValue{
          time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
          value: %Encoding{
            encoding: :constructed,
            extras: [tag_number: 0],
            type: nil,
            value: [real: 5.0]
          }
        }
      ]
    }

    array = BACnetArray.new(7, invalid_daily)

    assert {:error, :invalid_schedule_primitive_value} =
             WeeklyScheduleEditor.validate_weekly_array(array)
  end

  test "validate_weekly_array accepts legacy tuple and primitive encoding values" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:real, 22.0}
            },
            %TimeValue{
              time: %BACnetTime{hour: 18, minute: 0, second: 0, hundredth: 0},
              value: %Encoding{
                encoding: :primitive,
                extras: [],
                type: :enumerated,
                value: 1
              }
            }
          ]
        }
      )

    assert :ok = WeeklyScheduleEditor.validate_weekly_array(array)
  end

  test "cast_value_to_property accepts weekly schedule BACnetArray" do
    array =
      weekly_array(
        daily: %DailySchedule{
          schedule: [
            %TimeValue{
              time: %BACnetTime{hour: 8, minute: 0, second: 0, hundredth: 0},
              value: {:enumerated, :active}
            }
          ]
        }
      )

    draft = WeeklyScheduleEditor.from_bacnet(array)
    value_kind = WeeklyScheduleEditor.infer_value_kind([], array)

    assert {:ok, decoded} = WeeklyScheduleEditor.to_bacnet(draft, array, value_kind)

    assert {:ok, encodings} =
             ObjectsUtility.cast_value_to_property(
               %ObjectIdentifier{type: :schedule, instance: 1},
               :weekly_schedule,
               decoded
             )

    assert length(encodings) == 7
    assert Enum.all?(encodings, &match?(%Encoding{encoding: :constructed}, &1))
  end
end
