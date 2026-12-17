require "rails_helper"
require "vips"
require "tempfile"

RSpec.describe "ServiceNotes" do
  include Devise::Test::IntegrationHelpers

  let(:user) { create(:user, :trial) }
  let(:client) { create(:client, user: user) }
  let(:appointment) { create(:appointment, user: user, client: client) }
  let(:service_note) { create(:service_note, client: client, user: user, appointment: appointment) }
  let(:care_product) do
    create(:care_product, user: user, brand: "Londa", name: "Mask", sale_price: 100, purchase_price: 60, stock_quantity: 20)
  end

  before do
    sign_in user, scope: :user
  end

  describe "GET /new" do
    it "renders new service note page" do
      get new_client_service_note_path(client, appointment_id: appointment.id)

      expect(response).to have_http_status(:ok)
    end
  end

  describe "GET /edit" do
    it "renders edit page" do
      get edit_client_service_note_path(client, service_note, locale: I18n.locale)

      expect(response).to have_http_status(:ok)
    end

    it "loads appointment and selected services" do
      service = create(:service, user: user)

      service_note.services << service

      get edit_client_service_note_path(client, service_note, locale: I18n.locale)

      expect(response.body).to include(service.subtype)
    end

    it "builds haircut step in edit flow when empty" do
      service_note = create(:service_note)

      service_note.haircut_steps.destroy_all

      expect(service_note.haircut_steps).to be_empty

      service_note.haircut_steps.build

      expect(service_note.haircut_steps.size).to eq(1)
    end
  end

  describe "photo representations" do
    let(:photo_file) { fixture_file_upload(Rails.root.join("spec/fixtures/files/test_image.jpg"), "image/jpeg") }

    before do
      service_note.photos.attach(photo_file)
    end

    it "renders a thumbnail URL without processing the gallery in the edit request" do
      expect do
        get edit_client_service_note_path(client, service_note)
      end.not_to change(ActiveStorage::VariantRecord, :count)

      expect(response).to have_http_status(:ok)
      image = Nokogiri::HTML(response.body).at_css(".photos-grid img.photo-preview")
      key = service_note.photos.first.variant(:thumb).variation.key

      expect(URI::DEFAULT_PARSER.unescape(URI.parse(image["src"]).path)).to include(key)
      expect(image["loading"]).to eq("lazy")

      expect do
        get URI.parse(image["src"]).path
      end.to change(ActiveStorage::VariantRecord, :count).by(1)

      expect(response).to have_http_status(:redirect)
    end

    it "uses the same optimized variant for the initial image and Stimulus viewer" do
      expect do
        get client_service_note_path(client, service_note)
      end.not_to change(ActiveStorage::VariantRecord, :count)

      expect(response).to have_http_status(:ok)
      html = Nokogiri::HTML(response.body)
      image = html.at_css("img.note-photo")
      viewer = JSON.parse(html.at_css("[data-photo-photos-value]")["data-photo-photos-value"])
      key = service_note.photos.first.variant(:optimized).variation.key

      expect(URI::DEFAULT_PARSER.unescape(URI.parse(image["src"]).path)).to include(key)
      expect(URI.parse(image["src"]).path).to eq(URI.parse(viewer.first.fetch("url")).path)
    end
  end

  describe "POST /service_notes" do
    it "creates a service note" do
      service = create(:service, user: user)

      expect do
        post client_service_notes_path(client), params: { appointment_id: appointment.id,
          service_note: { service_type: "coloring", notes: "Test", service_ids: [ service.id ] }
        }
      end.to change(ServiceNote, :count).by(1)

      expect(response).to redirect_to(edit_client_service_note_path(ServiceNote.last.client, ServiceNote.last, locale: I18n.locale))
    end

    it "creates service note with explicit service_ids" do
      service = create(:service, user: user)

      post client_service_notes_path(client), params: { appointment_id: appointment.id,
        service_note: { service_type: "coloring", notes: "With services", service_ids: [ service.id, service.id ] }
      }

      expect(ServiceNote.last.service_ids).to eq([ service.id ])
    end

    it "copies services from appointment when service_ids missing" do
      service = create(:service, user: user)

      appointment.sync_services_with_prices!([ service.id ])

      post client_service_notes_path(client), params: { appointment_id: appointment.id,
        service_note: { service_type: "coloring", notes: "Copied" }
      }

      expect(ServiceNote.last.service_ids).to eq([ service.id ])
    end

    it "creates service note without services" do
      expect do
        post client_service_notes_path(client), params: { appointment_id: appointment.id,
          service_note: { service_type: "coloring", notes: "Without services" }
        }
      end.to change(ServiceNote, :count).by(1)

      service_note = ServiceNote.last

      expect(service_note.services).to be_empty
      expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
    end

    it "creates service note with blank care_products" do
      service = create(:service, user: user)

      post client_service_notes_path(client), params: { appointment_id: appointment.id,
        service_note: { service_type: "coloring", service_ids: [ service.id ], care_products: "" }
      }

      expect(ServiceNote.last.care_products).to eq([])
    end

    it "parses care_products json and snapshots purchase price on create" do
      service = create(:service, user: user)

      post client_service_notes_path(client), params: { appointment_id: appointment.id,
        service_note: { service_type: "coloring", service_ids: [ service.id ],
          care_products: [ { care_product_id: care_product.id, name: "Wella", price: 100, qty: 2 } ].to_json
        }
      }

      expect(ServiceNote.last.care_products).to eq(
        [ { "brand" => "Londa", "care_product_id" => care_product.id,
            "category"=>"Shampoo", "name" => "Wella", "price" => 100.0, "purchase_price" => 60.0, "qty" => 2
          } ]
      )
    end

    it "handles invalid care_products json" do
      service = create(:service, user: user)

      post client_service_notes_path(client), params: { appointment_id: appointment.id,
        service_note: { service_type: "coloring", service_ids: [ service.id ], care_products: "{invalid-json" }
      }

      expect(ServiceNote.last.care_products).to eq([])
    end

    it "renders new when care product quantity exceeds stock" do
      expect {
        post client_service_notes_path(client), params: { appointment_id: appointment.id,
          service_note: { service_type: "coloring", notes: "Invalid service note",
            care_products: [ { care_product_id: care_product.id, name: "Mask", price: 100, qty: 21 } ].to_json
          }
        }
      }.not_to change(ServiceNote, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "PATCH /service_notes/:id" do
    it "updates service note" do
      patch client_service_note_path(client, service_note), params: { service_note: { notes: "Updated" } }

      expect(service_note.reload.notes).to eq("Updated")
    end

    it "removes all services from service note and appointment" do
      service = create(:service, user: user)

      service_note.services = [ service ]
      service_note.appointment.sync_services_with_prices!([ service.id ])

      patch client_service_note_path(client, service_note), params: { service_note: { service_ids: [] } }

      expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))

      expect(service_note.reload.services).to be_empty
      expect(service_note.appointment.reload.services).to be_empty
    end

    it "updates with unique service_ids" do
      service = create(:service, user: user)

      patch client_service_note_path(client, service_note), params: { service_note: { service_ids: [ service.id, service.id ] } }

      expect(service_note.reload.service_ids).to eq([ service.id ])
    end

    it "updates care_products from json" do
      patch client_service_note_path(client, service_note),
        params: { service_note: { care_products: [ { care_product_id: care_product.id, name: "Shauma", price: 50, qty: 3 } ].to_json } }

      expect(service_note.reload.care_products).to eq(
        [ { "brand" => "Londa", "care_product_id" => care_product.id,
            "category"=>"Shampoo", "name" => "Shauma", "price" => 50.0, "purchase_price" => 60.0, "qty" => 3 } ]
      )
    end

    it "preserves historical purchase price when care product catalog price changes" do
      service_note.update!(
        care_products: [ { "care_product_id" => care_product.id, "name" => "Mask", "price" => 100.0, "purchase_price" => 60.0, "qty" => 2 } ]
      )

      care_product.update!(purchase_price: 80)

      patch client_service_note_path(client, service_note),
        params: { service_note: { care_products: [ { care_product_id: care_product.id, name: "Mask", price: 100, qty: 3 } ].to_json } }

      item = service_note.reload.care_products.first

      expect(item["purchase_price"]).to eq(60.0)
      expect(item["qty"]).to eq(3)
    end

    it "renders edit when care product quantity exceeds stock" do
      original_care_products = service_note.reload.care_products.deep_dup

      patch client_service_note_path(client, service_note), params: {
        service_note: { care_products: [ { care_product_id: care_product.id, name: "Mask", price: 100, qty: 21 } ].to_json }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(service_note.reload.care_products).to eq(original_care_products)
    end
  end

  describe "photo uploads" do
    let(:limit) { Photos::Limits::MAX_ATTACHMENTS }

    def photo_uploads(count)
      Array.new(count) { fixture_file_upload(Rails.root.join("spec/fixtures/files/test_image.jpg"), "image/jpeg") }
    end

    def photo_error(key, **options)
      I18n.t("activerecord.errors.models.service_note.attributes.photos.#{key}", **options)
    end

    def care_items(quantity)
      [ { care_product_id: care_product.id, name: "Mask", price: 100, qty: quantity } ].to_json
    end

    def submitted_photo_error_form_values(html)
      [
        html.at_css('textarea[name="service_note[notes]"]').text.strip,
        html.at_css('textarea[name="service_note[formula_notes]"]').text.strip,
        html.at_css('[data-service-selector-target="hiddenInput"]')["value"],
        html.at_css('[data-wizard-initial-step-value]')["data-wizard-initial-step-value"],
        JSON.parse(html.at_css('input[name="service_note[care_products]"]')["value"]).first["qty"]
      ]
    end

    context "when creating a service note" do
      it "optimizes PNG as JPEG and saves the note, charges and sales" do
        service = create(:service, user: user)
        product = create(:formula_product, user: user)

        Tempfile.create([ "service-note-photo-", ".png" ]) do |source|
          Vips::Image.black(2000, 1000, bands: 3).copy(interpretation: :srgb).pngsave(source.path)
          upload = fixture_file_upload(source.path, "image/png")
          ingredient = { formula_product_id: product.id, kind: "color", shade: "7/1", amount: 10, price: 5 }

          post client_service_notes_path(client), params: { appointment_id: appointment.id,
            service_note: { service_type: "coloring", service_ids: [ service.id ], care_products: care_items(2),
              formula_steps_attributes: [ { section: "roots", formula_ingredients_attributes: [ ingredient ] } ],
              photos: [ upload ] } }
        end

        record = appointment.reload.service_note
        blob = record.photos.first.blob

        expect(response).to have_http_status(:see_other)
        expect(blob.content_type).to eq("image/jpeg")
        expect(blob.filename.extension).to eq("jpg")
        expect(Vips::Image.new_from_buffer(blob.download, "").width).to eq(Photos::Optimizer::MAX_DIMENSION)
        expect(record.formula_charges.sum(:total)).to eq(50)
        expect(record.care_product_sales.first.quantity).to eq(2)
        expect(care_product.reload.stock_quantity).to eq(18)
        expect(appointment.service_ids).to eq([ service.id ])
      end

      it "allows the maximum number of photos, ignoring blank form values" do
        post client_service_notes_path(client), params: { appointment_id: appointment.id,
          service_note: { service_type: "coloring", photos: [ "", *photo_uploads(limit) ] } }

        expect(response).to have_http_status(:see_other)
        expect(appointment.reload.service_note.photos.count).to eq(limit)
      end

      it "rejects too many photos before invoking the optimizer or creating the note" do
        allow(Photos::Optimizer).to receive(:new).and_call_original

        expect do
          post client_service_notes_path(client), params: { appointment_id: appointment.id,
            service_note: { service_type: "coloring", care_products: care_items(2), photos: photo_uploads(limit + 1) } }
        end.not_to change(ServiceNote, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(Photos::Optimizer).not_to have_received(:new)
        expect(care_product.reload.stock_quantity).to eq(20)
        expect(care_product.sales).to be_empty
      end

      it "does not save optimized photos when note validation fails" do
        expect do
          post client_service_notes_path(client), params: { appointment_id: appointment.id,
            service_note: { service_type: "coloring", care_products: care_items(21), photos: photo_uploads(1) } }
        end.not_to change(ActiveStorage::Blob, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(I18n.t("photos.reselect_after_error"))
        expect(appointment.reload.service_note).to be_nil
        expect(care_product.reload.stock_quantity).to eq(20)
      end

      it "does not create a note or sale for a batch containing an invalid image" do
        Tempfile.create([ "invalid-photo-", ".jpg" ]) do |source|
          source.write("Not an image")
          source.flush
          upload = fixture_file_upload(source.path, "image/jpeg")

          expect do
            post client_service_notes_path(client), params: { appointment_id: appointment.id,
              service_note: { service_type: "coloring", care_products: care_items(2), photos: [ *photo_uploads(1), upload ] } }
          end.not_to change(ServiceNote, :count)
        end

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:unsupported_format))
        expect(care_product.reload.stock_quantity).to eq(20)
        expect(care_product.sales).to be_empty
      end
    end

    context "when updating a service note" do
      it "appends photos without changing existing attachments or the main photo" do
        service_note.photos.attach(photo_uploads(limit - 2))
        existing_ids = service_note.photos.attachments.pluck(:id)
        service_note.update!(main_photo_id: existing_ids.first)

        patch client_service_note_path(client, service_note), params: { service_note: { photos: photo_uploads(2) } }

        expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
        expect(service_note.reload.photos.count).to eq(limit)
        expect(service_note.photos.attachments.pluck(:id)).to include(*existing_ids)
        expect(service_note.main_photo_id).to eq(existing_ids.first)
      end

      it "clears appointment services and saves photos in the same update" do
        patch client_service_note_path(client, service_note), params: {
          service_note: { service_ids: [ "" ], notes: "Updated", photos: photo_uploads(1) } }

        expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
        expect(service_note.reload.services).to be_empty
        expect(appointment.reload.services).to be_empty
        expect(service_note.photos.count).to eq(1)
      end

      it "rejects a batch exceeding the remaining capacity without optimizing" do
        service_note.photos.attach(photo_uploads(limit - 1))
        original_notes = service_note.notes
        allow(Photos::Optimizer).to receive(:new).and_call_original

        patch client_service_note_path(client, service_note), params: {
          service_note: { notes: "Updated", care_products: care_items(2), photos: photo_uploads(2) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(Photos::Optimizer).not_to have_received(:new)
        expect(service_note.reload.notes).to eq(original_notes)
        expect(service_note.photos.count).to eq(limit - 1)
        expect(care_product.reload.stock_quantity).to eq(20)
      end

      it "allows updating other fields when the note already has ten photos" do
        service_note.photos.attach(photo_uploads(limit))

        patch client_service_note_path(client, service_note), params: { service_note: { notes: "Updated", photos: [ "" ] } }

        expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
        expect(service_note.reload.notes).to eq("Updated")
        expect(service_note.photos.count).to eq(limit)
      end

      it "allows adding a photo after deleting one from a full note" do
        service_note.photos.attach(photo_uploads(limit))
        deleted_id = service_note.photos.first.id

        delete delete_photo_client_service_note_path(client, service_note, photo_id: deleted_id)
        patch client_service_note_path(client, service_note), params: { service_note: { photos: photo_uploads(1) } }

        expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
        expect(service_note.reload.photos.count).to eq(limit)
        expect(service_note.photos.attachments.pluck(:id)).not_to include(deleted_id)
      end

      it "does not change note, services, sales or charges when a photo is invalid" do
        original_ids = service_note.service_ids
        original_notes = service_note.notes
        new_service = create(:service, user: user)
        step = create(:formula_step, service_note: service_note)
        create(:formula_ingredient, formula_step: step)
        Formulas::SyncCharges.new(service_note: service_note).call
        original_charge_ids = service_note.formula_charges.ids

        Tempfile.create([ "invalid-photo-", ".jpg" ]) do |source|
          source.write("Not an image")
          source.flush

          patch client_service_note_path(client, service_note), params: { service_note: {
            notes: "Updated", service_ids: [ new_service.id ], care_products: care_items(2),
            photos: [ *photo_uploads(1), fixture_file_upload(source.path, "image/jpeg") ] } }
        end

        expect(response).to have_http_status(:unprocessable_content)
        expect(service_note.reload.notes).to eq(original_notes)
        expect(service_note.service_ids).to eq(original_ids)
        expect(appointment.reload.service_ids).to eq(original_ids)
        expect(service_note.formula_charges.ids).to eq(original_charge_ids)
        expect(service_note.photos).not_to be_attached
        expect(service_note.care_product_sales).to be_empty
        expect(care_product.reload.stock_quantity).to eq(20)
      end

      it "rolls back changed service associations when stock validation fails" do
        original_ids = service_note.service_ids
        original_notes = service_note.notes
        new_service = create(:service, user: user)

        patch client_service_note_path(client, service_note), params: { service_note: {
          notes: "Updated", service_ids: [ new_service.id ], care_products: care_items(21), photos: photo_uploads(1) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(service_note.reload.service_ids).to eq(original_ids)
        expect(service_note.notes).to eq(original_notes)
        expect(appointment.reload.service_ids).to eq(original_ids)
        expect(service_note.photos).not_to be_attached
        expect(service_note.care_product_sales).to be_empty
        expect(care_product.reload.stock_quantity).to eq(20)
      end

      it "rolls back photos, services, appointment notes and sales if charge synchronization fails" do
        original_ids = service_note.service_ids
        original_notes = service_note.notes
        new_service = create(:service, user: user)
        synchronizer = instance_double(Formulas::SyncCharges)
        allow(Formulas::SyncCharges).to receive(:new).and_return(synchronizer)
        allow(synchronizer).to receive(:call).and_raise(StandardError, "Charge synchronization failed")

        expect do
          patch client_service_note_path(client, service_note), params: { service_note: {
            notes: "Updated", service_ids: [ new_service.id ], care_products: care_items(2), photos: photo_uploads(1) } }
        end.to raise_error(StandardError, "Charge synchronization failed")

        expect(service_note.reload).to have_attributes(notes: original_notes, service_ids: original_ids)
        expect(appointment.reload.notes).to eq(original_notes)
        expect(appointment.service_ids).to eq(original_ids)
        expect(service_note.photos).not_to be_attached
        expect(service_note.care_product_sales).to be_empty
        expect(service_note.care_product_stock_movements).to be_empty
        expect(care_product.reload.stock_quantity).to eq(20)
      end

      it "rechecks the capacity after another upload fills the last available slot" do
        service_note.photos.attach(photo_uploads(limit - 1))
        original_notes = service_note.notes

        allow(Photos::AttachmentProcessor).to receive(:new).and_wrap_original do |constructor, files|
          ServiceNote.find(service_note.id).photos.attach(photo_uploads(1))
          constructor.call(files)
        end

        patch client_service_note_path(client, service_note), params: { service_note: { notes: "Updated", photos: photo_uploads(1) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(service_note.reload.notes).to eq(original_notes)
        expect(service_note.photos.count).to eq(limit)
      end

      it "returns a Turbo Stream with the saved gallery" do
        expect do
          patch client_service_note_path(client, service_note, format: :turbo_stream),
            params: { service_note: { photos: photo_uploads(1) } }
        end.not_to change(ActiveStorage::VariantRecord, :count)

        expect(response).to have_http_status(:ok)
        expect(response.media_type).to eq(Mime[:turbo_stream].to_s)
        expect(response.body).to include("photos_gallery_service_note_#{service_note.id}")
        expect(service_note.reload.photos.count).to eq(1)
      end

      it "preserves submitted form fields without persisting them on a photo error" do
        original_ids = service_note.service_ids
        original_notes = service_note.notes
        new_service = create(:service, user: user)
        optimizer = instance_double(Photos::Optimizer)
        allow(Photos::Optimizer).to receive(:new).and_return(optimizer)
        allow(optimizer).to receive(:call).and_raise(Photos::Optimizer::ImageTooLarge, "internal error")

        patch client_service_note_path(client, service_note, locale: :uk, format: :turbo_stream),
          params: { service_note: { notes: "Unsaved note", formula_notes: "Unsaved formula",
            service_ids: [ new_service.id ], care_products: care_items(2), photos: photo_uploads(1) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.media_type).to eq("text/html")
        expect(response.body).to include(
          I18n.t("activerecord.errors.models.service_note.attributes.photos.image_too_large",
            locale: :uk, max_pixels: Photos::Optimizer::MAX_PIXELS / 1_000_000),
          I18n.t("photos.reselect_after_error", locale: :uk)
        )
        expect(response.body).not_to include("internal error")

        html = Nokogiri::HTML(response.body)
        expect(submitted_photo_error_form_values(html)).to eq([ "Unsaved note", "Unsaved formula", new_service.id.to_s, "photos", 2 ])

        expect(service_note.reload).to have_attributes(notes: original_notes, service_ids: original_ids)
        expect(service_note.photos).not_to be_attached
        expect(service_note.care_product_sales).to be_empty
      end

      it "returns an HTML validation response for an over-limit Turbo Stream request" do
        patch client_service_note_path(client, service_note, format: :turbo_stream),
          params: { service_note: { photos: photo_uploads(limit + 1) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.media_type).to eq("text/html")
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(service_note.reload.photos).not_to be_attached
      end
    end

    context "when legacy photos already exceed the limit" do
      before do
        original_limit = limit
        stub_const("Photos::Limits::MAX_ATTACHMENTS", original_limit + 1)
        service_note.photos.attach(photo_uploads(original_limit + 1))
        stub_const("Photos::Limits::MAX_ATTACHMENTS", original_limit)
      end

      it "allows editing the note without adding photos" do
        patch client_service_note_path(client, service_note), params: { service_note: { notes: "Updated" } }

        expect(response).to redirect_to(edit_client_service_note_path(client, service_note, locale: I18n.locale))
        expect(service_note.reload.notes).to eq("Updated")
        expect(service_note.photos.count).to eq(limit + 1)
      end

      it "rejects additional photos without deleting old ones" do
        patch client_service_note_path(client, service_note), params: { service_note: { photos: photo_uploads(1) } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(service_note.reload.photos.count).to eq(limit + 1)
      end
    end
  end

  describe "DELETE /service_notes/:id" do
    it "destroys service note" do
      service_note

      expect do
        delete client_service_note_path(client, service_note)
      end.to change(ServiceNote, :count).by(-1)
    end
  end

  describe "PATCH /main_photo" do
    it "sets the selected photo as the main photo" do
      service_note.photos.attach(io: StringIO.new("fake"), filename: "main.jpg", content_type: "image/jpeg")

      photo = service_note.photos.attachments.first

      patch main_photo_client_service_note_path(client, service_note, photo_id: photo.id), as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("main_photo_id" => photo.id)
      expect(service_note.reload.main_photo_id).to eq(photo.id)
    end

    it "returns not found when the photo does not exist" do
      patch main_photo_client_service_note_path(client, service_note, photo_id: 999_999), as: :json

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("error" => I18n.t("photos.not_found"))
      expect(service_note.reload.main_photo_id).to be_nil
    end
  end

  describe "delete_photo" do
     it "returns ok after deleting photo" do
      service_note.photos.attach(io: StringIO.new("fake"), filename: "test.jpg", content_type: "image/jpeg")

      photo = service_note.photos.first

      delete delete_photo_client_service_note_path(client, service_note, photo_id: photo.id)

      expect(response).to have_http_status(:ok)
    end


    it "returns a localized not found error for a missing photo" do
      delete delete_photo_client_service_note_path(client, service_note, photo_id: 999_999, locale: :uk), as: :json

      expect(response).to have_http_status(:not_found)
      expect(response.parsed_body).to eq("error" => I18n.t("photos.not_found", locale: :uk))
    end

    it "clears main_photo_id when deleting the main photo" do
      service_note.photos.attach(io: StringIO.new("fake"), filename: "main.jpg", content_type: "image/jpeg")

      photo = service_note.photos.attachments.first
      service_note.update!(main_photo_id: photo.id)

      delete delete_photo_client_service_note_path(client, service_note, photo_id: photo.id)

      expect(response).to have_http_status(:ok)
      expect(service_note.reload.main_photo_id).to be_nil
      expect(ActiveStorage::Attachment.exists?(photo.id)).to be(false)
    end
  end

  describe "archived client" do
    it "rejects access to editing service notes" do
      service_note
      client.update!(archived_at: Time.current)

      get edit_client_service_note_path(client, service_note)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /attach_photos" do
    it "returns early when photos missing" do
      service = create(:service, user: user)

      post client_service_notes_path(client), params: {
        service_note: { service_type: "coloring", notes: "No photos", service_ids: [ service.id ] },
        appointment_id: appointment.id
      }

      expect(response).to redirect_to(
        edit_client_service_note_path(client, ServiceNote.last, locale: I18n.locale)
      )
    end
  end
end
