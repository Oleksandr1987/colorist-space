import { readFile } from "node:fs/promises"
import { resolveObjectURL } from "node:buffer"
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
    previewUnavailableValue: "Preview unavailable",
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


// Minimal DOM substitute for preview rendering; object URLs and Files are real
// Node APIs, while the browser image decoding error is simulated explicitly.
class Element extends EventTarget {
  constructor(tag) {
    super()
    this.tagName = tag
    this.children = []
    this.dataset = {}
    this.classes = new Set()
    this.classList = { add: (...names) => names.forEach(name => this.classes.add(name)) }
  }

  get isConnected() {
    return this.parent ? this.parent.isConnected : Boolean(this.root)
  }

  appendChild(child) {
    child.remove()
    child.parent = this
    this.children.push(child)
    return child
  }

  append(...children) {
    children.forEach(child => this.appendChild(child))
  }

  remove() {
    if (!this.parent) return
    this.parent.children = this.parent.children.filter(child => child !== this)
    this.parent = null
  }

  replaceWith(replacement) {
    const parent = this.parent
    const index = parent.children.indexOf(this)
    parent.children[index] = replacement
    replacement.parent = parent
    this.parent = null
  }

  contains(element) {
    return this === element || this.children.some(child => child.contains(element))
  }

  querySelectorAll(selector) {
    const matches = child => selector === "[data-photo-id]"
      ? child.dataset.photoId !== undefined
      : child.classes.has(selector.slice(1))
    return this.children.flatMap(child => [
      ...(matches(child) ? [child] : []),
      ...child.querySelectorAll(selector)
    ])
  }

  setAttribute() {}
}

function renderingController(t) {
  const instance = controller()
  const oldDocument = globalThis.document
  const oldWindow = globalThis.window

  globalThis.document = { createElement: tag => new Element(tag) }
  globalThis.window = { dispatchEvent() {} }

  Object.assign(instance, {
    previewGridTarget: new Element("div"),
    modalPreviewGridTarget: new Element("div"),
    hasModalPreviewGridTarget: true,
    removeLabelValue: "Remove",
    removeIconValue: "remove.png"
  })
  instance.previewGridTarget.root = true
  instance.modalPreviewGridTarget.root = true

  delete instance.renderPendingPreviews
  delete instance.renderModalPreviews

  t.after(() => {
    instance.resetUploadPreviews()
    globalThis.document = oldDocument
    globalThis.window = oldWindow
  })

  return instance
}

const photoFile = (name = "photo.jpg", type = "image/jpeg") =>
  new File(["photo bytes"], name, { type })

test("uses one real object URL per file through repeated rendering and confirmation", t => {
  const instance = renderingController(t)
  const file = photoFile()
  select(instance, [file])
  const entry = instance.previewFiles[0]
  const url = entry.previewUrl

  assert.ok(url.startsWith("blob:"))
  assert.equal(resolveObjectURL(url).size, file.size)
  assert.equal(instance.modalPreviewGridTarget.children[0].children[0].src, url)

  instance.renderModalPreviews()
  assert.equal(entry.previewUrl, url)
  instance.confirmPreview()

  assert.equal(instance.pendingFiles[0], entry)
  assert.equal(instance.previewGridTarget.children[0].children[0].src, url)
  assert.equal(instance.inputTarget.files[0], file)
  assert.ok(resolveObjectURL(url))
  instance.removePending(removeEvent(entry.id))
  assert.equal(resolveObjectURL(url), undefined)
  assert.equal(entry.previewUrl, undefined)
})

test("unsupported preview displays literal filename and remains uploadable without regenerating URL", t => {
  const instance = renderingController(t)
  const file = photoFile("<unsafe>.HEIC", "image/heic")
  select(instance, [file])
  const entry = instance.previewFiles[0]
  const url = entry.previewUrl

  // Simulate a browser that cannot decode this file. No claim of real HEIC decoding.
  instance.modalPreviewGridTarget.children[0].children[0].dispatchEvent(new Event("error"))
  const placeholder = instance.modalPreviewGridTarget.children[0].children[0]

  assert.ok(placeholder.classes.has("photo-preview-unavailable"))
  assert.equal(placeholder.children[0].textContent, "<unsafe>.HEIC")
  assert.equal(placeholder.children[1].textContent, "Preview unavailable")
  assert.equal(resolveObjectURL(url), undefined)
  assert.equal(entry.previewUnavailable, true)

  instance.confirmPreview()
  assert.equal(entry.previewUrl, undefined)
  assert.equal(instance.inputTarget.files[0], file)
  assert.ok(instance.previewGridTarget.children[0].children[0].classes.has("photo-preview-unavailable"))
  assert.equal(instance.counterTargets[0].textContent, "1/10")
})

