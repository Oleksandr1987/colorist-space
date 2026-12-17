# frozen_string_literal: true

module Photos
  module UploadErrors
    def self.add(record, error)
      case error
      when Optimizer::UnsupportedFormat
        record.errors.add(:photos, :unsupported_format)
      when Optimizer::FileTooLarge
        record.errors.add(:photos, :file_too_large, max_size: Optimizer::MAX_FILE_SIZE / 1.megabyte)
      when Optimizer::ImageTooLarge
        record.errors.add(:photos, :image_too_large, max_pixels: Optimizer::MAX_PIXELS / 1_000_000)
      else
        record.errors.add(:photos, :invalid_upload)
      end
    end
  end
end
