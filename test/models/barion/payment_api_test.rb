# frozen_string_literal: true

# == Schema Information
#
# Table name: barion_payments
#
#  id                      :integer          not null, primary key
#  callback_url            :string(2000)
#  card_holder_name_hint   :string(45)
#  challenge_preference    :integer          default("no_preference")
#  checksum                :string           not null
#  completed_at            :datetime
#  created_at_barion       :datetime
#  currency                :string(3)        not null
#  delayed_capture_period  :integer
#  delayed_capture_until   :datetime
#  fraud_risk_score        :integer
#  funding_source          :integer
#  funding_sources         :integer          default("all")
#  gateway_url             :string(2000)
#  guest_check_out         :boolean
#  initiate_recurrence     :boolean
#  locale                  :string(10)       not null
#  order_number            :string(100)
#  payer_hint              :string(256)
#  payer_home_number       :string(30)
#  payer_phone_number      :string(30)
#  payer_work_phone_number :string(30)
#  payment_type            :integer          default("immediate"), not null
#  payment_window          :string(6)
#  pos_name                :string
#  pos_owner_country       :string
#  pos_owner_email         :string
#  poskey                  :string           not null
#  qr_url                  :string(2000)
#  recurrence_result       :integer
#  recurrence_type         :integer          default(NULL)
#  redirect_url            :string(2000)
#  reservation_period      :integer
#  reserved_until          :datetime
#  started_at              :datetime
#  status                  :integer          not null
#  suggested_local         :string
#  total                   :decimal(, )
#  valid_until             :datetime
#  created_at              :datetime         not null
#  updated_at              :datetime         not null
#  payment_id              :string
#  payment_request_id      :string(100)
#  pos_id                  :string
#  recurrence_id           :string(100)
#  trace_id                :string(100)
#
# Indexes
#
#  index_barion_payments_on_order_number        (order_number)
#  index_barion_payments_on_payment_id          (payment_id)
#  index_barion_payments_on_payment_request_id  (payment_request_id)
#  index_barion_payments_on_payment_type        (payment_type)
#  index_barion_payments_on_poskey              (poskey)
#  index_barion_payments_on_recurrence_id       (recurrence_id)
#  index_barion_payments_on_status              (status)
#
require 'test_helper'

