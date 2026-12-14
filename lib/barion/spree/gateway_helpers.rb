# frozen_string_literal: true

module Barion
  module Spree
    # Shared helper methods for building Barion payments and Spree gateway responses.
    module GatewayHelpers
      private

      def start_payment(money, payment_type, options)
        currency = (options[:currency] || 'HUF').to_s.upcase
        amount = amount_from_cents(money, currency)
        payment = build_barion_payment(amount, currency, payment_type, options)

        if payment.execute
          build_response(true, 'Barion payment started', payment, options)
        else
          build_response(false, payment.errors.full_messages.to_sentence, payment, options)
        end
      rescue ::Barion::Error => e
        build_response(false, e.message, payment, options)
      end

      def build_barion_payment(amount, currency, payment_type, options)
        payment = ::Barion::Payment.new(
          poskey: preferred(:poskey), acronym: preferred(:acronym),
          payment_type: payment_type, currency: currency,
          order_number: options[:order_id] || options[:order_number],
          redirect_url: options[:redirect_url], callback_url: options[:callback_url]
        )
        payment.sandbox = preferred(:sandbox)
        tx = payment.payment_transactions.build(
          payee: options[:payee] || preferred(:default_payee),
          currency: currency,
          pos_transaction_id: options[:pos_transaction_id] || "#{payment.order_number}-1"
        )
        decimal_amount = amount.to_d
        build_transaction_items(tx, decimal_amount, payment.order_number, options[:items])
        tx.total = decimal_amount
        payment
      end

      def build_transaction_items(transaction, amount, order_number, items)
        if items.present?
          items.each { |attrs| transaction.items.build(attrs) }
        else
          transaction.items.build(
            name: "Order #{order_number}",
            description: "Spree order #{order_number}",
            quantity: 1,
            unit: 'db',
            unit_price: amount,
            item_total: amount
          )
        end
      end

      def with_barion_payment(authorization)
        payment = ::Barion::Payment.find_by_payment_id(authorization)
        return build_response(false, "Barion payment #{authorization} not found", nil) unless payment

        apply_preferences!(payment)
        yield(payment)
      rescue ::Barion::Error => e
        build_response(false, e.message, payment)
      end

      def apply_preferences!(payment)
        poskey = preferred(:poskey)
        payment.poskey = poskey if poskey.present?
        sandbox = preferred(:sandbox)
        payment.sandbox = sandbox unless sandbox.nil?
      end

      def preferred(key)
        method_name = "preferred_#{key}"
        respond_to?(method_name) ? public_send(method_name) : nil
      end

      def amount_from_cents(cents, currency)
        subunit = defined?(::Money::Currency) ? ::Money::Currency.new(currency).subunit_to_unit : 100.0
        cents.to_f / subunit
      end

      def cents_from_amount(amount, currency)
        subunit = defined?(::Money::Currency) ? ::Money::Currency.new(currency).subunit_to_unit : 100
        (amount.to_f * subunit).round
      end

      def build_response(success, message, payment, _options = {})
        params = if payment
                   { 'payment_id' => payment.payment_id, 'gateway_url' => payment.gateway_url,
                     'status' => payment.status }.compact
                 else
                   {}
                 end
        klass = if defined?(::ActiveMerchant::Billing::Response)
                  ::ActiveMerchant::Billing::Response
                else
                  ::Barion::Spree::Response
                end
        klass.new(success, message, params, authorization: payment&.payment_id)
      end
    end
  end
end
