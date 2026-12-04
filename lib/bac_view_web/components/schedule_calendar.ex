defmodule BacViewWeb.ScheduleCalendar do
  @moduledoc false
  use BacViewWeb, :html
  use BacViewWeb.LocaleAttrs

  alias BACnet.Protocol.ObjectIdentifier
  alias BACnet.Protocol.WeekNDay

  alias BacView.BACnet.Protocol.ExceptionScheduleEditor
  alias BacView.BACnet.Protocol.ScheduleCalendar, as: CalendarModel
  alias BacView.BACnet.Protocol.ScheduleRange
  alias BacView.BACnet.Protocol.WeeklyScheduleEditor
  alias BacView.Timezone

  attr(:draft, :map, required: true)
  attr(:exception_draft, :map, required: true)
  attr(:exception_error, :atom, default: nil)
  attr(:exception_calendars, :map, default: %{})
  attr(:schedule_default, :string, required: true)
  attr(:value_kind, :any, required: true)
  attr(:value_options, :list, default: [])
  attr(:week_start, :any, required: true)
  attr(:menu, :map, default: nil)
  attr(:dialog, :map, default: nil)
  attr(:confirm, :map, default: nil)
  attr(:writing, :boolean, default: false)

  def calendar(assigns) do
    value_options = assigns.value_options || []

    week =
      CalendarModel.week_view(
        assigns.draft,
        assigns.exception_draft,
        assigns.week_start,
        assigns.schedule_default,
        assigns.exception_calendars || %{}
      )

    blocks =
      week.days
      |> Enum.flat_map(& &1.blocks)
      |> Enum.filter(&(&1.source == :weekly))

    assigns =
      assigns
      |> assign(:value_options, value_options)
      |> assign(:value_dropdown?, value_options != [])
      |> assign(:week, week)
      |> assign(:today, DateTime.to_date(Timezone.now()))
      |> assign(:value_tones, CalendarModel.value_tones(blocks))
      |> assign(:hours, Enum.to_list(0..23))

    ~H"""
    <div id="schedule-calendar" class="bac-cal">
      <div class="bac-cal-toolbar">
        <div class="flex items-center gap-1">
          <button
            type="button"
            id="schedule-calendar-prev"
            class="bac-btn bac-btn-ghost bac-btn-icon bac-btn-sm"
            phx-click="schedule_calendar_week"
            phx-value-shift="prev"
            aria-label={t(@locale, @locale_version, "Vorherige Woche")}
          >
            <.icon name="hero-chevron-left" class="size-4" />
          </button>
          <button
            type="button"
            id="schedule-calendar-today"
            class="bac-btn bac-btn-ghost bac-btn-sm"
            phx-click="schedule_calendar_week"
            phx-value-shift="today"
          >
            {t(@locale, @locale_version, "Heute")}
          </button>
          <button
            type="button"
            id="schedule-calendar-next"
            class="bac-btn bac-btn-ghost bac-btn-icon bac-btn-sm"
            phx-click="schedule_calendar_week"
            phx-value-shift="next"
            aria-label={t(@locale, @locale_version, "Nächste Woche")}
          >
            <.icon name="hero-chevron-right" class="size-4" />
          </button>
        </div>
        <p id="schedule-calendar-week-label" class="text-sm font-medium">
          {week_label(@week.week_start)}
        </p>
        <form id="schedule-calendar-week-form" phx-change="schedule_calendar_pick_week">
          <label class="sr-only" for="schedule-calendar-date">
            {t(@locale, @locale_version, "Woche")}
          </label>
          <input
            id="schedule-calendar-date"
            type="date"
            name="date"
            value={Date.to_iso8601(@week.week_start)}
            class="bac-input bac-input-sm"
          />
        </form>
      </div>

      <p :if={@exception_error} id="schedule-calendar-exception-note" class="text-xs bac-text-faint">
        {exception_note(@exception_error, @locale, @locale_version)}
      </p>
      <p class="text-xs bac-text-faint">
        {t(
          @locale,
          @locale_version,
          "Ziehe auf einer freien Fläche, um ein Zeitfenster anzulegen. Liegt eine Ausnahme auf dem Tag, landet das neue Fenster in der höchsten Ausnahme. Einträge lassen sich über Tage ziehen und an den Rändern anpassen; auf einem Ausnahmetag übernimmt die höchste Ausnahme den Eintrag. Strg-Ziehen kopiert einen Eintrag. Ein Rechtsklick legt eine Ausnahme an oder ergänzt eine bestehende."
        )}
      </p>

      <div id="schedule-calendar-grid" class="bac-cal-frame" phx-hook="ScheduleCalendar">
        <div class="bac-cal-head-row">
          <div class="bac-cal-corner"></div>
          <div
            :for={day <- @week.days}
            id={"schedule-cal-head-#{Date.to_iso8601(day.date)}"}
            data-cal-date={Date.to_iso8601(day.date)}
            class={["bac-cal-head", day.date == @today && "is-today"]}
          >
            <span>{short_weekday(day.weekday, @locale, @locale_version)}</span>
            <span class="bac-cal-head-day">{day.date.day}</span>
          </div>
        </div>
        <div id="schedule-calendar-scroll" class="bac-cal-scroll">
          <div class="bac-cal-table">
          <div class="bac-cal-exception-label">
            {t(@locale, @locale_version, "Ausnahme")}
          </div>
          <div
            :for={day <- @week.days}
            id={"schedule-cal-exception-#{Date.to_iso8601(day.date)}"}
            data-cal-date={Date.to_iso8601(day.date)}
            class={["bac-cal-exception", day.tone != nil && "tone-#{day.tone}"]}
          >
            <button
              :if={day.exception_id}
              type="button"
              id={"schedule-cal-exception-open-#{Date.to_iso8601(day.date)}"}
              class="bac-cal-exception-text bac-cal-exception-open"
              title={
                calendar_reference_tooltip(day, @exception_draft, @exception_calendars || %{})
              }
              phx-click="schedule_calendar_open_exception"
              phx-value-exception_id={day.exception_id}
            >
              <span class="bac-cal-exception-caption">
                {exception_caption(day, @exception_draft, @locale, @locale_version)}
              </span>
              <span
                :if={exception_priority(day, @exception_draft)}
                class="bac-cal-exception-priority"
              >
                {t(@locale, @locale_version, "P%{priority}",
                  priority: exception_priority(day, @exception_draft)
                )}
              </span>
            </button>
            <button
              :if={removable_exception?(day.exception_id, @exception_draft, @exception_error)}
              type="button"
              id={"schedule-cal-exception-delete-#{Date.to_iso8601(day.date)}"}
              class="bac-cal-exception-delete"
              phx-click="schedule_calendar_ask_delete_exception"
              phx-value-exception_id={day.exception_id}
              disabled={@writing}
              aria-label={t(@locale, @locale_version, "Ausnahme löschen")}
            >
              <.icon name="hero-x-mark" class="size-3" />
            </button>
          </div>

          <div class="bac-cal-gutter">
            <span
              :for={hour <- @hours}
              class="bac-cal-hour-label"
              style={"top: #{hour_percent(hour)}%"}
            >
              {hour_label(hour)}
            </span>
          </div>
          <div
            :for={day <- @week.days}
            id={"schedule-cal-day-#{Date.to_iso8601(day.date)}"}
            class="bac-cal-grid"
            data-cal-date={Date.to_iso8601(day.date)}
          >
            <div :for={hour <- @hours} class="bac-cal-hour-line" style={"top: #{hour_percent(hour)}%"}></div>
            <%= for block <- day.blocks do %>
              <div
                :if={block.kind == :gap}
                class={["bac-cal-gap", lane_class(block)]}
                style={block_style(block)}
              >
                <span>{block_label(block, @value_options, @locale, @locale_version)}</span>
              </div>
              <div
                :if={block.kind == :entry and block.preview?}
                id={block_dom_id(day, block)}
                class={["bac-cal-block", "is-preview", lane_class(block)]}
                data-tone={tone_for(block, @value_tones)}
                data-resizable="false"
                style={block_style(block)}
              >
                <span title={block_title(block, @value_options, @locale, @locale_version)}>
                  {block_label(block, @value_options, @locale, @locale_version)}
                </span>
              </div>
              <div
                :if={block.kind == :entry and not block.preview?}
                id={block_dom_id(day, block)}
                class={["bac-cal-block", lane_class(block), null_exception?(block) && "is-null"]}
                data-tone={tone_for(block, @value_tones)}
                data-start-hundredths={block.offset}
                data-end-hundredths={block.end_offset}
                data-entry-id={block.entry_id}
                data-source={source_attr(block)}
                data-exception-id={block.exception_id}
                data-weekday={day.weekday}
                data-resizable={to_string(block.resizable?)}
                style={block_style(block)}
              >
                <button
                  type="button"
                  class="bac-cal-block-open"
                  phx-click="schedule_calendar_edit"
                  phx-value-source={source_attr(block)}
                  phx-value-entry_id={block.entry_id}
                  phx-value-exception_id={block.exception_id}
                  phx-value-weekday={day.weekday}
                  title={block_title(block, @value_options, @locale, @locale_version)}
                >
                  <span>{block_label(block, @value_options, @locale, @locale_version)}</span>
                </button>
                <button
                  type="button"
                  id={"schedule-cal-block-delete-#{Date.to_iso8601(day.date)}-#{block.entry_id}-#{block.offset}"}
                  class="bac-cal-block-delete"
                  phx-click="schedule_calendar_ask_delete_entry"
                  phx-value-source={source_attr(block)}
                  phx-value-entry_id={block.entry_id}
                  phx-value-exception_id={block.exception_id}
                  phx-value-weekday={day.weekday}
                  disabled={@writing}
                  aria-label={t(@locale, @locale_version, "Zeitfenster löschen")}
                >
                  <.icon name="hero-trash" class="size-3" />
                </button>
              </div>
            <% end %>
          </div>
          </div>
        </div>
      </div>

      <div
        :if={@menu}
        id="schedule-calendar-menu"
        class="bac-cal-menu"
        style={menu_style(@menu)}
        phx-click-away="schedule_calendar_close_menu"
      >
        <p class="bac-cal-menu-title">{t(@locale, @locale_version, "Zeitplan erstellen")}</p>
        <button
          type="button"
          id="schedule-calendar-menu-weekly"
          class="bac-cal-menu-item"
          phx-click="schedule_calendar_new_weekly"
        >
          <.icon name="hero-arrow-path" class="size-4" />
          {t(@locale, @locale_version, "Wöchentlich wiederholen")}
        </button>
        <button
          :if={is_nil(@exception_error)}
          type="button"
          id="schedule-calendar-menu-exception"
          class="bac-cal-menu-item"
          phx-click="schedule_calendar_new_exception"
        >
          <.icon name="hero-calendar-days" class="size-4" />
          {t(@locale, @locale_version, "Neue Ausnahme für %{date}", date: menu_date(@menu))}
        </button>
        <button
          :for={event <- @menu.exceptions}
          :if={is_nil(@exception_error)}
          type="button"
          id={"schedule-calendar-menu-add-#{event.id}"}
          class="bac-cal-menu-item"
          phx-click="schedule_calendar_add_exception"
          phx-value-exception_id={event.id}
        >
          <.icon name="hero-plus" class="size-4" />
          {t(@locale, @locale_version, "Eintrag zur Ausnahme %{label} hinzufügen",
            label: period_label(event.period, @locale, @locale_version)
          )}
        </button>
      </div>

      <div :if={@dialog} id="schedule-calendar-dialog" class="bac-cal-dialog" role="dialog" aria-modal="true">
        <button
          type="button"
          class="bac-cal-dialog-backdrop"
          phx-click="schedule_calendar_close_dialog"
          aria-label={t(@locale, @locale_version, "Schliessen")}
        />
        <form id="schedule-calendar-dialog-form" class="bac-cal-dialog-card" phx-submit="schedule_calendar_save">
          <div class="flex items-start justify-between gap-3">
            <h3 class="font-semibold text-base">
              {dialog_title(@dialog.title, @locale, @locale_version)}
            </h3>
            <button
              type="button"
              class="bac-btn bac-btn-ghost bac-btn-icon bac-btn-sm"
              phx-click="schedule_calendar_close_dialog"
              aria-label={t(@locale, @locale_version, "Schliessen")}
            >
              <.icon name="hero-x-mark" class="size-4" />
            </button>
          </div>

          <%= cond do %>
            <% @dialog.kind == :weekly -> %>
              <div class="space-y-1">
                <label for="schedule-calendar-weekday" class="text-xs bac-text-faint">
                  {t(@locale, @locale_version, "Wochentag")}
                </label>
                <select
                  id="schedule-calendar-weekday"
                  name="weekday"
                  class="bac-input bac-input-sm w-full"
                >
                  <option
                    :for={day <- WeeklyScheduleEditor.weekdays()}
                    value={day.index}
                    selected={day.index == @dialog.weekday}
                  >
                    {t(@locale, @locale_version, day.label)}
                  </option>
                </select>
              </div>
              <div class="grid grid-cols-2 gap-2">
                <.time_field
                  id="schedule-calendar-start-time"
                  name="start_time"
                  label={t(@locale, @locale_version, "Startzeit")}
                  value={@dialog.start_time}
                />
                <.time_field
                  id="schedule-calendar-end-time"
                  name="end_time"
                  label={t(@locale, @locale_version, "Endzeit")}
                  value={@dialog.end_time}
                />
              </div>
              <.value_field
                dialog={@dialog}
                value_dropdown?={@value_dropdown?}
                value_options={@value_options}
                value_kind={@value_kind}
                locale={@locale}
                locale_version={@locale_version}
              />
            <% @dialog.title == :exception_create -> %>
              <section id="schedule-calendar-exception-fields" class="bac-cal-dialog-section">
                <h4>{t(@locale, @locale_version, "Ausnahme")}</h4>
                <.date_fields
                  start_date={@dialog.start_date}
                  end_date={@dialog.end_date}
                  locale={@locale}
                  locale_version={@locale_version}
                />
                <.priority_fields
                  priority={@dialog.priority}
                  locale={@locale}
                  locale_version={@locale_version}
                />
              </section>
              <.window_section
                dialog={@dialog}
                value_dropdown?={@value_dropdown?}
                value_options={@value_options}
                value_kind={@value_kind}
                locale={@locale}
                locale_version={@locale_version}
              />
            <% @dialog.title == :exception_edit -> %>
              <section id="schedule-calendar-exception-fields" class="bac-cal-dialog-section">
                <h4>{t(@locale, @locale_version, "Ausnahme")}</h4>
                <.period_summary
                  :if={not @dialog.period_editable?}
                  period={dialog_period(@dialog, @exception_draft)}
                  calendars={@exception_calendars || %{}}
                  locale={@locale}
                  locale_version={@locale_version}
                />
                <.date_fields
                  :if={@dialog.period_editable?}
                  start_date={@dialog.start_date}
                  end_date={@dialog.end_date}
                  locale={@locale}
                  locale_version={@locale_version}
                />
                <.priority_fields
                  priority={@dialog.priority}
                  locale={@locale}
                  locale_version={@locale_version}
                />
                <.delete_exception_button
                  :if={removable_exception?(@dialog.exception_id, @exception_draft, nil)}
                  exception_id={@dialog.exception_id}
                  writing={@writing}
                  locale={@locale}
                  locale_version={@locale_version}
                />
              </section>
            <% true -> %>
              <section
                id="schedule-calendar-exception-context"
                class="bac-cal-dialog-section bac-cal-dialog-context"
              >
                <div class="flex items-start justify-between gap-3">
                  <div class="min-w-0 space-y-0.5">
                    <.period_summary
                      period={dialog_period(@dialog, @exception_draft)}
                      calendars={@exception_calendars || %{}}
                      locale={@locale}
                      locale_version={@locale_version}
                    />
                    <p id="schedule-calendar-priority-text" class="text-sm font-medium">
                      {t(@locale, @locale_version, "Priorität %{priority}", priority: @dialog.priority)}
                    </p>
                    <p class="text-xs bac-text-faint">
                      {t(@locale, @locale_version, "1 ist die höchste Priorität.")}
                    </p>
                  </div>
                  <.delete_exception_button
                    :if={removable_exception?(@dialog.exception_id, @exception_draft, nil)}
                    exception_id={@dialog.exception_id}
                    writing={@writing}
                    locale={@locale}
                    locale_version={@locale_version}
                  />
                </div>
              </section>
              <.window_section
                dialog={@dialog}
                value_dropdown?={@value_dropdown?}
                value_options={@value_options}
                value_kind={@value_kind}
                locale={@locale}
                locale_version={@locale_version}
              />
          <% end %>

          <p :if={@dialog.error} id="schedule-calendar-dialog-error" class="text-sm text-error">
            {dialog_error(@dialog.error, @locale, @locale_version)}
          </p>

          <div class="flex flex-wrap items-center justify-between gap-2 pt-1">
            <div class="flex gap-2">
              <button
                :if={@dialog.title == :window_edit}
                type="button"
                id="schedule-calendar-delete"
                class="bac-btn bac-btn-ghost bac-btn-sm"
                phx-click="schedule_calendar_ask_delete_entry"
                phx-value-source="exception"
                phx-value-entry_id={@dialog.entry_id}
                phx-value-exception_id={@dialog.exception_id}
                phx-value-weekday={@dialog.weekday}
                disabled={@writing}
              >
                {t(@locale, @locale_version, "Löschen")}
              </button>
            </div>
            <div class="flex gap-2">
              <button
                type="button"
                class="bac-btn bac-btn-ghost bac-btn-sm"
                phx-click="schedule_calendar_close_dialog"
              >
                {t(@locale, @locale_version, "Abbrechen")}
              </button>
              <button
                type="submit"
                id="schedule-calendar-save"
                class="bac-btn bac-btn-primary bac-btn-sm"
                disabled={@writing}
              >
                {t(@locale, @locale_version, "OK")}
              </button>
            </div>
          </div>
        </form>
      </div>

      <.confirm_dialog
        :if={@confirm}
        confirm={@confirm}
        week={@week}
        exception_draft={@exception_draft}
        value_options={@value_options}
        writing={@writing}
        locale={@locale}
        locale_version={@locale_version}
      />
    </div>
    """
  end

  attr(:start_date, :string, required: true)
  attr(:end_date, :string, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp date_fields(assigns) do
    ~H"""
    <div class="grid grid-cols-2 gap-2">
      <div class="space-y-1">
        <label for="schedule-calendar-start-date" class="text-xs bac-text-faint">
          {t(@locale, @locale_version, "Startdatum")}
        </label>
        <input
          id="schedule-calendar-start-date"
          type="date"
          name="start_date"
          value={@start_date}
          class="bac-input bac-input-sm w-full"
          required
        />
      </div>
      <div class="space-y-1">
        <label for="schedule-calendar-end-date" class="text-xs bac-text-faint">
          {t(@locale, @locale_version, "Enddatum")}
        </label>
        <input
          id="schedule-calendar-end-date"
          type="date"
          name="end_date"
          value={@end_date}
          class="bac-input bac-input-sm w-full"
          required
        />
      </div>
    </div>
    """
  end

  attr(:priority, :integer, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp priority_fields(assigns) do
    ~H"""
    <div class="space-y-1">
      <label for="schedule-calendar-priority" class="text-xs bac-text-faint">
        {t(@locale, @locale_version, "Ausnahme Priorität")}
      </label>
      <select id="schedule-calendar-priority" name="priority" class="bac-input bac-input-sm w-full">
        <option :for={priority <- 1..16} value={priority} selected={priority == @priority}>
          {priority}
        </option>
      </select>
      <p id="schedule-calendar-priority-hint" class="text-xs bac-text-faint">
        {t(@locale, @locale_version, "1 ist die höchste Priorität.")}
      </p>
    </div>
    """
  end

  attr(:writing, :boolean, required: true)
  attr(:exception_id, :string, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp delete_exception_button(assigns) do
    ~H"""
    <button
      type="button"
      id="schedule-calendar-delete-exception"
      class="bac-btn bac-btn-ghost bac-btn-sm self-start"
      phx-click="schedule_calendar_ask_delete_exception"
      phx-value-exception_id={@exception_id}
      disabled={@writing}
    >
      {t(@locale, @locale_version, "Ausnahme löschen")}
    </button>
    """
  end

  attr(:confirm, :map, required: true)
  attr(:week, :map, required: true)
  attr(:exception_draft, :map, required: true)
  attr(:value_options, :list, required: true)
  attr(:writing, :boolean, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp confirm_dialog(assigns) do
    subject =
      confirm_subject(
        assigns.confirm,
        assigns.week,
        assigns.exception_draft,
        assigns.value_options,
        assigns.locale,
        assigns.locale_version
      )

    assigns = assign(assigns, :subject, subject)

    ~H"""
    <div
      id="schedule-calendar-confirm"
      class="bac-cal-dialog bac-cal-confirm"
      role="dialog"
      aria-modal="true"
      aria-labelledby="schedule-calendar-confirm-title"
    >
      <button
        type="button"
        class="bac-cal-dialog-backdrop"
        phx-click="schedule_calendar_close_confirm"
        aria-label={t(@locale, @locale_version, "Schliessen")}
      />
      <div class="bac-cal-dialog-card">
        <h3 id="schedule-calendar-confirm-title" class="font-semibold text-base">
          {confirm_title(@confirm, @locale, @locale_version)}
        </h3>
        <p :if={@subject} id="schedule-calendar-confirm-subject" class="text-sm bac-text-muted">
          {@subject}
        </p>
        <p id="schedule-calendar-confirm-message" class="text-sm">
          {confirm_message(@confirm, @locale, @locale_version)}
        </p>
        <div class="flex flex-wrap items-center justify-end gap-2 pt-1">
          <button
            type="button"
            id="schedule-calendar-confirm-cancel"
            class="bac-btn bac-btn-ghost bac-btn-sm"
            phx-click="schedule_calendar_close_confirm"
          >
            {t(@locale, @locale_version, "Abbrechen")}
          </button>
          <button
            type="button"
            id="schedule-calendar-confirm-delete"
            class="bac-btn bac-btn-danger bac-btn-sm"
            phx-click="schedule_calendar_confirm_delete"
            disabled={@writing}
          >
            {t(@locale, @locale_version, "Löschen")}
          </button>
        </div>
      </div>
    </div>
    """
  end

  attr(:dialog, :map, required: true)
  attr(:value_dropdown?, :boolean, required: true)
  attr(:value_options, :list, required: true)
  attr(:value_kind, :any, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp window_section(assigns) do
    ~H"""
    <section id="schedule-calendar-window-fields" class="bac-cal-dialog-section">
      <h4>{t(@locale, @locale_version, "Zeitfenster")}</h4>
      <div class="grid grid-cols-2 gap-2">
        <.time_field
          id="schedule-calendar-start-time"
          name="start_time"
          label={t(@locale, @locale_version, "Startzeit")}
          value={@dialog.start_time}
        />
        <.time_field
          id="schedule-calendar-end-time"
          name="end_time"
          label={t(@locale, @locale_version, "Endzeit")}
          value={@dialog.end_time}
        />
      </div>
      <.value_field
        dialog={@dialog}
        value_dropdown?={@value_dropdown?}
        value_options={@value_options}
        value_kind={@value_kind}
        locale={@locale}
        locale_version={@locale_version}
      />
    </section>
    """
  end

  attr(:dialog, :map, required: true)
  attr(:value_dropdown?, :boolean, required: true)
  attr(:value_options, :list, required: true)
  attr(:value_kind, :any, required: true)
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp value_field(assigns) do
    ~H"""
    <div class="space-y-1">
      <label for="schedule-calendar-value" class="text-xs bac-text-faint">
        {t(@locale, @locale_version, "Wert")}
      </label>
      <select
        :if={@value_dropdown?}
        id="schedule-calendar-value"
        name="value"
        class="bac-input bac-input-sm w-full"
      >
        <option
          :for={opt <- @value_options}
          value={opt.value}
          selected={value_selected?(@dialog.value, opt.value)}
        >
          {opt.label}
        </option>
      </select>
      <input
        :if={!@value_dropdown?}
        id="schedule-calendar-value"
        name="value"
        type={if(number_kind?(@value_kind), do: "number", else: "text")}
        step={value_step(@value_kind)}
        min={if(@value_kind == :unsigned_integer, do: "0", else: nil)}
        value={@dialog.value}
        class="bac-input bac-input-sm bac-mono w-full"
      />
    </div>
    """
  end

  attr(:id, :string, required: true)
  attr(:name, :string, required: true)
  attr(:label, :string, required: true)
  attr(:value, :string, required: true)

  defp time_field(assigns) do
    ~H"""
    <div class="space-y-1">
      <label for={@id} class="text-xs bac-text-faint">{@label}</label>
      <input
        id={@id}
        name={@name}
        type="text"
        inputmode="numeric"
        value={@value}
        placeholder="HH:MM"
        class="bac-input bac-input-sm bac-mono w-full"
        required
      />
    </div>
    """
  end

  defp week_label(%Date{} = week_start) do
    week_end = Date.add(week_start, 6)
    "#{format_date(week_start)} – #{format_date(week_end)}"
  end

  defp format_date(%Date{} = date), do: Calendar.strftime(date, "%d.%m.%Y")

  defp menu_date(%{date: date}) do
    case Date.from_iso8601(date) do
      {:ok, parsed} -> format_date(parsed)
      _date -> date
    end
  end

  defp menu_style(%{x: x, y: y}), do: "left: #{x}px; top: #{y}px"

  defp hour_percent(hour), do: hour / 24 * 100

  defp hour_label(hour) do
    label = hour |> Integer.to_string() |> String.pad_leading(2, "0")
    label <> ":00"
  end

  defp block_style(block) do
    day_end = WeeklyScheduleEditor.day_end_hundredths()
    top = block.offset / day_end * 100
    height = (block.end_offset - block.offset) / day_end * 100
    "top: #{percent(top)}%; height: #{percent(height)}%"
  end

  defp percent(number) do
    :erlang.float_to_binary(number * 1.0, decimals: 4)
  end

  defp block_dom_id(day, block) do
    owner = block.exception_id || "weekly"
    "schedule-cal-block-#{Date.to_iso8601(day.date)}-#{owner}-#{block.entry_id}-#{block.offset}"
  end

  defp lane_class(%{lane: :weekly}), do: "bac-cal-lane-weekly"
  defp lane_class(%{lane: :exception}), do: "bac-cal-lane-exception"
  defp lane_class(_block), do: "bac-cal-lane-full"

  defp null_exception?(%{source: :exception, value: value}) do
    WeeklyScheduleEditor.null_input?(value)
  end

  defp null_exception?(_block), do: false

  defp source_attr(%{source: :exception}), do: "exception"
  defp source_attr(_block), do: "weekly"

  defp tone_for(%{source: :exception, tone: tone}, _value_tones) when is_integer(tone), do: tone

  defp tone_for(block, value_tones) do
    Map.get(value_tones, block.value, 0)
  end

  defp block_label(block, options, locale, version) do
    text = value_text(block.value, options)

    if block.standard? do
      "#{text} (#{t(locale, version, "Standard")})"
    else
      text
    end
  end

  defp block_title(block, options, locale, version) do
    start_label = WeeklyScheduleEditor.hundredths_to_time(block.offset)
    end_label = WeeklyScheduleEditor.hundredths_to_time(block.end_offset)
    title = "#{start_label}–#{end_label} #{block_label(block, options, locale, version)}"

    if block.preview? do
      title <> "\n" <> t(locale, version, "Aus dem Wochenplan")
    else
      title
    end
  end

  defp value_text(value, options) do
    option = Enum.find(options, &ScheduleRange.same_value?(&1.value, value))

    cond do
      WeeklyScheduleEditor.null_input?(value) ->
        "NULL"

      match?(%{label: label} when label not in [nil, ""], option) ->
        option.label

      true ->
        "(#{value})"
    end
  end

  defp removable_exception?(id, draft, nil) when is_binary(id) and id != "" do
    not match?(
      %{period: %{kind: :calendar_reference}},
      ExceptionScheduleEditor.find_event(draft, id)
    )
  end

  defp removable_exception?(_id, _draft, _error), do: false

  defp exception_priority(day, draft) do
    case ExceptionScheduleEditor.find_event(draft, day.exception_id) do
      %{priority: priority} when priority in 1..16 -> priority
      _event -> nil
    end
  end

  defp exception_caption(day, draft, locale, version) do
    case ExceptionScheduleEditor.find_event(draft, day.exception_id) do
      nil -> ""
      event -> period_label(event.period, locale, version)
    end
  end

  defp dialog_period(dialog, draft) do
    case ExceptionScheduleEditor.find_event(draft, dialog.exception_id) do
      nil -> %{kind: :pattern}
      event -> event.period
    end
  end

  defp period_label(%{kind: :date, start_date: %Date{} = date}, locale, version) do
    "#{format_date(date)} #{t(locale, version, weekday_msgid(Date.day_of_week(date)))}"
  end

  defp period_label(
         %{kind: :date_range, start_date: %Date{} = start_date, end_date: %Date{} = end_date},
         _locale,
         _version
       ) do
    "#{format_date(start_date)} – #{format_date(end_date)}"
  end

  defp period_label(%{kind: :week_n_day, week_n_day: %WeekNDay{} = week}, locale, version) do
    week_n_day_label(week, locale, version)
  end

  defp period_label(
         %{kind: :calendar_reference, calendar_id: %ObjectIdentifier{} = oid},
         locale,
         version
       ) do
    t(locale, version, "Kalender %{id}", id: oid.instance)
  end

  defp period_label(_period, locale, version), do: t(locale, version, "Datumsmuster")

  attr(:period, :map, required: true)
  attr(:calendars, :map, default: %{})
  attr(:locale, :string, required: true)
  attr(:locale_version, :integer, required: true)

  defp period_summary(assigns) do
    meta = calendar_meta(assigns.period, assigns.calendars)
    assigns = assign(assigns, :meta, meta)

    ~H"""
    <div class="space-y-0.5">
      <p id="schedule-calendar-period" class="text-sm">
        {period_label(@period, @locale, @locale_version)}
      </p>
      <div
        :if={@meta && (@meta.name || @meta.description)}
        id="schedule-calendar-calendar-meta"
        class="space-y-0.5"
      >
        <p :if={@meta.name} id="schedule-calendar-calendar-name" class="text-sm">
          {@meta.name}
        </p>
        <p
          :if={@meta.description}
          id="schedule-calendar-calendar-description"
          class="text-xs bac-text-faint"
        >
          {@meta.description}
        </p>
      </div>
    </div>
    """
  end

  defp calendar_reference_tooltip(day, draft, calendars) do
    case ExceptionScheduleEditor.find_event(draft, day.exception_id) do
      %{period: period} -> reference_tooltip(calendar_meta(period, calendars))
      _event -> nil
    end
  end

  defp reference_tooltip(%{name: name, description: description})
       when is_binary(name) and is_binary(description) do
    name <> "\n" <> description
  end

  defp reference_tooltip(%{name: name}) when is_binary(name), do: name
  defp reference_tooltip(%{description: description}) when is_binary(description), do: description
  defp reference_tooltip(_meta), do: nil

  defp calendar_meta(
         %{kind: :calendar_reference, calendar_id: %ObjectIdentifier{} = oid},
         calendars
       )
       when is_map(calendars) do
    case Map.get(calendars, oid) do
      %{name: name, description: description} ->
        %{name: present_text(name), description: present_text(description)}

      _record ->
        nil
    end
  end

  defp calendar_meta(_period, _calendars), do: nil

  defp present_text(value) when is_binary(value) do
    trimmed = String.trim(value)
    if trimmed == "", do: nil, else: trimmed
  end

  defp present_text(_value), do: nil

  defp week_n_day_label(%WeekNDay{} = week, locale, version) do
    parts =
      [
        month_part(week.month, locale, version),
        week_part(week.week_of_month, locale, version),
        weekday_part(week.weekday, locale, version)
      ]

    parts
    |> Enum.reject(&(&1 == ""))
    |> Enum.join(", ")
  end

  defp month_part(:unspecified, _locale, _version), do: ""
  defp month_part(:even, locale, version), do: t(locale, version, "gerade Monate")
  defp month_part(:odd, locale, version), do: t(locale, version, "ungerade Monate")

  defp month_part(month, locale, version) when month in 1..12,
    do: t(locale, version, month_msgid(month))

  defp month_part(_month, _locale, _version), do: ""

  defp week_part(:unspecified, _locale, _version), do: ""
  defp week_part(6, locale, version), do: t(locale, version, "letzte 7 Tage")

  defp week_part(week, locale, version) when week in 1..5 do
    t(locale, version, "Woche %{week}", week: week)
  end

  defp week_part(_week, _locale, _version), do: ""

  defp weekday_part(:unspecified, _locale, _version), do: ""

  defp weekday_part(weekday, locale, version) when weekday in 1..7 do
    t(locale, version, weekday_msgid(weekday))
  end

  defp weekday_part(_weekday, _locale, _version), do: ""

  defp short_weekday(index, locale, version), do: t(locale, version, short_weekday_msgid(index))

  defp short_weekday_msgid(1), do: "Mo"
  defp short_weekday_msgid(2), do: "Di"
  defp short_weekday_msgid(3), do: "Mi"
  defp short_weekday_msgid(4), do: "Do"
  defp short_weekday_msgid(5), do: "Fr"
  defp short_weekday_msgid(6), do: "Sa"
  defp short_weekday_msgid(7), do: "So"

  defp weekday_msgid(1), do: "Montag"
  defp weekday_msgid(2), do: "Dienstag"
  defp weekday_msgid(3), do: "Mittwoch"
  defp weekday_msgid(4), do: "Donnerstag"
  defp weekday_msgid(5), do: "Freitag"
  defp weekday_msgid(6), do: "Samstag"
  defp weekday_msgid(7), do: "Sonntag"

  defp month_msgid(1), do: "Januar"
  defp month_msgid(2), do: "Februar"
  defp month_msgid(3), do: "März"
  defp month_msgid(4), do: "April"
  defp month_msgid(5), do: "Mai"
  defp month_msgid(6), do: "Juni"
  defp month_msgid(7), do: "Juli"
  defp month_msgid(8), do: "August"
  defp month_msgid(9), do: "September"
  defp month_msgid(10), do: "Oktober"
  defp month_msgid(11), do: "November"
  defp month_msgid(12), do: "Dezember"

  defp dialog_title(:weekly_edit, locale, version),
    do: t(locale, version, "Wochenereignis bearbeiten")

  defp dialog_title(:weekly_create, locale, version),
    do: t(locale, version, "Wochenereignis erstellen")

  defp dialog_title(:exception_create, locale, version),
    do: t(locale, version, "Neue Ausnahme")

  defp dialog_title(:exception_edit, locale, version),
    do: t(locale, version, "Ausnahme bearbeiten")

  defp dialog_title(:window_edit, locale, version),
    do: t(locale, version, "Zeitfenster bearbeiten")

  defp dialog_title(_title, locale, version),
    do: t(locale, version, "Neuer Eintrag in der Ausnahme erstellen")

  defp confirm_title(%{kind: :exception}, locale, version),
    do: t(locale, version, "Ausnahme löschen")

  defp confirm_title(_confirm, locale, version),
    do: t(locale, version, "Zeitfenster löschen")

  defp confirm_message(%{kind: :exception}, locale, version) do
    t(locale, version, "Diese Ausnahme aus dem Entwurf entfernen?")
  end

  defp confirm_message(_confirm, locale, version) do
    t(locale, version, "Dieses Zeitfenster aus dem Entwurf entfernen?")
  end

  defp confirm_subject(
         %{kind: :exception, exception_id: id},
         _week,
         draft,
         _options,
         locale,
         version
       ) do
    case ExceptionScheduleEditor.find_event(draft, id) do
      %{period: period} -> period_label(period, locale, version)
      _event -> nil
    end
  end

  defp confirm_subject(
         %{kind: :entry, entry_id: entry_id},
         week,
         _draft,
         options,
         locale,
         version
       ) do
    days = week.days
    blocks = Enum.flat_map(days, & &1.blocks)
    block = Enum.find(blocks, &(&1.kind == :entry and &1.entry_id == entry_id))

    if is_map(block) do
      block_title(block, options, locale, version)
    end
  end

  defp confirm_subject(_confirm, _week, _draft, _options, _locale, _version), do: nil

  defp dialog_error(:invalid_span, locale, version),
    do: t(locale, version, "Das Ende muss nach dem Start liegen.")

  defp dialog_error(:invalid_schedule_time, locale, version) do
    t(
      locale,
      version,
      "Ungültige Zeit. Erwartet HH:MM, HH:MM:SS oder HH:MM:SS.hh (00:00–23:59:59.99)."
    )
  end

  defp dialog_error(:invalid_schedule_value, locale, version),
    do: t(locale, version, "Ungültiger Wert für den geplanten Datentyp.")

  defp dialog_error(:invalid_schedule_primitive_value, locale, version) do
    t(
      locale,
      version,
      "Wochenplan-Einträge erlauben nur primitive BACnet-Werte (z. B. REAL, BOOLEAN, ENUMERATED)."
    )
  end

  defp dialog_error(:invalid_date, locale, version), do: t(locale, version, "Ungültiges Datum.")

  defp dialog_error(:invalid_date_range, locale, version),
    do: t(locale, version, "Das Enddatum liegt vor dem Startdatum.")

  defp dialog_error(:invalid_priority, locale, version),
    do: t(locale, version, "Die Priorität muss zwischen 1 und 16 liegen.")

  defp dialog_error(:invalid_weekday, locale, version),
    do: t(locale, version, "Ungültiger Wochentag.")

  defp dialog_error(:invalid_exception_period, locale, version),
    do: t(locale, version, "Diese Ausnahme hat keinen bearbeitbaren Zeitraum.")

  defp dialog_error(:not_found, locale, version),
    do: t(locale, version, "Der Eintrag wurde nicht gefunden.")

  defp dialog_error(reason, locale, version),
    do: t(locale, version, "Ungültiger Wert: %{reason}", reason: inspect(reason))

  defp exception_note(:missing, locale, version) do
    t(
      locale,
      version,
      "Der Ausnahmeplan ist auf diesem Objekt nicht vorhanden. Ausnahmen können nicht gespeichert werden."
    )
  end

  defp exception_note(:unsupported, locale, version) do
    t(
      locale,
      version,
      "Der Ausnahmeplan hat ein Format, das der Kalender nicht bearbeiten kann."
    )
  end

  defp exception_note(_error, _locale, _version), do: ""

  defp value_selected?(entry_value, option_value) do
    if WeeklyScheduleEditor.null_input?(entry_value) do
      option_value == "null"
    else
      entry_value == option_value
    end
  end

  defp number_kind?(kind) when kind in [:real, :double, :unsigned_integer, :signed_integer],
    do: true

  defp number_kind?(_kind), do: false

  defp value_step(kind) when kind in [:real, :double], do: "any"
  defp value_step(kind) when kind in [:unsigned_integer, :signed_integer], do: "1"
  defp value_step(_kind), do: nil
end