test("late image error after re-render does not revoke the still-active URL", t => {
  const instance = renderingController(t)
  select(instance, [photoFile()])
  const entry = instance.previewFiles[0]
  const url = entry.previewUrl
  const staleImage = instance.modalPreviewGridTarget.children[0].children[0]

  instance.renderModalPreviews()
  staleImage.dispatchEvent(new Event("error"))

  assert.equal(entry.previewUrl, url)
  assert.ok(resolveObjectURL(url))
  assert.equal(entry.previewUnavailable, undefined)
})

test("removal and cancellation free only the selected previews", t => {
  const instance = renderingController(t)
  select(instance, [photoFile("pending.jpg")])
  const pending = instance.previewFiles[0].previewUrl
  instance.confirmPreview()

  select(instance, [photoFile("first.jpg"), photoFile("second.jpg")])
  const [first, second] = instance.previewFiles
  const firstUrl = first.previewUrl
  const secondUrl = second.previewUrl
  instance.removePreview(removeEvent(first.id))
  assert.equal(resolveObjectURL(firstUrl), undefined)
  assert.ok(resolveObjectURL(secondUrl))
  assert.ok(resolveObjectURL(pending))

  instance.cancelPreview()
  assert.equal(resolveObjectURL(secondUrl), undefined)
  assert.ok(resolveObjectURL(pending))
  assert.equal(instance.pendingFiles.length, 1)
})

test("failed submit keeps URLs and successful submit releases all temporary URLs", t => {
  const instance = renderingController(t)
  select(instance, [photoFile("pending.jpg")])
  const pendingUrl = instance.previewFiles[0].previewUrl
  instance.confirmPreview()
  select(instance, [photoFile("preview.jpg")])
  const previewUrl = instance.previewFiles[0].previewUrl

  instance.handleSubmitStart()
  instance.handleSubmitEnd({ detail: { success: false } })
  assert.ok(resolveObjectURL(pendingUrl))
  assert.ok(resolveObjectURL(previewUrl))

  instance.handleSubmitStart()
  instance.handleSubmitEnd({ detail: { success: true } })
  assert.equal(resolveObjectURL(pendingUrl), undefined)
  assert.equal(resolveObjectURL(previewUrl), undefined)
  assert.equal(instance.previewGridTarget.children.length, 0)
  assert.equal(instance.modalPreviewGridTarget.children.length, 0)
  assert.equal(instance.previewModalTarget.open, false)
  assert.equal(instance.inputTarget.value, "")
})

test("reset before Turbo cache and disconnect clear URLs, tiles and modal state", t => {
  const instance = renderingController(t)
  select(instance, [photoFile()])
  const cachedUrl = instance.previewFiles[0].previewUrl
  const savedItem = new Element("div")
  savedItem.dataset.photoId = "1"
  instance.previewGridTarget.appendChild(savedItem)

  instance.resetUploadPreviews()
  assert.ok(instance.previewGridTarget.contains(savedItem))
  assert.equal(resolveObjectURL(cachedUrl), undefined)
  assert.equal(instance.modalPreviewGridTarget.children.length, 0)
  assert.equal(instance.previewModalTarget.open, false)

  select(instance, [photoFile()])
  const disconnectedUrl = instance.previewFiles[0].previewUrl
  instance.disconnect()
  assert.equal(resolveObjectURL(disconnectedUrl), undefined)
  assert.equal(instance.previewFiles.length, 0)
  assert.equal(instance.counterTargets[0].textContent, "1/10")
  assert.doesNotThrow(() => instance.resetUploadPreviews())
})

