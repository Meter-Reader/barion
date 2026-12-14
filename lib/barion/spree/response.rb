# frozen_string_literal: true

module Barion
  module Spree
    # Lightweight response object compatible with ActiveMerchant::Billing::Response
    # used when ActiveMerchant is not loaded.
    class Response
      attr_reader :message, :params, :authorization, :avs_result, :cvv_result

      def initialize(success, message, params = {}, options = {})
        @success = success ? true : false
        @message = message
        @params = params.stringify_keys
        @authorization = options[:authorization]
        @avs_result = options[:avs_result] || {}
        @cvv_result = options[:cvv_result] || {}
      end

      def success?
        @success
      end
    end
  end
end
