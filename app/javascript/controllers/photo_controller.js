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
    "addMore"
  ]

  static values = {
    photos: Array,
    index: Number,
    mode: String,
    mainPhotoUrl: String,
    removeIcon: String,
    removeLabel: String
  }

  connect() {
    this.pendingFiles = []
    this.previewFiles = []

    this.handleSubmitEnd = this.handleSubmitEnd.bind(this)
    this.element.closest("form")?.addEventListener("turbo:submit-end", this.handleSubmitEnd)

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
    this.element.closest("form")?.removeEventListener("turbo:submit-end", this.handleSubmitEnd)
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

  preview(event) {
    const picker = event.currentTarget
    const newFiles = Array.from(picker.files).filter(file => file.type.startsWith("image/"))

    picker.value = ""

    if (newFiles.length === 0) return

    newFiles.forEach(file => {
      this.previewFiles.push({
        id: crypto.randomUUID(),
        file
      })
    })

    this.renderModalPreviews()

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
    if (this.previewFiles.length === 0) {
      this.cancelPreview()
      return
    }

    this.pendingFiles.push(...this.previewFiles)
    this.previewFiles = []

    this.renderModalPreviews()
    this.previewModalTarget.close()

    this.syncInput()
    this.renderPendingPreviews()

    window.dispatchEvent(new CustomEvent("wizard:changed"))
  }

  cancelPreview(event) {
    event?.preventDefault()

    this.previewFiles = []

    this.renderModalPreviews()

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

    this.previewFiles = this.previewFiles.filter(
      preview => preview.id !== id
    )

    this.renderModalPreviews()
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

    files.forEach(({ id, file }) => {
      const item = document.createElement("div")

      item.classList.add("photo-item", "photo-item--pending")
      item.dataset.pendingId = id

      const image = document.createElement("img")

      image.classList.add("photo-preview")
      image.alt = file.name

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

      item.appendChild(image)
      item.appendChild(removeButton)

      grid.appendChild(item)

      const reader = new FileReader()

      reader.addEventListener("load", () => {
        if (!grid.contains(item)) return

        image.src = reader.result
      }, { once: true })

      reader.readAsDataURL(file)
    })
  }

  removePending(event) {
    event.preventDefault()
    event.stopPropagation()

    const item = event.currentTarget.closest(".photo-item--pending")
    const id = item?.dataset.pendingId

    if (!id) return

    this.pendingFiles = this.pendingFiles.filter(pending => pending.id !== id)

    this.syncInput()
    this.renderPendingPreviews()

    window.dispatchEvent(new CustomEvent("wizard:changed"))
  }

  handleSubmitEnd(event) {
    if (!event.detail.success) return

    this.pendingFiles = []

    if (this.hasInputTarget) {
      this.inputTarget.value = ""
    }

    this.pickerTargets.forEach(picker => {
      picker.value = ""
    })

    if (this.hasPreviewGridTarget) {
      this.previewGridTarget.querySelectorAll(".photo-item--pending").forEach(item => item.remove())
    }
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

    if (!response.ok) return

    const data = await response.json()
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

  remove(event) {
    event.preventDefault()
    event.stopPropagation()

    const photoItem = event.currentTarget.closest(".photo-item")
    const url = photoItem.dataset.deleteUrl

    if (!confirm("Delete photo?")) return

    fetch(url, {
      method: "DELETE",
      headers: {
        "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]').content,
        "Accept": "application/json"
      }
    })
      .then(response => {
        if (response.ok) {
          photoItem.remove()
        } else {
          alert("Failed to delete photo")
        }
      })
  }
}
