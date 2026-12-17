import { readFile } from "node:fs/promises"
import assert from "node:assert/strict"
import { test } from "node:test"

// Test controller state and actions without loading Stimulus or a browser DOM.
const source = await readFile(new URL("../../app/javascript/controllers/photo_controller.js", import.meta.url), "utf8")
const { default: PhotoController } = await import(
  "data:text/javascript;base64," + Buffer.from(
    source.replace('import { Controller } from "@hotwired/stimulus"', "class Controller {}")
  ).toString("base64")
)

const jpeg = (name = "photo.jpg", size = 1024, type = "image/jpeg") => ({ name, size, type })
const entry = id => ({ id, file: jpeg() })

function controller(saved = 0) {
  const instance = new PhotoController()
  const error = modal => ({ hidden: true, closest: () => modal ? {} : null })
  const picker = () => ({ closest: () => ({ setAttribute() {} }) })

  Object.assign(instance, {
    hasMaxPhotosValue: true,
    maxPhotosValue: 10,
    maxFileSizeValue: 25 * 1024 * 1024,
    allowedContentTypesValue: ["image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"],
    validationMessagesValue: {
      tooMany: "Remaining: %{count}",
      emptyFile: "Empty: %{filename}",
      fileTooLarge: "Too large: %{filename}",
      unsupportedFormat: "Unsupported: %{filename}"
    },
    hasPreviewGridTarget: true,
    previewGridTarget: {
      querySelectorAll: selector => selector === "[data-photo-id]" ? Array(saved).fill({}) : []
    },
    hasPreviewModalTarget: true,
    previewModalTarget: {
      open: false,
      showModal() { this.open = true },
      close() { this.open = false }
    },
    counterTargets: [{}, {}],
    limitMessageTargets: [{}, {}],
    errorTargets: [error(false), error(true)],
    pickerTargets: [picker(), picker(), picker()],
    pendingFiles: [],
    previewFiles: [],
    submitting: false,
    hasInputTarget: true,
    inputTarget: { value: "selected" },
    // DOM rendering / DataTransfer are existing implementation details.
    renderPendingPreviews() {},
    renderModalPreviews() {},
    syncInput() { this.inputTarget.files = this.pendingFiles.map(({ file }) => file) }
  })

  instance.updatePhotoState()
  return instance
}

function select(instance, files) {
  const picker = { files, value: "selected" }
  instance.preview({ currentTarget: picker })
  assert.equal(picker.value, "")
}

function removeEvent(id) {
  return {
    preventDefault() {},
    stopPropagation() {},
    currentTarget: { closest: () => ({ dataset: { pendingId: id } }) }
  }
}

test("an early Stimulus target callback and viewer instances are safe", () => {
  const instance = new PhotoController()
  instance.hasMaxPhotosValue = true
  instance.hasPreviewGridTarget = true
  assert.doesNotThrow(() => instance.previewGridTargetConnected())
  instance.hasMaxPhotosValue = false
  assert.doesNotThrow(() => instance.updatePhotoState())
})

test("counts saved, pending and preview photos; rejects whole excess batch", () => {
  const instance = controller(7)
  instance.pendingFiles = [entry("pending")]
  select(instance, [jpeg(), jpeg()])
  assert.equal(instance.previewFiles.length, 2)
  assert.equal(instance.counterTargets[0].textContent, "10/10")
  assert.equal(instance.counterTargets[1].textContent, "10/10")
  assert.ok(instance.pickerTargets.every(picker => picker.disabled))
  select(instance, [jpeg()])
  assert.equal(instance.previewFiles.length, 2)
  assert.equal(instance.errorTargets[1].textContent, "Remaining: 0")
  assert.equal(instance.errorTargets[0].hidden, true)
})

