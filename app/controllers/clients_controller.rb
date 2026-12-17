class ClientsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_client, only: %i[show]
  before_action :set_active_client, only: %i[edit update destroy delete_photo delete_all_photos]

  auto_authorize :client, only: %i[show new create edit update destroy delete_photo delete_all_photos]
  after_action :verify_authorized, only: %i[show new create edit update destroy delete_photo delete_all_photos]

  def index
    @clients = current_user.clients.active.with_phones.alphabetical
  end

  def search
    @clients = current_user.clients.active.with_phones.search_by_name(params[:query]).alphabetical

    render :index
  end

  def show
    @style_appointments = @client.style_appointments
  end

  def new
    @client = current_user.clients.build
  end

  def create
    @client = current_user.clients.build(client_params.except(:photos))

    existing_client =
      Client.find_existing(user: current_user, first_name: @client.first_name, last_name: @client.last_name, phone: @client.phone)

    if existing_client&.archived?
      restore_client(existing_client)
    elsif save_client_with_photos(@client)
      redirect_to @client, notice: t("clients.messages.created")
    else
      render_client_form(:new)
    end
  end

  def edit
  end

  def update
    if save_client_with_photos(@client, attributes: client_params.except(:photos))
      redirect_to @client, notice: t("clients.messages.updated")
    else
      render_client_form(:edit)
    end
  end

  def destroy
    @client.archive!

    redirect_to clients_path, notice: t("clients.messages.archived")
  end

  def duplicates
    term = params[:term].to_s.strip

    if term.length < 2
      return render json: { clients: [], total_count: 0 }
    end

    scope = current_user.clients.active.matching_name_parts(params[:term])

    clients = scope.alphabetical.limit(50).select(:id, :first_name, :last_name, :phone)

    render json: {
      clients: clients.map do |client|
        {
          id: client.id,
          name: client.full_name,
          phone: client.phone,
          url: client_path(client)
        }
      end,
      total_count: scope.count
    }
  end

  def autocomplete
    clients = current_user.clients.active.search_by_name(params[:term])

    render json: clients.select(:id, :first_name, :last_name, :phone)
  end

  def delete_photo
    @client.delete_photo(params[:photo_id])

    redirect_to @client, notice: t("clients.messages.photo_deleted")
  end

  def delete_all_photos
    @client.delete_all_photos

    redirect_to @client, notice: t("clients.messages.all_photos_deleted")
  end

  def make_primary
    @client = current_user.clients.active.find(params[:id])

    @client.make_primary!(params[:phone])

    @client = current_user.clients.active.includes(:client_phones).find(params[:id])

    respond_to do |format|
      format.turbo_stream
    end
  end

  private

  def set_client
    @client = current_user.clients.find(params[:id])
  end

  def set_active_client
    @client = current_user.clients.active.find(params[:id])
  end

  def restore_client(client)
    attributes = client_params.except(:photos).merge(archived_at: nil)

    if save_client_with_photos(client, attributes: attributes, restoring: true)
      redirect_to client, notice: t("clients.messages.restored")
    else
      @client.errors.merge!(client.errors)
      render_client_form(:new)
    end
  end

  def save_client_with_photos(client, attributes: {}, restoring: false)
    files = Array(client_params[:photos]).reject do |file|
      file.nil? || (file.is_a?(String) && file.blank?)
    end

    unless client.check_photo_capacity(files.size)
      client.assign_attributes(attributes)
      return false
    end

    Photos::AttachmentProcessor.new(files).call do |attachables|
      if client.persisted?
        client.with_lock do
          if restoring && !client.archived?
            client.errors.add(:first_name, :client_already_exists)
            next false
          end

          raise ActiveRecord::RecordNotFound if !restoring && client.archived?

          client.assign_attributes(attributes)
          save_client_attachments(client, attachables)
        end
      else
        save_client_attachments(client, attachables)
      end
    end
  rescue Photos::Optimizer::Error
    client.assign_attributes(attributes)
    client.errors.add(:photos, :invalid_upload)
    false
  end

  def save_client_attachments(client, attachables)
    return false unless client.check_photo_capacity(attachables.size)

    client.photos = client.photos.blobs + attachables if attachables.any?

    saved = client.save
    client.attachment_changes.delete("photos") unless saved
    saved
  end

  def render_client_form(template)
    if @client.errors[:photos].present?
      flash.now[:alert] = @client.errors[:photos].to_sentence
    end

    render template, status: :unprocessable_content
  end

  def client_params
    params.require(:client).permit(
      :first_name,
      :last_name,
      :phone,
      :birthday,
      :hair_type,
      :hair_length,
      :hair_structure,
      :hair_density,
      :scalp_condition,
      :hair_damage_level,
      :note,
      photos: [],
      client_phones_attributes: %i[id phone _destroy]
    )
  end
end
