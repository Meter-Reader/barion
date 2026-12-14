# frozen_string_literal: true

require 'barion/spree/response'
require 'barion/spree/gateway_helpers'
require 'barion/spree/payment_method'
require 'barion/spree/callback_subscriber'

module Barion
  # Optional Spree Commerce 5.x integration namespace.
  module Spree
    def self.install!
      ::Barion::Spree::CallbackSubscriber.subscribe!
      return unless defined?(::Spree::Gateway) && !::Spree::Gateway.const_defined?(:Barion, false)

      ::Spree::Gateway.const_set(:Barion, ::Barion::Spree::PaymentMethod)
    end
  end
end

Barion::Spree.install!
