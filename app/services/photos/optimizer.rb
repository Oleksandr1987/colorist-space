# frozen_string_literal: true

require "vips"
require "tempfile"

module Photos
  class Optimizer
    MAX_FILE_SIZE = 25 * 1024 * 1024
    MAX_PIXELS = 64_000_000
    MAX_DIMENSION = 1920
    JPEG_QUALITY = 88

    # VIPS_FOREIGN_KEEP_ICC
    KEEP_ICC = 1 << 3

    ALLOWED_CONTENT_TYPES = %w[
      image/jpeg
      image/png
      image/webp
      image/heic
      image/heif
    ].freeze

    class Error < StandardError; end
    class UnsupportedFormat < Error; end
    class FileTooLarge < Error; end
    class ImageTooLarge < Error; end
    class InvalidImage < Error; end

    def initialize(file)
      @file = file
    end

    def call
      validate_file!

      image = load_image
      validate_image!(image)

      image = image.autorot
      image = convert_to_srgb(image)
      image = flatten_image(image)
      image = resize_image(image)

      save_image(image)
    rescue Vips::Error => e
      raise InvalidImage, e.message
    end

    private

    attr_reader :file

    def validate_file!
      unless file.respond_to?(:path) && File.file?(file.path)
        raise InvalidImage, "Invalid image file"
      end

      size = File.size(file.path)

      if size.zero?
        raise InvalidImage, "Empty image file"
      end

      if size > MAX_FILE_SIZE
        raise FileTooLarge, "Image exceeds maximum file size"
      end

      content_type = Marcel::MimeType.for(Pathname.new(file.path))

      unless ALLOWED_CONTENT_TYPES.include?(content_type)
        raise UnsupportedFormat, "Unsupported image format"
      end
    end

    def load_image
      Vips::Image.new_from_file(
        file.path,
        access: :sequential,
        fail_on: :warning
      )
    end

    def validate_image!(image)
      if image.width * image.height > MAX_PIXELS
        raise ImageTooLarge, "Image exceeds maximum pixel count"
      end

      if image.get_typeof("n-pages") != 0 &&
          image.get("n-pages") > 1
        raise InvalidImage, "Multiple-page images are not supported"
      end
    end

    def convert_to_srgb(image)
      if image.get_typeof("icc-profile-data") != 0
        image.icc_transform(
          "srgb",
          embedded: true,
          intent: :relative
        )
      else
        image.colourspace(:srgb)
      end
    end

    def flatten_image(image)
      return image unless image.has_alpha?

      image.flatten(background: [ 255, 255, 255 ])
    end

    def resize_image(image)
      longest_side = [ image.width, image.height ].max

      return image if longest_side <= MAX_DIMENSION

      scale = MAX_DIMENSION.to_f / longest_side

      image.resize(scale)
    end

    def save_image(image)
      output = Tempfile.new([ "optimized-photo-", ".jpg" ])
      output.binmode

      image.jpegsave(
        output.path,
        Q: JPEG_QUALITY,
        optimize_coding: true,
        subsample_mode: :off,
        keep: KEEP_ICC
      )

      output.rewind
      output
    rescue StandardError
      output&.close!
      raise
    end
  end
end
