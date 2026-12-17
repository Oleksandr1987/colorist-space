# frozen_string_literal: true

require "rails_helper"
require "vips"
require "tempfile"

RSpec.describe Photos::AttachmentProcessor do
  subject(:processor) { described_class.new(files) }

  let(:files) { [ upload ] }
  let(:upload) { create_upload(filename: "hair.color.PNG") }
  let(:temporary_files) { [] }

  after do
    temporary_files.each(&:close!)
  end

  def temporary_file(extension)
    file = Tempfile.new([ "attachment-processor-spec-", extension ])
    file.binmode

    temporary_files << file
    file
  end

  def create_upload(filename:, content_type: "image/png", empty: false)
    source = temporary_file(".png")

    unless empty
      image = Vips::Image.black(64, 48, bands: 3)
        .new_from_image([ 120, 80, 60 ])
        .copy(interpretation: :srgb)

      image.pngsave(source.path)
    end

    source.rewind

    ActionDispatch::Http::UploadedFile.new(
      tempfile: source,
      filename: filename,
      type: content_type
    )
  end

  describe "#call" do
    it "yields an Active Storage attachable containing an open, optimized JPEG" do
      processor.call do |attachables|
        expect(attachables.size).to eq(1)

        attachable = attachables.first
        io = attachable.fetch(:io)

        expect(attachable).to include(filename: "hair.color.jpg", content_type: "image/jpeg", identify: false)
        expect(io).to be_a(Tempfile)
        expect(io).not_to be_closed
        expect(io.pos).to eq(0)
        expect(Marcel::MimeType.for(Pathname.new(io.path))).to eq("image/jpeg")
      end
    end

    it "returns the result of the block" do
      expect(processor.call { :saved }).to eq(:saved)
    end

    it "closes and removes the optimized file when the block finishes" do
      io = path = nil

      processor.call do |attachables|
        io = attachables.first.fetch(:io)
        path = io.path

        expect(File.exist?(path)).to be(true)
      end

      expect(io).to be_closed
      expect(File.exist?(path)).to be(false)
    end

    it "does not close, delete or modify the original upload" do
      original_path = upload.path
      original_bytes = File.binread(original_path)

      processor.call { nil }

      expect(upload.tempfile).not_to be_closed
      expect(File.binread(original_path)).to eq(original_bytes)
    end

    it "requires a block" do
      expect { processor.call }.to raise_error(ArgumentError, "A block is required")
    end

    context "with multiple uploads" do
      let(:another_upload) { create_upload(filename: "after.png") }
      let(:files) { [ upload, another_upload ] }

      it "yields all attachables in the original order and removes their files afterwards" do
        ios = paths = nil

        processor.call do |attachables|
          expect(attachables.pluck(:filename)).to eq([ "hair.color.jpg", "after.jpg" ])

          ios = attachables.pluck(:io)
          paths = ios.map(&:path)

          expect(ios).to all(satisfy { |io| !io.closed? })
          expect(paths).to all(satisfy { |path| File.exist?(path) })
        end

        expect(ios).to all(be_closed)
        expect(paths).to all(satisfy { |path| !File.exist?(path) })
      end
    end

    context "with a single upload instead of an array" do
      let(:files) { upload }

      it "yields one attachable" do
        processor.call do |attachables|
          expect(attachables.size).to eq(1)
        end
      end
    end

    context "without uploads" do
      let(:files) { nil }

      it "yields an empty array" do
        processor.call do |attachables|
          expect(attachables).to eq([])
        end
      end
    end

    context "with an empty array" do
      let(:files) { [] }

      it "yields an empty array" do
        processor.call do |attachables|
          expect(attachables).to eq([])
        end
      end
    end

    context "with blank form values" do
      let(:files) { [ "", nil, " ", upload ] }

      it "ignores only blank form values" do
        processor.call do |attachables|
          expect(attachables.size).to eq(1)
          expect(attachables.first[:filename]).to eq("hair.color.jpg")
        end
      end
    end

    context "with a misleading declared content type" do
      let(:upload) { create_upload(filename: "hair.png", content_type: "application/octet-stream") }

      it "uses the optimizer output type rather than the uploaded content type" do
        processor.call do |attachables|
          expect(attachables.first[:content_type]).to eq("image/jpeg")
          expect(Marcel::MimeType.for(Pathname.new(attachables.first[:io].path))).to eq("image/jpeg")
        end
      end
    end

    context "with a filename without an extension" do
      let(:upload) { create_upload(filename: "photo") }

      it "adds the JPEG extension" do
        processor.call do |attachables|
          expect(attachables.first[:filename]).to eq("photo.jpg")
        end
      end
    end

    context "with an empty uploaded file" do
      let(:upload) { create_upload(filename: "empty.png", empty: true) }

      it "propagates InvalidImage instead of treating the upload as blank" do
        expect { processor.call { nil } }.to raise_error(Photos::Optimizer::InvalidImage)
      end
    end

    context "with a non-upload value" do
      let(:files) { [ "signed-blob-id" ] }

      it "does not allow bypassing the optimizer" do
        expect { processor.call { nil } }.to raise_error(Photos::Optimizer::InvalidImage)
      end
    end

    context "when optimization fails" do
      [
        Photos::Optimizer::UnsupportedFormat,
        Photos::Optimizer::FileTooLarge,
        Photos::Optimizer::ImageTooLarge,
        Photos::Optimizer::InvalidImage
      ].each do |error_class|
        it "propagates #{error_class.name.demodulize} without calling the block" do
          optimizer = instance_double(Photos::Optimizer)
          allow(Photos::Optimizer).to receive(:new).with(upload).and_return(optimizer)
          allow(optimizer).to receive(:call).and_raise(error_class, "Optimization failed")

          called = false

          expect do
            processor.call { called = true }
          end.to raise_error(error_class, "Optimization failed")

          expect(called).to be(false)
        end
      end
    end

    context "when a later upload fails" do
      let(:invalid_upload) { create_upload(filename: "empty.png", empty: true) }
      let(:files) { [ upload, invalid_upload ] }

      it "removes the earlier optimized file and does not yield a partial batch" do
        output = temporary_file(".jpg")
        path = output.path
        optimizer = instance_double(Photos::Optimizer, call: output)

        allow(Photos::Optimizer).to receive(:new).and_call_original
        allow(Photos::Optimizer).to receive(:new).with(upload).and_return(optimizer)

        called = false

        expect do
          processor.call { called = true }
        end.to raise_error(Photos::Optimizer::InvalidImage)

        expect(called).to be(false)
        expect(output).to be_closed
        expect(File.exist?(path)).to be(false)
        expect(upload.tempfile).not_to be_closed
        expect(invalid_upload.tempfile).not_to be_closed
      end
    end

    context "when the caller raises an error" do
      let(:another_upload) { create_upload(filename: "after.png") }
      let(:files) { [ upload, another_upload ] }

      it "removes every optimized file and propagates the original error" do
        ios = paths = nil

        expect do
          processor.call do |attachables|
            ios = attachables.pluck(:io)
            paths = ios.map(&:path)

            raise StandardError, "Save failed"
          end
        end.to raise_error(StandardError, "Save failed")

        expect(ios).to all(be_closed)
        expect(paths).to all(satisfy { |path| !File.exist?(path) })
      end
    end
  end
end
