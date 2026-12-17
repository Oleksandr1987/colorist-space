# frozen_string_literal: true

module Photos
  module Variants
    def self.register(attachable)
      attachable.variant :thumb, resize_to_limit: [ 600, 600 ], saver: { quality: 75 }
      attachable.variant :optimized, resize_to_limit: [ 1280, 1280 ], saver: { quality: 80 }
    end
  end
end
