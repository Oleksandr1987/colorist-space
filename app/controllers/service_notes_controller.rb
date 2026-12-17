class ServiceNotesController < ApplicationController
  before_action :authenticate_user!
  before_action :set_client
  before_action :ensure_active_client!, except: %i[show]
  before_action :set_service_note,
              only: %i[show edit update destroy delete_photo main_photo]

  def show; end

  def new
    @appointment = current_user.appointments.where(client_id: @client.id).find(params[:appointment_id])

    if (service_note = @appointment.service_note)
      return redirect_to edit_client_service_note_path(@client, service_note, step: params[:step])
    end

    @service_note = @client.service_notes.build(user: current_user, appointment: @appointment)
    @selected_service_ids = @appointment.service_ids
  end

  def create
    service_ids = params[:service_note][:service_ids]&.uniq

    @service_note =
      @client.service_notes.build(
        service_note_params.except(:photos).merge(user: current_user, care_products: parse_care_products)
      )

    # :nocov:
    if params[:appointment_id].present?
      # :nocov:
      @service_note.appointment = current_user.appointments.where(client_id: @client.id).find(params[:appointment_id])
    end

    if service_ids.present?
      @service_note.service_ids = service_ids
    # :nocov:
    elsif @service_note.appointment.present?
      # :nocov:
      @service_note.service_ids = @service_note.appointment.service_ids
    end

    saved = save_with_photos do |attachables|
      persist_service_note(attachables)
    end

    if saved
      redirect_to edit_client_service_note_path(@client, @service_note, step: params[:step]), status: :see_other
    else
      @appointment = @service_note.appointment
      @selected_service_ids = @service_note.service_ids

      render :new, formats: [ :html ], status: :unprocessable_content
    end
  end

  def edit
    @appointment = @service_note.appointment
    @selected_service_ids = @service_note.service_ids
  end

  def update
    saved = save_with_photos do |attachables|
      assign_update_attributes

      clear_services = params[:service_note].key?("service_ids") && @selected_service_ids.empty?
      persist_service_note(attachables, clear_services: clear_services)
    end

    if saved
      respond_to do |format|
        format.turbo_stream

        format.html do
          redirect_to edit_client_service_note_path(@client, @service_note)
        end
      end
    else
      @appointment = @service_note.appointment
      assign_update_attributes(persist_services: false) if @selected_service_ids.nil?

      render :edit, formats: [ :html ], status: :unprocessable_content
    end
  end

  def destroy
    ServiceNote.transaction do
      CareProducts::CancelServiceNoteSales.new(service_note: @service_note).call

      @service_note.destroy!
    end

    redirect_to client_path(@client),
      notice: t("service_notes.messages.deleted")
  end

  def main_photo
    photo = @service_note.photos.attachments.find_by(id: params[:photo_id])

    unless photo
      return render json: { error: t("photos.not_found") }, status: :not_found
    end

    @service_note.update!(main_photo_id: photo.id)

    render json: { main_photo_id: photo.id }
  end

  def delete_photo
    photo = @service_note.photos.attachments.find_by(id: params[:photo_id])

    unless photo
      return render json: { error: t("photos.not_found") }, status: :not_found
    end

    if @service_note.main_photo_id == photo.id
      @service_note.update_column(:main_photo_id, nil)
    end

    photo.purge

    head :ok
  end

  private

  def set_client
    @client =current_user.clients.find(params[:client_id])
  end

  def set_service_note
    @service_note = @client.service_notes.find(params[:id])
  end

  def ensure_active_client!
    raise ActiveRecord::RecordNotFound if @client.archived?
  end

  def service_note_params
    params.require(:service_note).permit(
      :service_type,
      :notes,
      :haircut_notes,
      :formula_notes,
      :price,
      :care_products,
      photos: [],
      service_ids: [],
      haircut_steps_attributes: [
        :id,
        :zone,
        :instrument,
        :parting,
        :elevation,
        :cut_type,
        :notes,
        :_destroy
      ],
      formula_steps_attributes: [
        :id,
        :section,
        :oxidant,
        :time,
        :_destroy,
        formula_ingredients_attributes: [
          :id,
          :shade,
          :brand,
          :amount,
          :formula_product_id,
          :price,
          :kind,
          :_destroy
        ]
      ]
    )
  end

  def parse_care_products
    value = params.dig(:service_note, :care_products)

    return [] if value.blank?

    items = JSON.parse(value)

    return [] unless items.is_a?(Array)

    existing_products =
      Array(@service_note&.care_products).index_by do |item|
        item["care_product_id"].to_s
      end

    items.filter_map do |item|
      next unless item.is_a?(Hash)

      product = current_user.care_products.find_by(id: item["care_product_id"])

      next unless product

      existing_item = existing_products[product.id.to_s]

      purchase_price = existing_item&.key?("purchase_price") ? existing_item["purchase_price"] : product.purchase_price

      {
        "care_product_id" => product.id,
        "brand" => existing_item&.dig("brand").presence || product.brand,
        "category" => existing_item&.dig("category").presence || product.category,
        "name" => existing_item&.dig("name").presence || item["name"].presence || product.display_name,
        "price" => item["price"].to_f,
        "purchase_price" => purchase_price.to_f,
        "qty" => item["qty"].to_i
      }
    end
  rescue JSON::ParserError
    []
  end

  def assign_update_attributes(persist_services: true)
    @selected_service_ids =
      if params[:service_note].key?("service_ids")
        Array(params[:service_note][:service_ids]).compact_blank.uniq
      else
        @service_note.service_ids
      end

    care_products = params[:service_note].key?("care_products") ? parse_care_products : @service_note.care_products

    attributes = service_note_params.except(:photos, :service_ids, :care_products)

    # Association IDs write join records for persisted notes; only assign them
    # inside the existing transaction, never while preparing a failed form.
    attributes[:service_ids] = @selected_service_ids if persist_services
    attributes[:care_products] = care_products

    @service_note.assign_attributes(attributes)
  end

  def save_with_photos
    files = Array(service_note_params[:photos]).reject do |file|
      file.nil? || (file.is_a?(String) && file.blank?)
    end

    @photos_need_reselection = files.any?

    return false unless @service_note.check_photo_capacity(files.size)

    Photos::AttachmentProcessor.new(files).call do |attachables|
      if @service_note.persisted?
        @service_note.with_lock(requires_new: true) do
          next false unless @service_note.check_photo_capacity(attachables.size)

          yield attachables
        end
      else
        ServiceNote.transaction(requires_new: true) do
          yield attachables
        end
      end
    end
  rescue Photos::Optimizer::Error => error
    Photos::UploadErrors.add(@service_note, error)
    false
  end

  def persist_service_note(attachables, clear_services: false)
    @service_note.photos = @service_note.photos.blobs + attachables if attachables.any?

    unless @service_note.save
      @service_note.attachment_changes.delete("photos")
      raise ActiveRecord::Rollback
    end

    if clear_services
      @service_note.appointment.sync_services_with_prices!([])
    end

    Formulas::SyncCharges.new(service_note: @service_note).call

    true
  end
end
