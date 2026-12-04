// Pointer drag and right-click for the weekly schedule calendar.
// The hook element holds the weekday header and the scrolling day grid.
// LiveView owns that DOM. Dragging empty space creates a block. On a day
// an exception covers, that adds to the highest-priority exception; otherwise
// it creates a weekly block. The weekly schedule on an exception day is a
// preview and does not drag. Dragging a resizable block moves it, including
// into another day. Ctrl-drag copies it. Dragging its edges resizes it on
// the original day. The trash button does not drag.
const SNAP_MINUTES = 15
const DAY_MINUTES = 24 * 60
const HUNDREDTHS_PER_MINUTE = 6000
const DAY_HUNDREDTHS = DAY_MINUTES * HUNDREDTHS_PER_MINUTE
const DRAG_THRESHOLD_PX = 4

const ScheduleCalendar = {
  mounted() {
    this.drag = null
    this.hoverBlock = null
    this.suppressClick = false

    this.onPointerDown = (event) => this.startDrag(event)
    this.onPointerMove = (event) => this.moveDrag(event)
    this.onPointerUp = (event) => this.endDrag(event)
    this.onHover = (event) => this.hoverCursor(event)
    this.onKey = (event) => this.syncCopyKey(event)
    this.onContextMenu = (event) => this.openMenu(event)
    this.onClick = (event) => this.swallowClick(event)

    this.el.addEventListener("pointerdown", this.onPointerDown)
    this.el.addEventListener("pointermove", this.onHover)
    this.el.addEventListener("contextmenu", this.onContextMenu)
    this.el.addEventListener("click", this.onClick, true)
  },

  destroyed() {
    this.el.removeEventListener("pointerdown", this.onPointerDown)
    this.el.removeEventListener("pointermove", this.onHover)
    this.el.removeEventListener("contextmenu", this.onContextMenu)
    this.el.removeEventListener("click", this.onClick, true)
    this.stopDrag()
  },

  updated() {
    if (!this.drag) this.clearSelection()
  },

  startDrag(event) {
    this.suppressClick = false
    if (event.button !== 0) return
    if (event.target.closest(".bac-cal-block-delete")) return

    const column = event.target.closest(".bac-cal-grid[data-cal-date]")
    if (!column || !this.el.contains(column)) return

    const block = event.target.closest(".bac-cal-block")
    if (block && block.dataset.resizable === "false") return

    const onBlock = Boolean(block && column.contains(block))
    const gesture = onBlock ? gestureAt(block, event.clientY) : "create"

    if (this.hoverBlock) this.hoverBlock.style.cursor = ""
    this.hoverBlock = null

    this.drag = {
      column,
      targetColumn: column,
      block: onBlock ? block : null,
      date: column.dataset.calDate,
      originX: event.clientX,
      originY: event.clientY,
      lastX: event.clientX,
      lastY: event.clientY,
      moved: false,
      copy: false,
      gesture,
      blockStart: onBlock ? Number(block.dataset.startHundredths) : 0,
      blockEnd: onBlock ? Number(block.dataset.endHundredths) : 0,
      entryId: onBlock ? block.dataset.entryId : "",
      source: onBlock ? block.dataset.source : "",
      exceptionId: onBlock ? block.dataset.exceptionId || "" : "",
      weekday: onBlock ? block.dataset.weekday || "" : "",
    }

    this.bindDragListeners()
  },

  hoverCursor(event) {
    if (this.drag) return

    if (event.target.closest(".bac-cal-block-delete")) {
      if (this.hoverBlock) this.hoverBlock.style.cursor = ""
      this.hoverBlock = null
      return
    }

    const block = event.target.closest(".bac-cal-block")

    if (block && block.dataset.resizable === "false") {
      if (this.hoverBlock) this.hoverBlock.style.cursor = ""
      this.hoverBlock = null
      return
    }

    const next = block && this.el.contains(block) ? block : null

    if (this.hoverBlock && this.hoverBlock !== next) this.hoverBlock.style.cursor = ""

    this.hoverBlock = next
    if (!next) return

    const gesture = gestureAt(next, event.clientY)

    if (gesture === "move" && event.ctrlKey) next.style.cursor = "copy"
    else if (gesture === "move") next.style.cursor = "grab"
    else next.style.cursor = "ns-resize"
  },

  moveDrag(event) {
    if (!this.drag) return

    const distance = Math.hypot(
      event.clientX - this.drag.originX,
      event.clientY - this.drag.originY,
    )

    if (!this.drag.moved && distance < DRAG_THRESHOLD_PX) return

    this.drag.moved = true
    this.drag.lastX = event.clientX
    this.drag.lastY = event.clientY
    event.preventDefault()
    this.el.classList.add("is-cal-dragging")

    if (this.drag.gesture === "move") {
      this.refreshMove(event.clientX, event.clientY, event.ctrlKey)
      return
    }

    const range = dragRange(this.drag, event.clientY)
    this.paintSelection(this.drag.column, range.startMinutes, range.endMinutes, false)
  },

  syncCopyKey(event) {
    if (event.key !== "Control" || event.repeat) return
    if (!this.drag || this.drag.gesture !== "move" || !this.drag.moved) return

    this.refreshMove(this.drag.lastX, this.drag.lastY, event.type === "keydown")
  },

  refreshMove(clientX, clientY, copy) {
    const column = this.columnFor(clientX, clientY) || this.drag.targetColumn || this.drag.column
    this.drag.targetColumn = column
    this.drag.copy = copy
    this.el.classList.toggle("is-cal-copy", copy)

    if (this.drag.block) this.drag.block.classList.toggle("is-drag-origin", !copy)

    const range = dragRange(this.drag, clientY, column)
    this.paintSelection(column, range.startMinutes, range.endMinutes, copy)
  },

  endDrag(event) {
    const drag = this.drag
    if (!drag) return

    const copy = drag.gesture === "move" && event.ctrlKey
    const column =
      drag.gesture === "move"
        ? this.columnFor(event.clientX, event.clientY) || drag.targetColumn || drag.column
        : drag.column
    const range = dragRange(drag, event.clientY, column)
    this.stopDrag()
    if (!drag.moved) return

    this.suppressClick = true
    this.clearSelection()

    if (range.endHundredths <= range.startHundredths) return

    const payload = {
      date: column.dataset.calDate,
      gesture: copy ? "copy" : drag.gesture,
      start_minutes: String(Math.round(range.startMinutes)),
      end_minutes: String(Math.round(range.endMinutes)),
      start_hundredths: String(range.startHundredths),
      end_hundredths: String(range.endHundredths),
    }

    if (drag.gesture !== "create") {
      payload.entry_id = drag.entryId
      payload.source = drag.source
      payload.exception_id = drag.exceptionId
      payload.weekday = drag.weekday
      payload.source_date = drag.date
    }

    this.pushEvent("schedule_calendar_drag", payload)
  },

  openMenu(event) {
    const target = event.target.closest("[data-cal-date]")
    if (!target || !this.el.contains(target)) return

    event.preventDefault()
    this.clearSelection()

    const date = target.dataset.calDate
    const column = this.el.querySelector(`.bac-cal-grid[data-cal-date="${cssEscape(date)}"]`)
    const onColumn = Boolean(column && event.target.closest(".bac-cal-grid"))
    const minutes = onColumn ? snapMinutes(column, event.clientY) : 8 * 60

    this.pushEvent("schedule_calendar_menu", {
      date,
      minutes: String(minutes),
      x: String(Math.round(event.clientX)),
      y: String(Math.round(event.clientY)),
    })
  },

  swallowClick(event) {
    if (!this.suppressClick) return

    event.preventDefault()
    event.stopPropagation()
    this.suppressClick = false
  },

  paintSelection(column, startMinutes, endMinutes, copy) {
    this.clearSelection()
    const selection = this.selectionFor(column)
    const top = (startMinutes / DAY_MINUTES) * 100
    const height = ((endMinutes - startMinutes) / DAY_MINUTES) * 100
    selection.style.top = `${top}%`
    selection.style.height = `${Math.max(height, 0.4)}%`
    selection.classList.toggle("is-copy", Boolean(copy))
  },

  selectionFor(column) {
    let selection = column.querySelector(":scope > .bac-cal-select")

    if (!selection) {
      selection = document.createElement("div")
      selection.className = "bac-cal-select"
      column.appendChild(selection)
    }

    return selection
  },

  clearSelection() {
    this.el.querySelectorAll(".bac-cal-select").forEach((node) => node.remove())
  },

  columnFor(clientX, clientY) {
    const hit = document.elementFromPoint(clientX, clientY)
    const grid = hit && hit.closest ? hit.closest(".bac-cal-grid[data-cal-date]") : null
    if (grid && this.el.contains(grid)) return grid

    const columns = this.el.querySelectorAll(".bac-cal-grid[data-cal-date]")

    for (const column of columns) {
      const rect = column.getBoundingClientRect()
      if (clientX >= rect.left && clientX <= rect.right) return column
    }

    return null
  },

  bindDragListeners() {
    this.unbindDragListeners()
    window.addEventListener("pointermove", this.onPointerMove)
    window.addEventListener("pointerup", this.onPointerUp)
    window.addEventListener("pointercancel", this.onPointerUp)
    window.addEventListener("keydown", this.onKey)
    window.addEventListener("keyup", this.onKey)
  },

  unbindDragListeners() {
    window.removeEventListener("pointermove", this.onPointerMove)
    window.removeEventListener("pointerup", this.onPointerUp)
    window.removeEventListener("pointercancel", this.onPointerUp)
    window.removeEventListener("keydown", this.onKey)
    window.removeEventListener("keyup", this.onKey)
  },

  stopDrag() {
    this.unbindDragListeners()
    if (this.drag && this.drag.block) this.drag.block.classList.remove("is-drag-origin")
    this.el.classList.remove("is-cal-dragging", "is-cal-copy")
    this.drag = null
  },
}

