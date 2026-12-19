class FormulaProductsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_formula_product, only: %i[edit update destroy]

  def index
    @formula_products = current_user.formula_products.ordered
    @formula_category = selected_category

    @color_brands = FormulaProduct.brands_for(@formula_products, "color")
    @oxidant_brands = FormulaProduct.brands_for(@formula_products, "oxidant")
    @additive_brands = FormulaProduct.brands_for(@formula_products, "additive")
    @oxidant_concentrations = FormulaProduct.oxidant_concentrations(@formula_products)
  end

  def new
    @formula_product = current_user.formula_products.build(category: selected_category)
  end

  def create
    @formula_product = current_user.formula_products.build(formula_product_params)

    if @formula_product.save
      respond_to do |format|
        format.html do
          redirect_to formula_products_path(category: @formula_product.category)
        end

        format.json do
          render json: {
            id: @formula_product.id,
            brand: @formula_product.brand,
            unit: @formula_product.unit,
            price_per_unit: @formula_product.price_per_unit
          }
        end
      end
    else
      respond_to do |format|
        format.html { render :new, status: :unprocessable_content }

        format.json do
          render json: {
            errors: @formula_product.errors.full_messages
          }, status: :unprocessable_content
        end
      end
    end
  end

  def edit
  end

  def update
    if @formula_product.update(formula_product_params)
      redirect_to formula_products_path(category: @formula_product.category)
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    category = @formula_product.category
    @formula_product.destroy

    redirect_to formula_products_path(category: category)
  end

  private

  def selected_category
    %w[color oxidant additive].include?(params[:category]) ? params[:category] : "color"
  end

  def set_formula_product
    @formula_product = current_user.formula_products.find(params[:id])
  end

  def formula_product_params
    params.require(:formula_product).permit(
      :category,
      :brand,
      :name,
      :unit,
      :price_per_unit
    )
  end
end
