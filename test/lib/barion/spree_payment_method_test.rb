# frozen_string_literal: true

require 'test_helper'
require 'barion/spree'

module Barion
  class SpreePaymentMethodTest < ActiveSupport::TestCase
    def setup
      ::Barion.config.reset
      ::Barion.config.sandbox = true
      ::Barion.config.poskey = 'global-poskey'
      ::Barion.config.default_payee = 'shop@example.com'

      @gateway = ::Barion::Spree::PaymentMethod.new
      @gateway.define_singleton_method(:preferred_poskey) { 'store-poskey' }
      @gateway.define_singleton_method(:preferred_publickey) { 'store-publickey' }
      @gateway.define_singleton_method(:preferred_pixel_id) { 'BP-0000000001-01' }
      @gateway.define_singleton_method(:preferred_sandbox) { true }
      @gateway.define_singleton_method(:preferred_default_payee) { 'store@example.com' }
      @gateway.define_singleton_method(:preferred_acronym) { 'SPREE' }
    end

    def teardown
      WebMock.reset!
    end

    def test_payment_method_metadata
      refute_predicate @gateway, :source_required?
      assert_nil @gateway.payment_source_class
      assert_equal 'barion', @gateway.method_type
      assert_equal ::Barion::Payment, @gateway.provider_class
    end

    def test_per_payment_sandbox_override_uses_production_endpoint
      VCR.turned_off do
        stub_request(:post, 'https://api.barion.com/v2/Payment/Start')
          .to_return(
            status: 200,
            body: {
              PaymentId: 'prodpay1',
              PaymentRequestId: 'SPREE123',
              Status: 'Prepared',
              GatewayUrl: 'https://secure.barion.com/Pay?Id=prodpay1'
            }.to_json
          )

        @gateway.define_singleton_method(:preferred_sandbox) { false }
        response = @gateway.purchase(
          1500,
          nil,
          order_id: 'R12345',
          currency: 'EUR',
          redirect_url: 'https://shop.example.com/return',
          callback_url: 'https://shop.example.com/callback'
        )

        assert_predicate response, :success?
        assert_equal 'prodpay1', response.authorization
        assert_equal 'https://secure.barion.com/pay?id=prodpay1', response.params['gateway_url']
      end
    end

    def test_authorize_and_capture_reservation
      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Start')
          .to_return(
            status: 200,
            body: {
              PaymentId: 'respay1',
              PaymentRequestId: 'SPREE123',
              Status: 'Prepared',
              GatewayUrl: 'https://secure.test.barion.com/Pay?Id=respay1'
            }.to_json
          )

        auth_response = @gateway.authorize(
          2500,
          nil,
          order_id: 'R999',
          currency: 'EUR',
          redirect_url: 'https://shop.example.com/return',
          callback_url: 'https://shop.example.com/callback'
        )

        assert_predicate auth_response, :success?
        assert_equal 'respay1', auth_response.authorization

        payment = ::Barion::Payment.find_by_payment_id('respay1')

        assert_predicate payment, :reservation?

        stub_request(:post, 'https://api.test.barion.com/v2/Payment/FinishReservation')
          .with(body: hash_including('POSKey' => 'store-poskey', 'PaymentId' => 'respay1'))
          .to_return(
            status: 200,
            body: {
              IsSuccessful: true,
              PaymentId: 'respay1',
              Status: 'Succeeded'
            }.to_json
          )

        capture_response = @gateway.capture(2500, 'respay1')

        assert_predicate capture_response, :success?
        assert_predicate payment.reload, :succeeded?
      end
    end

    def test_credit_refunds_payment
      payment = create_persisted_payment(payment_id: 'ref-pay-1', status: :succeeded, total: 50.0)

      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Refund')
          .with do |req|
            body = JSON.parse(req.body)
            body['POSKey'] == 'store-poskey' &&
              body['PaymentId'] == 'ref-pay-1' &&
              body['TransactionsToRefund'].first['AmountToRefund'].to_d == 20.to_d &&
              body['TransactionsToRefund'].first['Comment'] == 'Partial refund'
          end
          .to_return(
            status: 200,
            body: { PaymentId: payment.payment_id, RefundedTransactions: [], Errors: [] }.to_json
          )

        response = @gateway.credit(2000, 'ref-pay-1', reason: 'Partial refund')

        assert_predicate response, :success?
      end
    end

    def test_void_reserved_payment
      create_persisted_payment(payment_id: 'void-pay-1', status: :reserved, total: 30.0)

      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/FinishReservation')
          .with do |req|
            body = JSON.parse(req.body)
            body['PaymentId'] == 'void-pay-1' &&
              body['Transactions'].first['Total'] == 0.0
          end
          .to_return(
            status: 200,
            body: { IsSuccessful: true, PaymentId: 'void-pay-1', Status: 'Canceled' }.to_json
          )

        response = @gateway.void('void-pay-1')

        assert_predicate response, :success?
      end
    end

    def test_callback_subscriber_syncs_payment_state
      payment = create_persisted_payment(payment_id: 'cb-pay-1', status: :succeeded, total: 10.0)
      fake_spree_payment = Struct.new(:completed, :can_complete) do
        def can_complete?
          can_complete
        end

        def complete!
          self.completed = true
        end
      end.new(false, true)

      spree_payment_class = Class.new do
        define_singleton_method(:find_by) do |attrs|
          attrs[:response_code] == 'cb-pay-1' ? fake_spree_payment : nil
        end
      end

      Object.const_set(:Spree, Module.new) unless Object.const_defined?(:Spree)
      ::Spree.const_set(:Payment, spree_payment_class)

      ::ActiveSupport::Notifications.instrument('barion.payment.state_refreshed', payment: payment)

      assert fake_spree_payment.completed
    ensure
      ::Spree.send(:remove_const, :Payment) if Object.const_defined?(:Spree) && ::Spree.const_defined?(:Payment)
    end

    def test_finish_reservation_and_refund_defaults_and_errors
      payment = create_persisted_payment(payment_id: 'def-pay-1', status: :reserved, total: 40.0)
      expected_total = payment.payment_transactions.first.total.to_f

      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/FinishReservation')
          .with do |req|
            body = JSON.parse(req.body)
            body['Transactions'] == [{ 'POSTransactionId' => 'TX-1', 'Total' => expected_total }]
          end
          .to_return(status: 200, body: { IsSuccessful: true, PaymentId: 'def-pay-1', Status: 'Succeeded' }.to_json)

        assert payment.finish_reservation

        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Refund')
          .with do |req|
            body = JSON.parse(req.body)
            body['TransactionsToRefund'].first['AmountToRefund'].to_d == expected_total.to_d
          end
          .to_return(status: 200, body: { PaymentId: 'def-pay-1', RefundedTransactions: [] }.to_json)

        assert payment.refund

        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Refund')
          .to_return(status: 301, body: '')

        assert_raises(::Barion::Error) { payment.refund }
      end

      empty_payment = ::Barion::Payment.new(poskey: 'k')

      assert_raises(ArgumentError) { empty_payment.refund(10.0) }
    end

    def test_gateway_error_and_validation_failure_paths
      invalid_response = @gateway.purchase(1000, nil, order_id: 'R1', payee: '')

      refute_predicate invalid_response, :success?
      refute_predicate @gateway.capture(1000, 'missing-id'), :success?

      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Start')
          .to_return(
            status: 400,
            body: { Errors: [{ Title: 'Bad Request', Description: 'Invalid', ErrorCode: '1000' }] }.to_json
          )

        error_response = @gateway.purchase(
          1000,
          nil,
          order_id: 'R2',
          items: [{ name: 'Item', description: 'Desc', quantity: 1, unit: 'db', unit_price: 10.0, item_total: 10.0 }]
        )

        refute_predicate error_response, :success?

        create_persisted_payment(payment_id: 'err-pay-1', status: :reserved, total: 10.0)
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/FinishReservation')
          .to_return(
            status: 400,
            body: { Errors: [{ Title: 'Bad Request', Description: 'Cannot capture', ErrorCode: '1001' }] }.to_json
          )

        capture_err = @gateway.capture(1000, 'err-pay-1')

        refute_predicate capture_err, :success?
      end
    end

    def test_cancel_for_missing_succeeded_and_reserved_payments
      refute_predicate @gateway.cancel('nonexistent-id'), :success?

      create_persisted_payment(payment_id: 'can-suc-1', status: :succeeded, total: 25.0)
      create_persisted_payment(payment_id: 'can-res-1', status: :reserved, total: 25.0)

      VCR.turned_off do
        stub_request(:post, 'https://api.test.barion.com/v2/Payment/Refund')
          .to_return(status: 200, body: { PaymentId: 'can-suc-1', RefundedTransactions: [] }.to_json)

        assert_predicate @gateway.cancel('can-suc-1'), :success?

        stub_request(:post, 'https://api.test.barion.com/v2/Payment/FinishReservation')
          .to_return(status: 200, body: { IsSuccessful: true, PaymentId: 'can-res-1', Status: 'Canceled' }.to_json)

        assert_predicate @gateway.cancel('can-res-1'), :success?
      end
    end

    def test_spree_install_sets_gateway_constant_and_gift_card_nil_currency
      Object.const_set(:Spree, Module.new) unless Object.const_defined?(:Spree)
      ::Spree.const_set(:Gateway, Module.new) unless ::Spree.const_defined?(:Gateway)

      ::Barion::Spree.install!

      assert_equal ::Barion::Spree::PaymentMethod, ::Spree::Gateway::Barion

      gcp = ::Barion::GiftCardPurchase.new(amount: 12.34, count: 1)

      assert_in_delta(12.34, gcp.amount)
    ensure
      ::Spree.send(:remove_const, :Gateway) if Object.const_defined?(:Spree) && ::Spree.const_defined?(:Gateway)
    end

    private

    def create_persisted_payment(payment_id:, status:, total:)
      payment = build(:fix_barion_payment)
      tr = build(:fix_barion_payment_transaction, total: total, pos_transaction_id: 'TX-1')
      tr.items << build(:fix_barion_item)
      payment.payment_transactions << tr
      payment.payment_id = payment_id
      payment.save!
      payment.send(:_bypass_readonly) do
        payment.status = status
        payment.refresh_checksum
        payment.save!
      end
      payment
    end
  end
end
