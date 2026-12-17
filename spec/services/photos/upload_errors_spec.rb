# frozen_string_literal: true

require "rails_helper"

RSpec.describe Photos::UploadErrors do
  [ Client, ServiceNote ].each do |model|
    %i[uk en].each do |locale|
      context "with #{model.name} in #{locale}" do
        let(:record) { model.new }

        around do |example|
          I18n.with_locale(locale) { example.run }
        end

        {
          Photos::Optimizer::UnsupportedFormat => [ :unsupported_format, {} ],
          Photos::Optimizer::FileTooLarge => [ :file_too_large, { max_size: Photos::Optimizer::MAX_FILE_SIZE / 1.megabyte } ],
          Photos::Optimizer::ImageTooLarge => [ :image_too_large, { max_pixels: Photos::Optimizer::MAX_PIXELS / 1_000_000 } ],
          Photos::Optimizer::InvalidImage => [ :invalid_upload, {} ],
          Photos::Optimizer::Error => [ :invalid_upload, {} ]
        }.each do |error_class, (key, options)|
          it "maps #{error_class.name} to #{key}" do
            described_class.add(record, error_class.new("private decoder details"))

            translation_key = "activerecord.errors.models.#{model.model_name.i18n_key}.attributes.photos.#{key}"
            expected = I18n.t(translation_key, **options, raise: true)

            expect(record.errors.of_kind?(:photos, key)).to be(true)
            expect(record.errors[:photos]).to eq([ expected ])
            expect(record.errors[:photos].join).not_to include("private decoder details")
          end
        end
      end
    end
  end
end
