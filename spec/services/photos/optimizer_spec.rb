# frozen_string_literal: true

require "rails_helper"
require "vips"
require "tempfile"
require "digest"

RSpec.describe Photos::Optimizer do
  subject(:optimizer) { described_class.new(source) }

  let(:source) { create_image }
  let(:temporary_files) { [] }

  after do
    temporary_files.each(&:close!)
  end

  def temporary_file(extension)
    file = Tempfile.new([ "photo-spec-", extension ])
    file.binmode

    temporary_files << file
    file
  end

  def create_image(width: 2400, height: 1800, extension: ".jpg")
    file = temporary_file(extension)

    image = Vips::Image.black(width, height, bands: 3)
      .new_from_image([ 120, 80, 60 ])
      .copy(interpretation: :srgb)

    image.write_to_file(file.path)

    file.rewind
    file
  end

  def optimize
    result = optimizer.call
    temporary_files << result
    result
  end

  def read_image(file)
    Vips::Image.new_from_file(file.path)
  end

  describe "#call" do
    context "with a valid JPEG image" do
      it "returns a Tempfile" do
        expect(optimize).to be_a(Tempfile)
      end

      it "returns a JPEG image" do
        result = optimize

        expect(Marcel::MimeType.for(Pathname.new(result.path))).to eq("image/jpeg")
      end

      it "returns a non-empty file" do
        expect(File.size(optimize.path)).to be_positive
      end

      it "rewinds the output file" do
        expect(optimize.pos).to eq(0)
      end

      it "does not modify the original file" do
        original_checksum = Digest::SHA256.file(source.path).hexdigest

        optimize

        expect(Digest::SHA256.file(source.path).hexdigest).to eq(original_checksum)
      end

      it "does not close the original file" do
        optimize

        expect(source).not_to be_closed
      end

      it "creates an RGB image" do
        image = read_image(optimize)

        expect(image.bands).to eq(3)
        expect(image.interpretation).to eq(:srgb)
      end
    end

    context "with a large landscape image" do
      let(:source) { create_image(width: 4000, height: 3000) }

      it "resizes the image while preserving its aspect ratio" do
        image = read_image(optimize)

        expect(image.width).to eq(1920)
        expect(image.height).to eq(1440)
      end
    end

    context "with a large portrait image" do
      let(:source) { create_image(width: 3000, height: 4000) }

      it "resizes the image while preserving its aspect ratio" do
        image = read_image(optimize)

        expect(image.width).to eq(1440)
        expect(image.height).to eq(1920)
      end
    end

    context "with a large square image" do
      let(:source) { create_image(width: 3000, height: 3000) }

      it "resizes both dimensions" do
        image = read_image(optimize)

        expect(image.width).to eq(1920)
        expect(image.height).to eq(1920)
      end
    end

    context "with a small image" do
      let(:source) { create_image(width: 640, height: 480) }

      it "does not upscale the image" do
        image = read_image(optimize)

        expect(image.width).to eq(640)
        expect(image.height).to eq(480)
      end
    end

    context "with an image at the maximum dimension" do
      let(:source) { create_image(width: 1920, height: 1080) }

      it "preserves the original dimensions" do
        image = read_image(optimize)

        expect(image.width).to eq(1920)
        expect(image.height).to eq(1080)
      end
    end

    context "with a PNG image" do
      let(:source) { create_image(extension: ".png") }

      it "converts the image to JPEG" do
        result = optimize

        expect(Marcel::MimeType.for(Pathname.new(result.path))).to eq("image/jpeg")
      end
    end

    context "with a WebP image" do
      let(:source) { create_image(extension: ".webp") }

      it "converts the image to JPEG" do
        result = optimize

        expect(Marcel::MimeType.for(Pathname.new(result.path))).to eq("image/jpeg")
      end
    end

    context "with a transparent PNG image" do
      let(:source) do
        file = temporary_file(".png")

        image = Vips::Image.black(100, 100, bands: 4).copy(interpretation: :srgb)

        image.pngsave(file.path)

        file.rewind
        file
      end

      it "removes the alpha channel" do
        image = read_image(optimize)

        expect(image.has_alpha?).to be(false)
        expect(image.bands).to eq(3)
      end

      it "replaces transparency with a white background" do
        image = read_image(optimize)

        expect(image.getpoint(50, 50)).to all(be_within(2).of(255))
      end
    end

    context "with an empty file" do
      let(:source) { temporary_file(".jpg") }

      it "raises InvalidImage" do
        expect { optimizer.call }.to raise_error(described_class::InvalidImage)
      end
    end

    context "with an unsupported file" do
      let(:source) do
        file = temporary_file(".txt")
        file.write("This is not an image")
        file.rewind
        file
      end

      it "raises UnsupportedFormat" do
        expect { optimizer.call }.to raise_error(described_class::UnsupportedFormat)
      end
    end

    context "with a fake JPEG file" do
      let(:source) do
        file = temporary_file(".jpg")
        file.write("This is not a JPEG image")
        file.rewind
        file
      end

      it "raises UnsupportedFormat" do
        expect { optimizer.call }.to raise_error(described_class::UnsupportedFormat)
      end
    end

    context "with a corrupted JPEG image" do
      let(:source) do
        file = temporary_file(".jpg")
        file.write("\xFF\xD8\xFF\xE0".b)
        file.rewind
        file
      end

      it "raises InvalidImage" do
        expect { optimizer.call }.to raise_error(described_class::InvalidImage)
      end
    end

    context "with a file exceeding the maximum size" do
      before do
        stub_const("#{described_class}::MAX_FILE_SIZE", 1)
      end

      it "raises FileTooLarge" do
        expect { optimizer.call }.to raise_error(described_class::FileTooLarge)
      end
    end

    context "with an image exceeding the maximum pixel count" do
      before do
        stub_const("#{described_class}::MAX_PIXELS", 100)
      end

      it "raises ImageTooLarge" do
        expect { optimizer.call }.to raise_error(described_class::ImageTooLarge)
      end
    end

    context "with a nonexistent file" do
      let(:source) do
        file = temporary_file(".jpg")
        File.unlink(file.path)
        file
      end

      it "raises InvalidImage" do
        expect { optimizer.call }.to raise_error(described_class::InvalidImage)
      end
    end

    context "without a file" do
      let(:source) { nil }

      it "raises InvalidImage" do
        expect { optimizer.call }.to raise_error(described_class::InvalidImage)
      end
    end

    context "with an EXIF orientation" do
      let(:source) do
        file = temporary_file(".jpg")

        image = Vips::Image.black(1200, 800, bands: 3)
          .new_from_image([ 120, 80, 60 ])
          .copy(interpretation: :srgb)

        image = image.mutate do |mutable|
          mutable.set_type!(GObject::GINT_TYPE, "orientation", 6)
        end

        image.jpegsave(file.path)

        file.rewind
        file
      end

      it "corrects the image orientation" do
        expect(read_image(source).get("orientation")).to eq(6)

        image = read_image(optimize)

        expect(image.width).to eq(800)
        expect(image.height).to eq(1200)
      end

      it "removes EXIF metadata after rotation" do
        image = read_image(optimize)

        expect(image.get_typeof("exif-data")).to eq(0)
        expect(image.get_typeof("orientation")).to eq(0)
      end
    end

    context "with a colored image" do
      let(:source) { create_image(width: 800, height: 600) }

      it "preserves RGB values within JPEG compression tolerance" do
        original = read_image(source)
        optimized = read_image(optimize)

        original_pixel = original.getpoint(100, 100)
        optimized_pixel = optimized.getpoint(100, 100)

        original_pixel.zip(optimized_pixel).each do |before, after|
          expect(after).to be_within(3).of(before)
        end
      end
    end

    context "with an embedded ICC profile" do
      let(:source) do
        file = temporary_file(".jpg")

        image = Vips::Image.black(800, 600, bands: 3).new_from_image([ 120, 80, 60 ]).copy(interpretation: :srgb)

        image.jpegsave(file.path, profile: "srgb")

        file.rewind
        file
      end

      it "preserves an ICC profile in the optimized image" do
        expect(read_image(source).get_typeof("icc-profile-data")).not_to eq(0)

        image = read_image(optimize)

        expect(image.get_typeof("icc-profile-data")).not_to eq(0)
      end

      it "produces an sRGB image" do
        image = read_image(optimize)

        expect(image.interpretation).to eq(:srgb)
        expect(image.bands).to eq(3)
      end
    end

    context "when JPEG encoding fails" do
      it "removes the temporary output file" do
        source

        output = temporary_file(".jpg")
        output_path = output.path

        image = Vips::Image.black(100, 100, bands: 3)

        allow(Tempfile).to receive(:new).with([ "optimized-photo-", ".jpg" ]).and_return(output)
        allow(image).to receive(:jpegsave).and_raise(Vips::Error, "JPEG encoding failed")

        expect { optimizer.send(:save_image, image) }.to raise_error(Vips::Error, "JPEG encoding failed")
        expect(output).to be_closed
        expect(File.exist?(output_path)).to be(false)
      end
    end

    context "with a multiple-page image" do
      it "raises InvalidImage for multiple pages" do
        source

        image = Vips::Image.black(100, 100, bands: 3)

        image = image.mutate do |mutable|
          mutable.set_type!(GObject::GINT_TYPE, "n-pages", 2)
        end

        allow(Vips::Image).to receive(:new_from_file)
          .with(source.path, access: :sequential, fail_on: :warning)
          .and_return(image)

        expect { optimizer.call }.to raise_error(described_class::InvalidImage)
      end
    end
  end
end