test("over-limit legacy records are never removed and reopen slots only below maximum", () => {
  const instance = controller(12)
  assert.equal(instance.counterTargets[0].textContent, "12/10")
  assert.ok(instance.pickerTargets.every(picker => picker.disabled))
  instance.previewGridTarget.querySelectorAll = () => Array(10).fill({})
  instance.previewGridTargetConnected()
  assert.ok(instance.pickerTargets.every(picker => picker.disabled))
  instance.previewGridTarget.querySelectorAll = () => Array(9).fill({})
  instance.previewGridTargetConnected()
  assert.ok(instance.pickerTargets.every(picker => !picker.disabled))
  assert.equal(instance.counterTargets[0].textContent, "9/10")
})

test("accepts allowed MIME types and HEIC/HEIF/JPEG extension fallback", () => {
  const instance = controller()
  assert.equal(instance.validateFiles([
    ...instance.allowedContentTypesValue.map(type => jpeg("photo", 1, type)),
    jpeg("IMG.HEIC", 1, ""), jpeg("IMG.HEIF", 1, "application/octet-stream"),
    jpeg("IMG.JPG", 1, ""), jpeg("IMG.JPEG", 1, "")
  ]), null)
  assert.equal(instance.validateFiles([jpeg("bad.jpg", 1, "image/gif")]), "Unsupported: bad.jpg")
  assert.equal(instance.validateFiles([jpeg("jpeg", 1, "")]), "Unsupported: jpeg")
})

test("checks zero length and exact size boundary; treats filenames literally", () => {
  const instance = controller()
  assert.equal(instance.validateFiles([jpeg("empty.jpg", 0)]), "Empty: empty.jpg")
  assert.equal(instance.validateFiles([jpeg("max.jpg", instance.maxFileSizeValue)]), null)
  assert.equal(instance.validateFiles([jpeg("$&.jpg", instance.maxFileSizeValue + 1)]), "Too large: $&.jpg")
})

test("invalid mixed batch preserves previously chosen files", () => {
  const instance = controller(2)
  select(instance, [jpeg()])
  select(instance, [jpeg("valid.jpg"), jpeg("bad.gif", 10, "image/gif")])
  assert.equal(instance.previewFiles.length, 1)
  assert.equal(instance.errorTargets[1].textContent, "Unsupported: bad.gif")
  assert.equal(instance.counterTargets[0].textContent, "3/10")
})

test("confirm, remove pending, remove preview and cancel update counts", () => {
  const instance = controller(8)
  globalThis.window = { dispatchEvent() {} }
  select(instance, [jpeg(), jpeg()])
  instance.confirmPreview()
  assert.equal(instance.counterTargets[0].textContent, "10/10")
  assert.equal(instance.pendingFiles.length, 2)
  assert.equal(instance.inputTarget.files.length, 2)
  instance.removePending(removeEvent(instance.pendingFiles[0].id))
  assert.equal(instance.counterTargets[0].textContent, "9/10")
  select(instance, [jpeg()])
  instance.removePreview(removeEvent(instance.previewFiles[0].id))
  assert.equal(instance.counterTargets[0].textContent, "9/10")
  select(instance, [jpeg()])
  instance.cancelPreview()
  assert.equal(instance.counterTargets[0].textContent, "9/10")
  assert.equal(instance.pendingFiles.length, 1)
  assert.ok(instance.pickerTargets.every(picker => !picker.disabled))
})

test("submit locks selection, retains pending on failure, and recounts replaced gallery on success", () => {
  const instance = controller(3)
  instance.pendingFiles = [entry("pending")]
  instance.handleSubmitStart()
  assert.ok(instance.pickerTargets.every(picker => picker.disabled))
  assert.equal(instance.inputTarget.disabled, undefined)
  select(instance, [jpeg()])
  assert.equal(instance.previewFiles.length, 0)
  instance.handleSubmitEnd({ detail: { success: false } })
  assert.equal(instance.pendingFiles.length, 1)
  assert.equal(instance.counterTargets[0].textContent, "4/10")
  instance.handleSubmitStart()
  instance.handleSubmitEnd({ detail: { success: true } })
  assert.equal(instance.pendingFiles.length, 0)
  instance.previewGridTarget.querySelectorAll = selector => selector === "[data-photo-id]" ? Array(4).fill({}) : []
  instance.previewGridTargetConnected()
  assert.equal(instance.counterTargets[0].textContent, "4/10")
})
