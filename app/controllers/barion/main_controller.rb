# frozen_string_literal: true

require_dependency 'barion/application_controller'

module Barion
  # Barion engine's main controller to receive callback and redirects
  class MainController < ApplicationController
    def callback
      @payment = ::Barion::Payment.find_by_payment_id(payment_params)
      if @payment.present?
        @payment.refresh_state
        ::ActiveSupport::Notifications.instrument('barion.payment.state_refreshed', payment: @payment)
        head :ok
      else
        head :unprocessable_entity
      end
    end

    def land
      @payment = ::Barion::Payment.find_by_payment_id(payment_params)
      ::ActiveSupport::Notifications.instrument('barion.payment.landed', payment: @payment) if @payment.present?
    end

    private

    def payment_params
      params.require(:paymentId)
    end
  end
end