test("object URL creation failure still renders a removable placeholder", t => {
  const instance = renderingController(t)
  // A plain fake file is not a Blob and Node's createObjectURL throws.
  select(instance, [jpeg()])
  const entry = instance.previewFiles[0]
  assert.equal(entry.previewUnavailable, true)
  assert.ok(instance.modalPreviewGridTarget.children[0].children[0].classes.has("photo-preview-unavailable"))
  instance.removePreview(removeEvent(entry.id))
  assert.equal(instance.previewFiles.length, 0)
})

function withPhotoRequests(t, instance, fetchResponse) {
  const original = {
    document: globalThis.document,
    fetch: globalThis.fetch,
    alert: globalThis.alert,
    confirm: globalThis.confirm
  }
  const alerts = []
  const confirmations = []

  Object.assign(instance, {
    deleteConfirmValue: "Видалити фотографію?",
    deleteFailedValue: "Не вдалося видалити фотографію.",
    mainPhotoFailedValue: "Не вдалося змінити основну фотографію."
  })

  globalThis.document = { querySelector: () => ({ content: "csrf-token" }) }
  globalThis.fetch = fetchResponse
  globalThis.alert = message => alerts.push(message)
  globalThis.confirm = message => {
    confirmations.push(message)
    return true
  }

  t.after(() => Object.assign(globalThis, original))
  return { alerts, confirmations }
}

function savedPhotoEvent(item) {
  return {
    preventDefault() {},
    stopPropagation() {},
    currentTarget: { closest: () => item }
  }
}

test("deletion uses localized confirmation and removes only after success", async t => {
  const instance = controller(1)
  let removed = false
  const item = {
    dataset: { deleteUrl: "/photos/1" },
    remove() {
      removed = true
      instance.previewGridTarget.querySelectorAll = () => []
    }
  }
  const { alerts, confirmations } = withPhotoRequests(t, instance, async (url, options) => {
    assert.equal(url, "/photos/1")
    assert.equal(options.method, "DELETE")
    return { ok: true, redirected: false }
  })

  await instance.remove(savedPhotoEvent(item))
  assert.deepEqual(confirmations, [instance.deleteConfirmValue])
  assert.deepEqual(alerts, [])
  assert.equal(removed, true)
  assert.equal(instance.counterTargets[0].textContent, "0/10")
})

test("HTTP errors, redirects and network failures leave saved photo untouched", async t => {
  const instance = controller(1)
  const item = { dataset: { deleteUrl: "/photos/1" }, remove() { assert.fail("Photo removed") } }
  const { alerts } = withPhotoRequests(t, instance, async () => ({ ok: false }))

  await instance.remove(savedPhotoEvent(item))
  globalThis.fetch = async () => ({ ok: true, redirected: true })
  await instance.remove(savedPhotoEvent(item))
  globalThis.fetch = async () => { throw new Error("offline") }
  await instance.remove(savedPhotoEvent(item))

  assert.deepEqual(alerts, Array(3).fill(instance.deleteFailedValue))
  assert.equal(instance.counterTargets[0].textContent, "1/10")
})

test("canceling the localized deletion confirmation sends no request", async t => {
  const instance = controller(1)
  const { alerts } = withPhotoRequests(t, instance, async () => assert.fail("Request sent"))
  globalThis.confirm = () => false
  const item = { dataset: { deleteUrl: "/photos/1" }, remove() { assert.fail("Photo removed") } }

  await instance.remove(savedPhotoEvent(item))
  assert.deepEqual(alerts, [])
})

test("main-photo request reports localized failure without changing selection", async t => {
  const instance = controller()
  const photos = [{ id: 1, main: false }, { id: 2, main: true }]
  Object.assign(instance, {
    photosValue: photos,
    indexValue: 0,
    hasMainPhotoUrlValue: true,
    mainPhotoUrlValue: "/main_photo"
  })
  const { alerts } = withPhotoRequests(t, instance, async () => ({ ok: false }))

  await instance.setMainPhoto(savedPhotoEvent({}))
  globalThis.fetch = async () => { throw new Error("offline") }
  await instance.setMainPhoto(savedPhotoEvent({}))
  globalThis.fetch = async () => ({ ok: true, json: async () => { throw new Error("invalid JSON") } })
  await instance.setMainPhoto(savedPhotoEvent({}))

  assert.deepEqual(alerts, Array(3).fill(instance.mainPhotoFailedValue))
  assert.equal(instance.photosValue, photos)
  assert.equal(instance.indexValue, 0)
})
