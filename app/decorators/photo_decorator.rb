class PhotoDecorator < Draper::Decorator
  delegate_all

  def optimized
    object.variant(:optimized)
  end

  def thumb
    object.variant(:thumb)
  end
end