function gestureAt(block, clientY) {
  const rect = block.getBoundingClientRect()
  const y = clientY - rect.top

  if (rect.height < 12) {
    if (y <= rect.height / 3) return "resize-start"
    if (y >= (rect.height * 2) / 3) return "resize-end"
    return "move"
  }

  const edge = Math.min(8, rect.height * 0.25)
  if (y <= edge) return "resize-start"
  if (y >= rect.height - edge) return "resize-end"
  return "move"
}

function dragRange(drag, clientY, targetColumn) {
  const column = targetColumn || drag.column

  if (drag.gesture === "resize-start") {
    const endMinutes = drag.blockEnd / HUNDREDTHS_PER_MINUTE
    const startMinutes = clamp(
      snapMinutes(drag.column, clientY),
      0,
      endMinutes - SNAP_MINUTES,
    )
    return minutesRange(startMinutes, endMinutes)
  }

  if (drag.gesture === "resize-end") {
    const startMinutes = drag.blockStart / HUNDREDTHS_PER_MINUTE
    const endMinutes = clamp(
      snapMinutes(drag.column, clientY),
      startMinutes + SNAP_MINUTES,
      DAY_MINUTES,
    )
    return minutesRange(startMinutes, endMinutes)
  }

  if (drag.gesture === "move") {
    const origin = snapMinutes(drag.column, drag.originY)
    const current = snapMinutes(column, clientY)
    const delta = (current - origin) * HUNDREDTHS_PER_MINUTE
    let start = drag.blockStart + delta
    let end = drag.blockEnd + delta

    if (start < 0) {
      end -= start
      start = 0
    }

    if (end > DAY_HUNDREDTHS) {
      start -= end - DAY_HUNDREDTHS
      end = DAY_HUNDREDTHS
    }

    return {
      startHundredths: start,
      endHundredths: end,
      startMinutes: start / HUNDREDTHS_PER_MINUTE,
      endMinutes: end / HUNDREDTHS_PER_MINUTE,
    }
  }

  const start = snapMinutes(drag.column, drag.originY)
  const end = snapMinutes(drag.column, clientY)
  return minutesRange(Math.min(start, end), Math.max(start, end))
}

function minutesRange(startMinutes, endMinutes) {
  return {
    startMinutes,
    endMinutes,
    startHundredths: Math.round(startMinutes * HUNDREDTHS_PER_MINUTE),
    endHundredths: Math.round(endMinutes * HUNDREDTHS_PER_MINUTE),
  }
}

function clamp(value, min, max) {
  return Math.max(min, Math.min(max, value))
}

function snapMinutes(column, clientY) {
  const rect = column.getBoundingClientRect()
  if (rect.height <= 0) return 0

  const ratio = (clientY - rect.top) / rect.height
  const snapped = Math.round((ratio * DAY_MINUTES) / SNAP_MINUTES) * SNAP_MINUTES
  return Math.max(0, Math.min(DAY_MINUTES, snapped))
}

function cssEscape(value) {
  if (window.CSS && typeof window.CSS.escape === "function") return window.CSS.escape(value)
  return String(value).replace(/"/g, "")
}

export default ScheduleCalendar
