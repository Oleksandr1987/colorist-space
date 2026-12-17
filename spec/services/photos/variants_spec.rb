# frozen_string_literal: true

require "rails_helper"
require "vips"
require "tempfile"

RSpec.describe Photos::Variants do
  let(:client) { create(:client) }
  let(:service_note) { create(:service_note) }
  let(:blob) do
    Tempfile.create([ "photo-variant-", ".jpg" ]) do |source|
      source.binmode
      Vips::Image.black(1920, 960, bands: 3).copy(interpretation: :srgb).jpegsave(source.path, profile: "srgb")
      source.rewind

      ActiveStorage::Blob.create_and_upload!(io: source, filename: "photo.jpg", content_type: "image/jpeg")
    end
  end
  let(:client_photo) { client.photos.attachments.first }
  let(:note_photo) { service_note.photos.attachments.first }

  before do
    client.photos.attach(blob)
    service_note.photos.attach(blob)
  end

  it "uses libvips and tracks processed variants" do
    expect(Rails.application.config.active_storage.variant_processor).to eq(:vips)
    expect(ActiveStorage.track_variants).to be(true)
  end

  it "keeps the existing thumbnail digest in both models" do
    legacy = blob.variant(resize_to_limit: [ 600, 600 ], saver: { quality: 75 })

    expect(client_photo.variant(:thumb).variation.digest).to eq(legacy.variation.digest)
    expect(note_photo.variant(:thumb).variation.digest).to eq(legacy.variation.digest)
  end

  it "keeps the existing optimized digest in both models" do
    legacy = blob.variant(resize_to_limit: [ 1280, 1280 ], saver: { quality: 80 })

    expect(client_photo.variant(:optimized).variation.digest).to eq(legacy.variation.digest)
    expect(note_photo.variant(:optimized).variation.digest).to eq(legacy.variation.digest)
  end

  it "returns lazy variants through the existing decorator methods" do
    decorator = PhotoDecorator.decorate(note_photo)

    expect do
      expect(decorator.thumb.variation.digest).to eq(note_photo.variant(:thumb).variation.digest)
      expect(decorator.optimized.variation.digest).to eq(note_photo.variant(:optimized).variation.digest)
    end.not_to change(ActiveStorage::VariantRecord, :count)
  end

  it "does not create variant records when photos are attached" do
    expect(blob.variant_records.count).to eq(0)
  end

  it "generates the two JPEG derivatives at the expected sizes without modifying the source" do
    original_bytes = blob.download
    thumb = note_photo.variant(:thumb).processed
    optimized = note_photo.variant(:optimized).processed

    thumb_image = Vips::Image.new_from_buffer(thumb.image.download, "")
    optimized_image = Vips::Image.new_from_buffer(optimized.image.download, "")

    expect([ thumb_image.width, thumb_image.height ]).to eq([ 600, 300 ])
    expect([ optimized_image.width, optimized_image.height ]).to eq([ 1280, 640 ])
    expect(thumb.image.blob.content_type).to eq("image/jpeg")
    expect(optimized.image.blob.content_type).to eq("image/jpeg")
    expect(blob.reload.download).to eq(original_bytes)
    expect(thumb_image.get_typeof("icc-profile-data")).not_to eq(0)
    expect(optimized_image.get_typeof("icc-profile-data")).not_to eq(0)
    expect(blob.variant_records.count).to eq(2)
  end

  context "with a legacy PNG" do
    let(:blob) do
      Tempfile.create([ "legacy-photo-", ".png" ]) do |source|
        source.binmode
        Vips::Image.black(100, 80, bands: 4).copy(interpretation: :srgb).pngsave(source.path)
        source.rewind

        ActiveStorage::Blob.create_and_upload!(io: source, filename: "legacy.png", content_type: "image/png")
      end
    end

    it "retains the legacy format and digest without enlarging the source" do
      legacy = blob.variant(resize_to_limit: [ 600, 600 ], saver: { quality: 75 })
      named = note_photo.variant(:thumb)

      expect(named.variation.digest).to eq(legacy.variation.digest)
      expect(named.variation.format).to eq(legacy.variation.format)

      image = Vips::Image.new_from_buffer(named.processed.image.download, "")
      expect([ image.width, image.height ]).to eq([ 100, 80 ])
      expect(image.has_alpha?).to be(true)
    end
  end

  it "reuses a previously processed anonymous variant across both models" do
    legacy = blob.variant(resize_to_limit: [ 600, 600 ], saver: { quality: 75 }).processed

    expect do
      expect(client_photo.variant(:thumb).processed.image.blob.id).to eq(legacy.image.blob.id)
      expect(note_photo.variant(:thumb).processed.image.blob.id).to eq(legacy.image.blob.id)
    end.not_to change(ActiveStorage::VariantRecord, :count)

    expect(blob.variant_records.count).to eq(1)
  end
end
