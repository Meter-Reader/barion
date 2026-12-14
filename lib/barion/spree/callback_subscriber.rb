# frozen_string_literal: true

module Barion
  module Spree
    # Subscribes to Barion engine notifications to synchronize Spree::Payment states.
    class CallbackSubscriber
      EVENT_NAME = 'barion.payment.state_refreshed'

      def self.subscribe!
        return if @subscribed

        @subscribed = true
        ::ActiveSupport::Notifications.subscribe(EVENT_NAME) do |*args|
          event = ::ActiveSupport::Notifications::Event.new(*args)
          call(event.payload[:payment])
        end
      end

      def self.call(barion_payment)
        return unless barion_payment && defined?(::Spree::Payment)

        spree_payment = ::Spree::Payment.find_by(response_code: barion_payment.payment_id)
        return unless spree_payment

        sync_payment_state(spree_payment, barion_payment)
      end

      STATUS_TRANSITIONS = {
        succeeded: %i[can_complete? complete!],
        reserved: %i[can_pend? pend!],
        authorized: %i[can_pend? pend!],
        failed: %i[can_failure? failure!],
        expired: %i[can_failure? failure!],
        canceled: %i[can_void? void!]
      }.freeze

      def self.sync_payment_state(spree_payment, barion_payment)
        predicate, transition = STATUS_TRANSITIONS[barion_payment.status.to_sym]
        return unless predicate && spree_payment.respond_to?(predicate) && spree_payment.public_send(predicate)

        spree_payment.public_send(transition)
      end
      private_class_method :sync_payment_state
    end
  end
end
