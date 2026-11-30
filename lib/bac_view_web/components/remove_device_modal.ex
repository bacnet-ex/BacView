defmodule BacViewWeb.RemoveDeviceModal do
  @moduledoc false
  use BacViewWeb, :html
  use BacViewWeb.LocaleAttrs

  attr(:modal, :map, default: nil)

  def modal(assigns) do
    ~H"""
    <div :if={@modal} id="remove-device-modal" class="bac-modal-backdrop" phx-hook="FocusFirstInput">
      <button
        type="button"
        class="bac-modal-overlay"
        phx-click="close_remove_device_modal"
        aria-label={t(@locale, @locale_version, "Schliessen")}
      />
      <div
        class="bac-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="remove-device-title"
        aria-describedby="remove-device-message"
      >
        <div class="bac-modal-body space-y-4">
          <div class="flex items-start justify-between gap-3">
            <div class="min-w-0">
              <p class="text-xs bac-text-faint uppercase tracking-wide">
                {t(@locale, @locale_version, "Gerätedienste")}
              </p>
              <h2 id="remove-device-title" class="font-semibold text-base mt-0.5">
                {t(@locale, @locale_version, "Aus der Liste entfernen")}
              </h2>
              <p id="remove-device-subject" class="text-sm bac-text-muted mt-1">
                {subject_label(@modal, @locale, @locale_version)}
              </p>
            </div>
            <button
              type="button"
              id="remove-device-close"
              phx-click="close_remove_device_modal"
              class="bac-btn bac-btn-ghost bac-btn-icon shrink-0"
              aria-label={t(@locale, @locale_version, "Schliessen")}
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>

          <p id="remove-device-message" class="text-sm text-[var(--bac-text)]">
            {confirm_message(@modal, @locale, @locale_version)}
          </p>

          <div class="flex flex-wrap items-center justify-end gap-2 pt-2">
            <button
              type="button"
              id="remove-device-cancel"
              phx-click="close_remove_device_modal"
              data-autofocus
              class="bac-btn bac-btn-ghost bac-btn-sm"
            >
              {t(@locale, @locale_version, "Abbrechen")}
            </button>
            <button
              type="button"
              id="remove-device-confirm"
              phx-click="confirm_remove_devices"
              class="bac-btn bac-btn-danger bac-btn-sm"
            >
              {t(@locale, @locale_version, "Aus der Liste entfernen")}
            </button>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp subject_label(%{count: 1, label: label}, _locale, _version) when is_binary(label),
    do: label

  defp subject_label(%{count: 1, instance: instance}, locale, version) do
    t(locale, version, "Gerät %{id}", id: instance)
  end

  defp subject_label(%{count: count}, locale, version) do
    t(locale, version, "Für %{count} Geräte", count: count)
  end

  defp confirm_message(%{count: 1}, locale, version) do
    t(
      locale,
      version,
      "Dieses Gerät und die dazu gespeicherten Daten aus der Liste entfernen? Das Gerät im Netzwerk bleibt unverändert."
    )
  end

  defp confirm_message(_modal, locale, version) do
    t(
      locale,
      version,
      "Die ausgewählten Geräte und die dazu gespeicherten Daten aus der Liste entfernen? Die Geräte im Netzwerk bleiben unverändert."
    )
  end
end
