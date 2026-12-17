# frozen_string_literal: true

module Photos
  class AttachmentProcessor
    def initialize(files)
      @files = (files.is_a?(Array) ? files : [ files ]).reject do |file|
        file.nil? || (file.is_a?(String) && file.blank?)
      end
    end

    # The block must include the outermost transaction's commit: Active Storage
    # uploads the IO objects after commit. Do not retain them beyond this block.
    def call
      temporary_files = []

      raise ArgumentError, "A block is required" unless block_given?

      attachables = files.map do |file|
        unless file.respond_to?(:original_filename)
          raise Optimizer::InvalidImage, "Invalid photo upload"
        end

        output = Optimizer.new(file).call
        temporary_files << output

        {
          io: output,
          filename: jpeg_filename(file),
          content_type: "image/jpeg",
          identify: false
        }
      end

      yield attachables
    ensure
      temporary_files.each(&:close!)
    end

    private

    attr_reader :files

    def jpeg_filename(file)
      name = File.basename(file.original_filename.to_s, ".*").presence || "photo"

      "#{name}.jpg"
    end
  end
end
