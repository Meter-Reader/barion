# frozen_string_literal: true

module Barion
  # Optional Spree Commerce 5.x integration namespace.
  module Spree
    base_class = defined?(::Spree::PaymentMethod) ? ::Spree::PaymentMethod : Object

    # Spree 5.x PaymentMethod adapter for Barion Smart Gateway.
    # Supports per-store preferences, immediate/reservation payments, capture, refund, and void.
    class PaymentMethod < base_class
      include ::Barion::Spree::GatewayHelpers

      if respond_to?(:preference)
        preference :poskey, :string
        preference :publickey, :string
        preference :pixel_id, :string
        preference :sandbox, :boolean, default: true
        preference :default_payee, :string
        preference :acronym, :string, default: ''
      end

      def payment_source_class
        nil
      end

      def source_required?
        false
      end

      def method_type
        'barion'
      end

      def provider_class
        ::Barion::Payment
      end

      def authorize(money, _source, options = {})
        start_payment(money, :reservation, options)
      end

      def purchase(money, _source, options = {})
        start_payment(money, :immediate, options)
      end

      def capture(money, authorization, options = {})
        with_barion_payment(authorization) do |payment|
          amount = amount_from_cents(money, payment.currency)
          txs = payment.payment_transactions.map do |tx|
            { 'POSTransactionId' => tx.pos_transaction_id, 'Total' => amount }
          end
          payment.finish_reservation(txs)
          build_response(true, 'Barion reservation captured', payment, options)
        end
      end

      def credit(money, authorization, options = {})
        with_barion_payment(authorization) do |payment|
          amount = amount_from_cents(money, payment.currency)
          payment.refund(amount, comment: options[:reason])
          build_response(true, 'Barion payment refunded', payment, options)
        end
      end

      def void(authorization, options = {})
        with_barion_payment(authorization) do |payment|
          if payment.reserved? || payment.authorized?
            txs = payment.payment_transactions.map do |tx|
              { 'POSTransactionId' => tx.pos_transaction_id, 'Total' => 0.0 }
            end
            payment.finish_reservation(txs)
          end
          build_response(true, 'Barion payment voided', payment, options)
        end
      end

      def cancel(authorization, options = {})
        payment = ::Barion::Payment.find_by_payment_id(authorization)
        return build_response(false, "Barion payment #{authorization} not found", nil) unless payment

        if payment.succeeded?
          total_cents = cents_from_amount(payment.total, payment.currency)
          credit(total_cents, authorization, options)
        else
          void(authorization, options)
        end
      end
    end
  end
end
