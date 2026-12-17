// app/javascript/controllers/photo_controller.js
import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [
    "modal",
    "modalImage",
    "photo",
    "photoContainer",
    "dot",
    "mainButton",
    "heart",
    "previewGrid",
    "input",
    "picker",
    "previewModal",
    "modalPreviewGrid",
    "addMore",
    "counter",
    "limitMessage",
    "error"
  ]

  static values = {
    photos: Array,
    index: Number,
    mode: String,
    mainPhotoUrl: String,
    removeIcon: String,
    removeLabel: String,
    maxPhotos: Number,
    maxFileSize: Number,
    allowedContentTypes: Array,
    validationMessages: Object,
    previewUnavailable: String,
    deleteConfirm: String,
    deleteFailed: String,
    mainPhotoFailed: String
  }

  connect() {
    this.pendingFiles = []
    this.previewFiles = []

    this.submitting = false
    this.form = this.element.closest("form")
    this.handleSubmitStart = this.handleSubmitStart.bind(this)
    this.handleSubmitEnd = this.handleSubmitEnd.bind(this)
    this.form?.addEventListener("turbo:submit-start", this.handleSubmitStart)
    this.form?.addEventListener("turbo:submit-end", this.handleSubmitEnd)
    this.updatePhotoState()

    if (this.hasPhotosValue) {
      this.modeValue = "inline"
      this.indexValue = 0
      this.showInlinePhoto(0)

      if (this.hasPhotoContainerTarget) {
        this.setupSwipeInline()
      }

      return
    }

    this.modeValue = "fullscreen"

    if (!this.hasModalTarget) return

    this.photos = Array.from(document.querySelectorAll("[data-photo-url]"))
    this.index = 0
    this.setupKeyboard()
    this.setupSwipeMobileFullscreen()
    this.setupSwipeDesktopFullscreen()

    if (!this.hasPhotoTarget) return
  }

  disconnect() {
    this.form?.removeEventListener("turbo:submit-start", this.handleSubmitStart)
    this.form?.removeEventListener("turbo:submit-end", this.handleSubmitEnd)
    this.resetUploadPreviews()
  }

  /* FULLSCREEN MODE (clients/show) */
  show(event) {
    if (this.modeValue !== "fullscreen") return

    const wrapper = event.currentTarget
    if (wrapper.classList.contains("long-press")) return

    const img = wrapper.querySelector("img")
    const url = img.dataset.photoUrl

    this.index = this.photos.findIndex(p => p.dataset.photoUrl === url)
    this.openFullscreen(url)
  }

  openFullscreen(url) {
    if (!this.hasModalTarget || !this.hasModalImageTarget) return

    this.modalImageTarget.src = url
    this.modalTarget.classList.remove("hidden")
  }

  close() {
    if (!this.hasModalTarget || !this.hasModalImageTarget) return

    this.modalTarget.classList.add("hidden")
    this.modalImageTarget.src = ""
  }

  next() {
    if (this.modeValue === "fullscreen") {
      this.index = (this.index + 1) % this.photos.length
      this.modalImageTarget.src = this.photos[this.index].dataset.photoUrl
    } else {
      this.nextInline()
    }
  }

  prev() {
    if (this.modeValue === "fullscreen") {
      this.index = (this.index - 1 + this.photos.length) % this.photos.length
      this.modalImageTarget.src = this.photos[this.index].dataset.photoUrl
    } else {
      this.prevInline()
    }
  }

  /* UPLOAD VALIDATION */
  previewGridTargetConnected() {
    this.updatePhotoState()
  }

  savedPhotosCount() {
    return this.hasPreviewGridTarget
      ? this.previewGridTarget.querySelectorAll("[data-photo-id]").length
      : 0
  }

  totalPhotosCount() {
    return this.savedPhotosCount() + this.pendingFiles.length + this.previewFiles.length
  }

  availableSlots() {
    return Math.max(0, this.maxPhotosValue - this.totalPhotosCount())
  }

  updatePhotoState() {
    if (!this.hasMaxPhotosValue || !this.hasPreviewGridTarget || !this.pendingFiles || !this.previewFiles) return

    const count = this.totalPhotosCount()
    const limitReached = count >= this.maxPhotosValue
    const disabled = limitReached || this.submitting

    this.counterTargets.forEach(counter => {
      counter.textContent = `${count}/${this.maxPhotosValue}`
    })

    this.limitMessageTargets.forEach(message => {
      message.hidden = !limitReached
    })

    this.pickerTargets.forEach(picker => {
      picker.disabled = disabled
      picker.closest("label")?.setAttribute("aria-disabled", String(disabled))
    })
  }

  fileContentType(file) {
    const type = file.type.toLowerCase()

    if (type && type !== "application/octet-stream") return type

    const extension = file.name.match(/\.([^.]+)$/)?.[1]?.toLowerCase()
    return extension === "jpg" ? "image/jpeg" : `image/${extension}`
  }

  validationMessage(key, replacements = {}) {
    return Object.entries(replacements).reduce(
      (message, [name, value]) => message.replace(`%{${name}}`, () => String(value)),
      this.validationMessagesValue[key]
    )
  }

  validateFiles(files) {
    if (files.length > this.availableSlots()) {
      return this.validationMessage("tooMany", { count: this.availableSlots() })
    }

    for (const file of files) {
      if (file.size === 0) {
        return this.validationMessage("emptyFile", { filename: file.name })
      }

      if (file.size > this.maxFileSizeValue) {
        return this.validationMessage("fileTooLarge", { filename: file.name })
      }

      if (!this.allowedContentTypesValue.includes(this.fileContentType(file))) {
        return this.validationMessage("unsupportedFormat", { filename: file.name })
      }
    }

    return null
  }

  clearValidationError() {
    this.errorTargets.forEach(error => {
      error.textContent = ""
      error.hidden = true
    })
  }

  showValidationError(message) {
    this.clearValidationError()

    const modalOpen = this.hasPreviewModalTarget && this.previewModalTarget.open
    const error = this.errorTargets.find(target =>
      Boolean(target.closest("dialog")) === modalOpen
    )

    if (!error) return

    error.textContent = message
    error.hidden = false
  }

  preview(event) {
    const picker = event.currentTarget
    const newFiles = Array.from(picker.files)

    picker.value = ""

    if (this.submitting || newFiles.length === 0) return

    const error = this.validateFiles(newFiles)

    if (error) {
      this.showValidationError(error)
      return
    }

    this.clearValidationError()

    newFiles.forEach(file => {
      this.previewFiles.push({
        id: crypto.randomUUID(),
        file
      })
    })

    this.renderModalPreviews()
    this.updatePhotoState()

    if (!this.previewModalTarget.open) {
      this.previewModalTarget.showModal()
    }
  }

  syncInput() {
    if (!this.hasInputTarget) return

    const dataTransfer = new DataTransfer()

    this.pendingFiles.forEach(({ file }) => {
      dataTransfer.items.add(file)
    })

    this.inputTarget.files = dataTransfer.files
  }

  confirmPreview() {
    if (this.submitting) return

    if (this.previewFiles.length === 0) {
      this.cancelPreview()
      return
    }

    if (this.totalPhotosCount() > this.maxPhotosValue) {
      const available = Math.max(0, this.maxPhotosValue - this.savedPhotosCount() - this.pendingFiles.length)
      this.showValidationError(this.validationMessage("tooMany", { count: available }))
      return
    }

    this.clearValidationError()
    this.pendingFiles.push(...this.previewFiles)
    this.previewFiles = []

    this.renderModalPreviews()
    this.previewModalTarget.close()

    this.syncInput()
    this.renderPendingPreviews()
    this.updatePhotoState()

    window.dispatchEvent(new CustomEvent("wizard:changed"))
  }

  cancelPreview(event) {
    event?.preventDefault()

    this.previewFiles.forEach(entry => this.releasePreview(entry))
    this.previewFiles = []

    this.clearValidationError()
    this.renderModalPreviews()
    this.updatePhotoState()

    if (this.previewModalTarget.open) {
      this.previewModalTarget.close()
    }
  }

  removePreview(event) {
    event.preventDefault()
    event.stopPropagation()

    const item = event.currentTarget.closest(".photo-item")
    const id = item?.dataset.pendingId

    if (!id) return

    this.previewFiles = this.removeSelectedFile(this.previewFiles, id)

    this.clearValidationError()
    this.renderModalPreviews()
    this.updatePhotoState()
  }

  renderPendingPreviews() {
    if (!this.hasPreviewGridTarget) return

    this.renderPreviews(this.previewGridTarget, this.pendingFiles, "removePending")
  }

  renderModalPreviews() {
    if (!this.hasModalPreviewGridTarget) return

    this.renderPreviews(this.modalPreviewGridTarget, this.previewFiles, "removePreview")

    if (this.hasAddMoreTarget) {
      this.modalPreviewGridTarget.appendChild(this.addMoreTarget)
    }
  }

  renderPreviews(grid, files, removeAction) {
    grid.querySelectorAll(".photo-item--pending").forEach(item => item.remove())

    files.forEach(entry => {
      const { id } = entry
      const item = document.createElement("div")

      item.classList.add("photo-item", "photo-item--pending")
      item.dataset.pendingId = id

      const removeButton = document.createElement("button")

      removeButton.type = "button"
      removeButton.classList.add("delete-photo")
      removeButton.dataset.action = `click->photo#${removeAction}`

      removeButton.setAttribute("aria-label", this.removeLabelValue)

      const removeIcon = document.createElement("img")

      removeIcon.src = this.removeIconValue
      removeIcon.alt = ""
      removeIcon.classList.add("delete-photo-icon")

      removeButton.appendChild(removeIcon)

      item.appendChild(this.buildPreview(entry, grid, item))
      item.appendChild(removeButton)

      grid.appendChild(item)
    })
  }

  buildPreview(entry, grid, item) {
    if (entry.previewUnavailable) return this.previewPlaceholder(entry.file)

    if (!entry.previewUrl) {
      try {
        entry.previewUrl = URL.createObjectURL(entry.file)
      } catch {
        entry.previewUnavailable = true
        return this.previewPlaceholder(entry.file)
      }
    }

    const image = document.createElement("img")
    const url = entry.previewUrl

    image.classList.add("photo-preview")
    image.alt = entry.file.name
    image.decoding = "async"

    image.addEventListener("error", () => {
      if (!item.isConnected || !grid.contains(item) || entry.previewUrl !== url) return

      entry.previewUnavailable = true
      image.replaceWith(this.previewPlaceholder(entry.file))
      this.releasePreview(entry)
    }, { once: true })

    image.src = url

    return image
  }

  previewPlaceholder(file) {
    const placeholder = document.createElement("div")
    const filename = document.createElement("span")
    const message = document.createElement("span")

    placeholder.classList.add("photo-preview-unavailable")
    filename.classList.add("photo-preview-filename")
    filename.textContent = file.name
    message.textContent = this.previewUnavailableValue

    placeholder.append(filename, message)

    return placeholder
  }

  releasePreview(entry) {
    if (!entry.previewUrl) return

    URL.revokeObjectURL(entry.previewUrl)
    delete entry.previewUrl
  }

  removeSelectedFile(files, id) {
    const entry = files.find(file => file.id === id)
    if (entry) this.releasePreview(entry)

    return files.filter(file => file.id !== id)
  }

  removePending(event) {
    event.preventDefault()
    event.stopPropagation()

    if (this.submitting) return

    const item = event.currentTarget.closest(".photo-item--pending")
    const id = item?.dataset.pendingId

    if (!id) return

    this.pendingFiles = this.removeSelectedFile(this.pendingFiles, id)

    this.clearValidationError()
    this.syncInput()
    this.renderPendingPreviews()
    this.updatePhotoState()

    window.dispatchEvent(new CustomEvent("wizard:changed"))
  }

  handleSubmitStart() {
    this.submitting = true
    this.updatePhotoState()
  }

  handleSubmitEnd(event) {
    this.submitting = false

    if (!event.detail.success) {
      this.updatePhotoState()
      return
    }

    this.resetUploadPreviews()
  }

  resetUploadPreviews() {
    if (!this.pendingFiles || !this.previewFiles) return

    if (this.hasPreviewGridTarget) {
      this.previewGridTarget.querySelectorAll(".photo-item--pending").forEach(item => item.remove())
    }

    if (this.hasModalPreviewGridTarget) {
      this.modalPreviewGridTarget.querySelectorAll(".photo-item--pending").forEach(item => item.remove())
    }

    this.pendingFiles.forEach(entry => this.releasePreview(entry))
    this.previewFiles.forEach(entry => this.releasePreview(entry))
    this.pendingFiles = []
    this.previewFiles = []
    this.submitting = false
    this.clearValidationError()

    if (this.hasPreviewModalTarget && this.previewModalTarget.open) {
      this.previewModalTarget.close()
    }

    if (this.hasInputTarget) {
      this.inputTarget.value = ""
    }

    this.pickerTargets.forEach(picker => {
      picker.value = ""
    })

    this.updatePhotoState()
  }

  setupKeyboard() {
    if (!this.hasModalTarget) return

    window.addEventListener("keydown", e => {
      if (this.modalTarget.classList.contains("hidden")) return
      if (e.key === "Escape") this.close()
      if (e.key === "ArrowRight") this.next()
      if (e.key === "ArrowLeft") this.prev()
    })
  }

  setupSwipeMobileFullscreen() {
    if (!this.hasModalTarget) return

    let startX = 0

    this.modalTarget.addEventListener("touchstart", e => {
      startX = e.changedTouches[0].screenX
    })

    this.modalTarget.addEventListener("touchend", e => {
      const diff = e.changedTouches[0].screenX - startX
      if (Math.abs(diff) > 50) diff > 0 ? this.prev() : this.next()
    })
  }

  setupSwipeDesktopFullscreen() {
    let isDown = false
    let startX = 0

    this.modalTarget.addEventListener("mousedown", e => {
      isDown = true
      startX = e.clientX
    })

    this.modalTarget.addEventListener("mouseup", e => {
      if (!isDown) return
      isDown = false

      const diff = e.clientX - startX
      if (Math.abs(diff) > 60) diff > 0 ? this.prev() : this.next()
    })
  }

  /* INLINE MODE (service_notes/show) */
  showInlinePhoto(index) {
    if (!this.hasPhotoTarget) return

    const photo = this.photosValue[index]
    if (!photo) return

    this.photoTarget.src = photo.url

    this.dotTargets.forEach((dot, i) => {
      dot.classList.toggle("active", i === index)
    })

    this.updateMainPhotoButton()
  }

  updateMainPhotoButton() {
    if (!this.hasHeartTarget || !this.hasMainButtonTarget) return

    const photo = this.photosValue[this.indexValue]
    if (!photo) return

    const isMain = photo.main === true

    this.mainButtonTarget.classList.toggle("active", isMain)
  }

  async setMainPhoto(event) {
    event.preventDefault()
    event.stopPropagation()

    const photo = this.photosValue[this.indexValue]

    if (!photo || !this.hasMainPhotoUrlValue) return

    let data

    try {
      const response = await fetch(this.mainPhotoUrlValue, {
        method: "PATCH",
        headers: {
          "X-CSRF-Token": document.querySelector(
            'meta[name="csrf-token"]'
          ).content,
          "Content-Type": "application/json",
          "Accept": "application/json"
        },
        body: JSON.stringify({photo_id: photo.id})
      })

      if (!response.ok || response.redirected) {
        alert(this.mainPhotoFailedValue)
        return
      }

      data = await response.json()
    } catch {
      alert(this.mainPhotoFailedValue)
      return
    }

    const photos = this.photosValue.map(item => ({...item, main: item.id === data.main_photo_id}))

    const mainPhoto = photos.find(item => item.main)
    const otherPhotos = photos.filter(item => !item.main)

    this.photosValue = [mainPhoto, ...otherPhotos].filter(Boolean)
    this.indexValue = 0
    this.showInlinePhoto(0)
  }

  nextInline() {
    this.indexValue = (this.indexValue + 1) % this.photosValue.length
    this.showInlinePhoto(this.indexValue)
  }

  prevInline() {
    this.indexValue = (this.indexValue - 1 + this.photosValue.length) % this.photosValue.length
    this.showInlinePhoto(this.indexValue)
  }

  clickNext() {
    if (this.modeValue !== "inline") return
    this.nextInline()
  }

  setupSwipeInline() {
    let startX = 0

    this.photoContainerTarget.addEventListener("touchstart", e => {
      startX = e.changedTouches[0].screenX
    })

    this.photoContainerTarget.addEventListener("touchend", e => {
      const diff = e.changedTouches[0].screenX - startX
      if (Math.abs(diff) > 40) diff > 0 ? this.prevInline() : this.nextInline()
    })
  }

  /* Long Press (delete) */
  touchStart(event) {
    const wrapper = event.currentTarget
    wrapper.longPressTimer = setTimeout(() => {
      wrapper.classList.add("long-press")
    }, 600)
  }

  touchEnd(event) {
    clearTimeout(event.currentTarget.longPressTimer)
  }

  async remove(event) {
    event.preventDefault()
    event.stopPropagation()

    if (this.submitting) return

    const photoItem = event.currentTarget.closest(".photo-item")
    const url = photoItem.dataset.deleteUrl

    if (!confirm(this.deleteConfirmValue)) return

    try {
      const response = await fetch(url, {
        method: "DELETE",
        headers: {
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
          "Accept": "application/json"
        }
      })

      if (!response.ok || response.redirected) {
        alert(this.deleteFailedValue)
        return
      }
    } catch {
      alert(this.deleteFailedValue)
      return
    }

    photoItem.remove()
    this.clearValidationError()
    this.updatePhotoState()
  }
}