module Barion
  # Test cases for Barion::Payment model
  class PaymentApiTest < ActiveSupport::TestCase
    setup do
      ::Barion::Engine.routes.default_url_options[:host] = 'example.com'
      ::Barion.config.sandbox = true
      @payment = build(:fix_barion_payment)
      tr = build(:fix_barion_payment_transaction)
      tr.items << build(:fix_barion_item)
      @payment.payment_transactions << tr
      @payment.save
    end

    test 'valid payment processing' do
      assert_valid @payment
      ::VCR.use_cassette('payment_start') do
        begin
          assert_nil @payment.gateway_url
          assert_nil @payment.qr_url
          assert @payment.execute
          refute_nil @payment.gateway_url
          refute_nil @payment.qr_url
        rescue ::Barion::Error
          refute $ERROR_INFO, $ERROR_INFO.all_errors
        end

        assert_equal 'prepared', @payment.status
      end
    end

    test 'proxy method exists for requesting payment state' do
      ::VCR.use_cassette('payment_start') do
        @payment.execute
      end
      ::VCR.use_cassette('payment_status') do
        @payment.refresh_state

        assert_equal 'hu-HU', @payment.locale
        assert_equal 'HUF', @payment.currency
        refute_nil @payment.pos_id
        refute_nil @payment.pos_owner_country
        refute_nil @payment.pos_owner_email
      rescue ::Barion::Error
        refute $ERROR_INFO, $ERROR_INFO.all_errors
      end
    end

    test 'facilitated payment with payee_transactions executes and refreshes state' do
      payment = build(:fix_barion_payment)
      tr = build(:fix_barion_payment_transaction, pos_transaction_id: 'MainTr1')
      tr.items << build(:fix_barion_item, quantity: 1, unit_price: 100.0)
      tr.total = 100.0
      seller_tx = tr.payee_transactions.build(
        pos_transaction_id: 'PayeeTr1',
        payee: 'seller@example.com',
        total: 80.0,
        comment: 'Seller share'
      )
      agent_tx = tr.payee_transactions.build(
        pos_transaction_id: 'PayeeTr2',
        payee: 'agent@example.com',
        total: 15.0,
        comment: 'Commission'
      )
      payment.payment_transactions << tr

      assert payment.save

      start_response = {
        PaymentId: 'fac1234567890',
        PaymentRequestId: payment.payment_request_id,
        Status: 'Prepared',
        QRUrl: 'https://api.test.barion.com/qr/generate?paymentId=fac1234567890',
        GatewayUrl: 'https://secure.test.barion.com/Pay?Id=fac1234567890',
        Transactions: [
          {
            POSTransactionId: 'MainTr1',
            TransactionId: 'barionmain1',
            Status: 'Prepared',
            Currency: 'HUF',
            TransactionTime: '2026-12-14T18:00:00',
            PayeeTransactions: [
              {
                POSTransactionId: 'PayeeTr1',
                TransactionId: 'barionpayee1',
                Status: 'Prepared',
                Currency: 'HUF',
                TransactionTime: '2026-12-14T18:00:00'
              },
              {
                POSTransactionId: 'PayeeTr2',
                TransactionId: 'barionpayee2',
                Status: 'Prepared',
                Currency: 'HUF',
                TransactionTime: '2026-12-14T18:00:00'
              }
            ]
          }
        ],
        Errors: []
      }

      start_stub = WebMock.stub_request(:post, 'https://api.test.barion.com/v2/Payment/Start')
                          .with do |req|
                            body = JSON.parse(req.body)
                            tx = body['Transactions'].first
                            payee_txs = tx['PayeeTransactions']
                            tx['POSTransactionId'] == 'MainTr1' &&
                              payee_txs.is_a?(Array) &&
                              payee_txs.size == 2 &&
                              payee_txs[0]['Payee'] == 'seller@example.com' &&
                              payee_txs[1]['Payee'] == 'agent@example.com'
                          end
                          .to_return(status: 200, body: start_response.to_json,
                                     headers: { 'Content-Type' => 'application/json' })

      assert payment.execute
      assert_requested start_stub
      assert_equal 'prepared', payment.status
      assert_equal 'barionmain1', tr.reload.transaction_id
      assert_equal 'barionpayee1', seller_tx.reload.transaction_id
      assert_equal 'barionpayee2', agent_tx.reload.transaction_id

      state_response = {
        PaymentId: 'fac1234567890',
        PaymentRequestId: payment.payment_request_id,
        Status: 'Succeeded',
        Transactions: [
          {
            POSTransactionId: 'MainTr1',
            TransactionId: 'barionmain1',
            Status: 'Succeeded',
            PayeeTransactions: [
              {
                POSTransactionId: 'PayeeTr1',
                TransactionId: 'barionpayee1',
                Status: 'Succeeded'
              },
              {
                POSTransactionId: 'PayeeTr2',
                TransactionId: 'barionpayee2',
                Status: 'Succeeded'
              }
            ]
          }
        ],
        Errors: []
      }

      WebMock.stub_request(:get, 'https://api.test.barion.com/v2/Payment/GetPaymentState')
             .with(query: { POSKey: payment.poskey, PaymentId: 'fac1234567890' })
             .to_return(status: 200, body: state_response.to_json,
                        headers: { 'Content-Type' => 'application/json' })

      assert payment.refresh_state
      assert_equal 'succeeded', payment.status
      assert_equal 'succeeded', tr.reload.status
      assert_equal 'succeeded', seller_tx.reload.status
      assert_equal 'succeeded', agent_tx.reload.status
    end
  end
end
