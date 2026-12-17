require "rails_helper"
require "vips"
require "tempfile"

RSpec.describe "Clients" do
  include Devise::Test::IntegrationHelpers

  let(:user) { create(:user, :trial) }
  let(:client) { create(:client, user: user) }
  let(:file) { fixture_file_upload(Rails.root.join("spec/fixtures/files/test_image.jpg"), "image/jpeg") }

  before do
    sign_in user, scope: :user
  end

  describe "GET /clients" do
    it "returns success" do
      create(:client, user: user)

      get clients_path

      expect(response).to have_http_status(:ok)
    end

    it "does not return archived clients in the clients list" do
      client.update!(archived_at: Time.current)

      get clients_path

      expect(response.body).not_to include(client.full_name)
    end
  end

  describe "GET /clients/search" do
    it "returns filtered clients" do
      matching_client = create(:client, user: user, first_name: "Alex")
      create(:client, user: user, first_name: "John")

      get search_clients_path, params: { query: "alex" }

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(matching_client.first_name)
    end
  end

  describe "GET /clients/:id" do
    it "shows client" do
      get client_path(client)

      expect(response).to have_http_status(:ok)
    end

    it "uses the shared lazy thumbnail in the service history" do
      appointment = create(:appointment, client: client, user: user)
      note = create(:service_note, appointment: appointment, client: client, user: user)
      note.photos.attach(file)

      expect do
        get client_path(client)
      end.not_to change(ActiveStorage::VariantRecord, :count)

      expect(response).to have_http_status(:ok)
      image = Nokogiri::HTML(response.body).at_css("img.style-photo")
      key = note.photos.first.variant(:thumb).variation.key

      expect(URI::DEFAULT_PARSER.unescape(URI.parse(image["src"]).path)).to include(key)
      expect(image["loading"]).to eq("lazy")
    end

    it "shows archived client for historical records" do
      client.update!(archived_at: 1.day.ago)

      get client_path(client)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(client.full_name)
    end
  end

  describe "GET /clients/new" do
    it "renders page" do
      get new_client_path

      expect(response).to have_http_status(:ok)
    end
  end

  describe "GET /clients/:id/edit" do
    it "renders edit page" do
      get edit_client_path(client)

      expect(response).to have_http_status(:ok)
    end

    it "does not allow editing an archived client" do
      client.update!(archived_at: 1.day.ago)

      get edit_client_path(client)

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /clients/autocomplete" do
    it "returns json clients" do
      matching_client = create(:client, user: user, first_name: "Alex")

      get autocomplete_clients_path, params: { term: "alex" }

      json = JSON.parse(response.body)

      expect(json.first["id"]).to eq(matching_client.id)
      expect(json.first["first_name"]).to eq("Alex")
    end
  end

  describe "GET /clients/duplicates" do
    it "returns empty results when search term is shorter than two characters" do
      get duplicates_clients_path, params: { term: " A " }

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq("clients" => [], "total_count" => 0)
    end

    it "returns matching active clients with their details" do
      matching_client = create(:client, user: user, first_name: "Alex", last_name: "Smith")

      get duplicates_clients_path, params: { term: "Alex" }

      json = response.parsed_body

      expect(response).to have_http_status(:ok)
      expect(json["total_count"]).to eq(1)
      expect(json["clients"]).to include(
        "id" => matching_client.id,
        "name" => matching_client.full_name,
        "phone" => matching_client.phone,
        "url" => client_path(matching_client, locale: I18n.locale)
      )
    end

    it "does not include archived clients" do
      create(:client, user: user, first_name: "Alex", last_name: "Smith", archived_at: 1.day.ago)

      get duplicates_clients_path, params: { term: "Alex" }

      expect(response.parsed_body).to eq("clients" => [], "total_count" => 0)
    end

    it "does not include clients belonging to another user" do
      other_user = create(:user)

      create(:client, user: other_user, first_name: "Alex", last_name: "Smith")

      get duplicates_clients_path, params: { term: "Alex" }

      expect(response.parsed_body["total_count"]).to eq(0)
    end

    it "limits results to 50 clients while returning the total count" do
      51.times do |index|
        create(:client, user: user, first_name: "Alex", last_name: "Client#{index}")
      end

      get duplicates_clients_path, params: { term: "Alex" }

      json = response.parsed_body

      expect(json["clients"].size).to eq(50)
      expect(json["total_count"]).to eq(51)
    end
  end

  describe "POST /clients" do
    let!(:archived_client) do
      create(:client, user: user, first_name: "Alex", last_name: "Smith", phone: "+380930000011", archived_at: 1.day.ago)
    end

    it "creates client" do
      params = { client: { first_name: "John", last_name: "Doe", phone: "+380930000999" } }

      expect { post clients_path, params: params }.to change(user.clients, :count).by(1)
      expect(response).to redirect_to(client_url(Client.last, locale: I18n.locale))
    end

    it "renders new when invalid" do
      params = { client: { first_name: "", last_name: "", phone: "" } }

      post clients_path, params: params

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "does not create a duplicate of an active client with reversed name parts" do
      archived_client.update!(archived_at: nil)

      params = { client: { first_name: "Smith Alex", last_name: "", phone: "+380930000099" } }

      expect { post clients_path, params: params }.not_to change(Client, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(archived_client.reload.phone).to eq("+380930000011")
    end

    it "renders new when client with same phone already exists" do
      existing_client = create(:client, user: user, phone: "+380930000999")

      expect {
        post clients_path, params: { client: { first_name: "New", last_name: "Client", phone: "0930000999" } }
      }.not_to change(user.clients, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("activerecord.errors.models.client.attributes.phone.client_already_exists"))
      expect(existing_client.reload.phone).to eq("+380930000999")
    end

    it "restores archived client instead of creating a duplicate" do
      expect {
        post clients_path, params: { client: { first_name: "Alex", last_name: "Smith", phone: "+380930000011" } }
      }.not_to change(Client, :count)

      expect(response).to redirect_to(client_url(archived_client, locale: I18n.locale))
      expect(archived_client.reload).not_to be_archived
    end

    it "restores archived client when the name matches but the phone is different" do
      expect {
        post clients_path, params: { client: { first_name: "Alex", last_name: "Smith", phone: "+380930000099" } }
      }.not_to change(Client, :count)

      expect(response).to redirect_to(client_url(archived_client, locale: I18n.locale))

      archived_client.reload

      expect(archived_client).not_to be_archived
      expect(archived_client.phone).to eq("+380930000099")
    end

    it "renders new when restoring an archived client fails validation" do
      create(:client, user: user, first_name: "Another", last_name: "Client", phone: "+380930000099")

      params = { client: { first_name: "Alex", last_name: "Smith", phone: "+380930000099" } }

      post clients_path, params: params

      expect(response).to have_http_status(:unprocessable_content)
      expect(archived_client.reload).to be_archived
    end

    context "when an archived client has the same normalized name" do
      it "restores an archived client when name parts are reversed" do
        params = { client: { first_name: "Smith Alex", last_name: "", phone: "+380930000099" } }

        expect { post clients_path, params: params }.not_to change(Client, :count)
        expect(response).to redirect_to(client_url(archived_client, locale: I18n.locale))

        archived_client.reload

        expect(archived_client).not_to be_archived
        expect(archived_client.first_name).to eq("Smith Alex")
        expect(archived_client.last_name).to eq("")
        expect(archived_client.phone).to eq("+380930000099")
        expect(archived_client.normalized_name).to eq("alex smith")
      end

      it "restores an archived client when the full name is entered in one field" do
        params = { client: { first_name: "Alex Smith", last_name: "", phone: "+380930000099" } }

        expect { post clients_path, params: params }.not_to change(Client, :count)
        expect(response).to redirect_to(client_url(archived_client, locale: I18n.locale))

        archived_client.reload

        expect(archived_client).not_to be_archived
        expect(archived_client.normalized_name).to eq("alex smith")
      end

      it "restores an archived client regardless of name case" do
        params = { client: { first_name: "ALEX", last_name: "SMITH", phone: "+380930000099" } }

        expect { post clients_path, params: params }.not_to change(Client, :count)
        expect(response).to redirect_to(client_url(archived_client, locale: I18n.locale))

        archived_client.reload

        expect(archived_client).not_to be_archived
        expect(archived_client.normalized_name).to eq("alex smith")
      end
    end

    it "shows a validation error when the normalized full name already exists" do
      archived_client.update!(archived_at: nil)

      params = { client: { first_name: "smith alex", last_name: "", phone: "+380930000099" } }

      expect { post clients_path, params: params }.not_to change(Client, :count)
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("activerecord.errors.models.client.attributes.first_name.client_already_exists"))
    end
  end

  describe "PATCH /clients/:id" do
    it "updates client" do
      patch client_path(client), params: { client: { first_name: "Updated" } }

      expect(response).to redirect_to(client_url(client, locale: I18n.locale))
      expect(client.reload.first_name).to eq("Updated")
    end

    it "renders edit when update invalid" do
      patch client_path(client), params: { client: { first_name: "", last_name: "", phone: "" } }

      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "photo uploads" do
    let(:limit) { Photos::Limits::MAX_ATTACHMENTS }
    let(:new_client_params) { { first_name: "Photo", last_name: "Client", phone: "+380930000999" } }

    def photo_uploads(count)
      Array.new(count) { fixture_file_upload(Rails.root.join("spec/fixtures/files/test_image.jpg"), "image/jpeg") }
    end

    def photo_error(key, **options)
      I18n.t("activerecord.errors.models.client.attributes.photos.#{key}", **options)
    end

    context "when creating a client" do
      it "optimizes a PNG upload and saves it as JPEG" do
        Tempfile.create([ "client-photo-", ".png" ]) do |source|
          Vips::Image.black(2000, 1000, bands: 3).copy(interpretation: :srgb).pngsave(source.path)
          upload = fixture_file_upload(source.path, "image/png")

          post clients_path, params: { client: new_client_params.merge(photos: [ upload ]) }

          record = user.clients.find_by!(phone: new_client_params[:phone])
          blob = record.photos.first.blob
          image = Vips::Image.new_from_buffer(blob.download, "")

          expect(response).to redirect_to(client_url(record, locale: I18n.locale))
          expect(blob.filename.extension).to eq("jpg")
          expect(blob.content_type).to eq("image/jpeg")
          expect(image.width).to eq(Photos::Optimizer::MAX_DIMENSION)
          expect(image.height).to eq(960)
        end
      end

      it "allows exactly the maximum number of photos" do
        post clients_path, params: { client: new_client_params.merge(photos: [ "", *photo_uploads(limit) ]) }

        record = user.clients.find_by!(phone: new_client_params[:phone])

        expect(response).to redirect_to(client_url(record, locale: I18n.locale))
        expect(record.photos.count).to eq(limit)
      end

      it "does not create a client when the image is invalid" do
        Tempfile.create([ "invalid-photo-", ".jpg" ]) do |source|
          source.write("Not an image")
          source.flush
          upload = fixture_file_upload(source.path, "image/jpeg")

          expect do
            post clients_path, params: { client: new_client_params.merge(photos: [ upload ]) }
          end.not_to change(Client, :count)
        end

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:unsupported_format))
      end

      it "renders localized photo errors and retains the entered name on a Turbo request" do
        optimizer = instance_double(Photos::Optimizer)
        allow(Photos::Optimizer).to receive(:new).and_return(optimizer)
        allow(optimizer).to receive(:call).and_raise(Photos::Optimizer::FileTooLarge, "internal error")

        post clients_path(locale: :uk, format: :turbo_stream),
          params: { client: new_client_params.merge(photos: [ file ]) }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.media_type).to eq("text/html")
        expect(response.body).to include(I18n.t("activerecord.errors.models.client.attributes.photos.file_too_large",
          locale: :uk, max_size: Photos::Optimizer::MAX_FILE_SIZE / 1.megabyte))
        expect(response.body).to include(I18n.t("photos.reselect_after_error", locale: :uk))
        expect(response.body).not_to include("internal error")
        expect(Nokogiri::HTML(response.body).at_css("#c_f_1")["value"]).to eq(new_client_params[:first_name])
      end

      it "rejects too many photos without invoking the optimizer or saving the client" do
        allow(Photos::Optimizer).to receive(:new).and_call_original

        expect do
          post clients_path, params: { client: new_client_params.merge(photos: photo_uploads(limit + 1)) }
        end.not_to change(Client, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(Photos::Optimizer).not_to have_received(:new)
      end
    end

    context "when updating a client" do
      it "appends new photos while preserving existing attachment IDs" do
        client.photos.attach(photo_uploads(limit - 2))
        existing_ids = client.photos.attachments.pluck(:id)

        patch client_path(client), params: { client: { first_name: "Updated", photos: photo_uploads(2) } }

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload.first_name).to eq("Updated")
        expect(client.photos.count).to eq(limit)
        expect(client.photos.attachments.pluck(:id)).to include(*existing_ids)
      end

      it "rejects a batch that exceeds the remaining capacity before optimization" do
        client.photos.attach(photo_uploads(limit - 2))
        original_name = client.first_name
        allow(Photos::Optimizer).to receive(:new).and_call_original

        expect do
          patch client_path(client), params: { client: { first_name: "Updated", photos: photo_uploads(3) } }
        end.not_to change(ActiveStorage::Blob, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(client.reload.first_name).to eq(original_name)
        expect(client.photos.count).to eq(limit - 2)
        expect(Photos::Optimizer).not_to have_received(:new)
      end

      it "rejects adding one photo to a full profile" do
        client.photos.attach(photo_uploads(limit))

        patch client_path(client), params: { client: { photos: [ file ] } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(client.reload.photos.count).to eq(limit)
      end

      it "allows editing a full profile without uploading photos" do
        client.photos.attach(photo_uploads(limit))

        patch client_path(client), params: { client: { first_name: "Updated", photos: [ "" ] } }

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload.first_name).to eq("Updated")
        expect(client.photos.count).to eq(limit)
      end

      it "allows adding a photo after removing one from a full profile" do
        client.photos.attach(photo_uploads(limit))
        photo_id = client.photos.first.id

        delete delete_photo_client_path(client, photo_id: photo_id)
        patch client_path(client), params: { client: { photos: [ file ] } }

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload.photos.count).to eq(limit)
        expect(client.photos.attachments.pluck(:id)).not_to include(photo_id)
      end

      it "does not persist photos when client attributes are invalid" do
        client.photos.attach(file)

        expect do
          patch client_path(client), params: { client: { first_name: "", photos: photo_uploads(1) } }
        end.not_to change(ActiveStorage::Blob, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(client.reload.photos.count).to eq(1)
        expect(client.first_name).to be_present
      end

      it "does not persist any part of a batch containing an invalid image" do
        client.photos.attach(file)
        original_name = client.first_name

        Tempfile.create([ "invalid-photo-", ".jpg" ]) do |source|
          source.write("Not an image")
          source.flush
          invalid_upload = fixture_file_upload(source.path, "image/jpeg")

          expect do
            patch client_path(client), params: { client: { first_name: "Updated", photos: [ *photo_uploads(1), invalid_upload ] } }
          end.not_to change(ActiveStorage::Blob, :count)
        end

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:unsupported_format))
        expect(client.reload.first_name).to eq(original_name)
        expect(client.photos.count).to eq(1)
      end

      it "rechecks the limit after another upload fills the remaining capacity" do
        client.photos.attach(photo_uploads(limit - 1))
        original_name = client.first_name

        allow(Photos::AttachmentProcessor).to receive(:new).and_wrap_original do |constructor, files|
          Client.find(client.id).photos.attach(photo_uploads(1))
          constructor.call(files)
        end

        patch client_path(client), params: { client: { first_name: "Updated", photos: [ file ] } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(client.reload.first_name).to eq(original_name)
        expect(client.photos.count).to eq(limit)
      end
    end

    context "when restoring an archived client" do
      let(:restore_params) { { first_name: client.first_name, last_name: client.last_name, phone: client.phone } }

      before { client.update!(archived_at: 1.day.ago) }

      it "restores the client and appends photos up to the limit" do
        client.photos.attach(photo_uploads(limit - 1))
        existing_ids = client.photos.attachments.pluck(:id)

        expect do
          post clients_path, params: { client: restore_params.merge(photos: [ file ]) }
        end.not_to change(Client, :count)

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload).not_to be_archived
        expect(client.photos.count).to eq(limit)
        expect(client.photos.attachments.pluck(:id)).to include(*existing_ids)
      end

      it "keeps the client archived if optimization fails" do
        client.photos.attach(file)
        Tempfile.create([ "invalid-photo-", ".jpg" ]) do |source|
          source.write("Not an image")
          source.flush
          upload = fixture_file_upload(source.path, "image/jpeg")

          post clients_path, params: { client: restore_params.merge(photos: [ upload ]) }
        end

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:unsupported_format))
        expect(client.reload).to be_archived
        expect(client.photos.count).to eq(1)
      end

      it "keeps the client archived if the upload exceeds the limit" do
        client.photos.attach(photo_uploads(limit))

        post clients_path, params: { client: restore_params.merge(photos: [ file ]) }

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(photo_error(:too_many, count: limit))
        expect(client.reload).to be_archived
        expect(client.photos.count).to eq(limit)
      end
    end

    context "when existing photos already exceed the limit" do
      before do
        original_limit = limit
        stub_const("Photos::Limits::MAX_ATTACHMENTS", original_limit + 1)
        client.photos.attach(photo_uploads(original_limit + 1))
        stub_const("Photos::Limits::MAX_ATTACHMENTS", original_limit)
      end

      it "allows updating the profile without adding photos" do
        patch client_path(client), params: { client: { first_name: "Updated" } }

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload.first_name).to eq("Updated")
        expect(client.photos.count).to eq(limit + 1)
      end

      it "allows restoring a legacy client without adding photos" do
        client.update!(archived_at: 1.day.ago)
        attributes = { first_name: client.first_name, last_name: client.last_name, phone: client.phone }

        post clients_path, params: { client: attributes }

        expect(response).to redirect_to(client_url(client, locale: I18n.locale))
        expect(client.reload).not_to be_archived
        expect(client.photos.count).to eq(limit + 1)
      end

      it "rejects new photos without deleting the existing ones" do
        patch client_path(client), params: { client: { photos: [ file ] } }

        expect(response).to have_http_status(:unprocessable_content)
        expect(client.reload.photos.count).to eq(limit + 1)
      end
    end
  end

  describe "PATCH /clients/:id/make_primary" do
    it "marks phone as primary" do
      allow(client).to receive(:make_primary!).with("+380111111111")

      patch make_primary_client_path(client, format: :turbo_stream), params: { phone: "+380111111111" }

      expect(response).to have_http_status(:ok)
    end
  end

  describe "DELETE /clients/:id" do
    let!(:past_appointment) { create(:appointment, user: user, client: client, appointment_date: 1.day.ago) }
    let!(:future_appointment) { create(:appointment, user: user, client: client, appointment_date: 1.day.from_now) }

    it "archives client, preserves history and removes future appointments" do
      expect { delete client_path(client) }.not_to change(Client, :count)
      expect(response).to redirect_to(clients_url(locale: I18n.locale))
      expect(client.reload).to be_archived
      expect(Appointment.exists?(past_appointment.id)).to be(true)
      expect(Appointment.exists?(future_appointment.id)).to be(false)
    end
  end

  describe "DELETE /clients/:id/delete_photo" do
    it "removes a photo" do
      client.photos.attach(file)

      photo_id = client.photos.first.id

      delete delete_photo_client_path(client, photo_id: photo_id)

      expect(response).to redirect_to(client_url(client, locale: I18n.locale))
    end
  end

  describe "DELETE /clients/:id/delete_all_photos" do
    it "removes all photos" do
      client.photos.attach(file)

      delete delete_all_photos_client_path(client)

      expect(response).to redirect_to(client_url(client, locale: I18n.locale))
    end
  end
end
