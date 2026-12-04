defmodule BacViewWeb.LocaleStoreTest do
  use ExUnit.Case, async: true

  alias BacViewWeb.LocaleStore

  test "the application process owns the locale table" do
    owner = :ets.info(:bacview_locale_store, :owner)

    assert is_pid(owner)
    assert owner == Process.whereis(LocaleStore)
    refute owner == self()
  end

  test "stores a locale for a transport pid" do
    transport = self()
    assert LocaleStore.get(transport) == nil

    :ok = LocaleStore.put(transport, "en")
    assert LocaleStore.get(transport) == "en"

    :ets.delete(:bacview_locale_store, transport)
  end

  test "keeps a locale after the writer exits" do
    parent = self()

    writer =
      spawn(fn ->
        :ok = LocaleStore.put(self(), "en")
        send(parent, {:writer, self()})

        receive do
          :stop -> :ok
        end
      end)

    assert_receive {:writer, ^writer}
    send(writer, :stop)
    ref = Process.monitor(writer)
    assert_receive {:DOWN, ^ref, :process, ^writer, _reason}

    assert LocaleStore.get(writer) == "en"
    assert :ets.info(:bacview_locale_store, :owner) == Process.whereis(LocaleStore)

    :ets.delete(:bacview_locale_store, writer)
  end

  test "concurrent readers and writers do not crash" do
    tasks =
      for _index <- 1..32 do
        Task.async(fn ->
          :ok = LocaleStore.put(self(), "de")
          locale = LocaleStore.get(self())
          :ets.delete(:bacview_locale_store, self())
          locale
        end)
      end

    assert Enum.all?(Task.await_many(tasks), &(&1 == "de"))
  end
end
