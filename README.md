# Barion

![Barion](https://github.com/Meter-reader/Barion/workflows/Ruby/badge.svg)
[![codecov](https://codecov.io/gh/Meter-Reader/barion/branch/main/graph/badge.svg?token=DCOKCM7B2J)](https://codecov.io/gh/Meter-Reader/barion)
[![Gem Version](https://badge.fury.io/rb/barion.svg)](https://badge.fury.io/rb/barion)

This is a Ruby-on-Rails engine to use the Barion Payment Gateway in any RoR application.

## Installation

Add this line to your application's Gemfile:

```ruby
gem 'barion'
```

And then execute:

```bash
bundle
```

Or install it yourself as:

```bash
gem install barion
```

## Usage

### Initalization

After installing the gem you have to initalize it.
Just create a file in `config/initializers/barion.rb` with the below content:

```ruby
::Barion.config do |conf|
  conf.poskey = ''
  conf.publickey = ''
  conf.pixel_id = ''
  conf.sandbox = true
  conf.acronym = ''
  conf.default_payee = ''
end
```

The configuration is also available in the Rail application configuration under ```Rails.application.config.barion```.

#### POSKey and PublicKey (default: empty)

You can find your `POSKey` and `PublicKey` at the  Barion Shop website:

Test : <https://secure.test.barion.com/Shop/>

Production : <https://secure.barion.com/Shop/>

![POSKey and PublicKey at Barion Shop](https://docs.barion.com/images/2/2b/Poskey.jpg "POSKey and PublicKey at Barion Shop")

You have to open the shop Details from the `Action` dropdown of your shop. Please be aware that these values are different for Test and Production shops.

#### Pixel ID (default: '')

[Implementing the Base Barion Pixel](https://docs.barion.com/Implementing_the_Base_Barion_Pixel)

Your Barion Pixel ID can be found in the Details page of your Barion shop. Every webshop (with a unique POSKey) has a different Barion Pixel ID. You can find your Barion Pixel ID in your Barion wallet: click `Manage my shops` menu, `Actions` next to your shop and then `Details`.
This gem provides helpers to inject base Barion Pixel implementation into your layout as below:

```html
<html>
  <head>
    ...
    <!-- Adds JS implementation with Pixel ID -->
    <%= pixel_pixel_basic_js %>

    <!-- Adds no script supported implementation with Pixel ID -->
    <%= pixel_basic_noscript %>

    <!-- Combines the above two together -->
    <%= pixel_basic_tags %>
  </head>
  <body>
    ...
  </body>
  </html>
```

#### Sandbox (default: true)

It is **highly recommended** to use a Test shop first to tune the code first. That's why `sandbox` is set to **true** by default.

#### Acronym (default: empty)

Acronym is used to generate the `payment_request_id` Barion requires to identify every payment request as the below code snippets shows. You can change this by overriding/decorating this method in your code.

```ruby
def create_payment_request_id
  self.payment_request_id = "#{::Barion.config.acronym}#{::Time.now.to_f.to_s.gsub('.', '')}" if payment_request_id.nil?
end
```

#### Default payee (Default: empty)

Barion requires an e-mail address in every transaction to identify the recipient user of the transaction. The Barion wallet which has this e-mail address registeres will receives the money when the payment is completed by the payer.

You can see this address in the Barion Shop interface below your shop icon on the top left corner.

### Set up your database

This gem comes with predefined models. To use them, you have to copy the migrations into your application and migrate them using:

```bash
bundle exec rails barion:install:migrations
bundle exec rails db:migrate SCOPE=barion
```

### Mounting the engine

You have to mount the Barion engine to be able to receive callback(s) from Barion Gateway like:

```ruby
mount ::Barion::Engine, at: "/barion"
```

### Creating payment

Once initialized you can create payments like below:

```ruby
payment = ::Barion:Payment.new
transaction = payment.transactions.build
item = transaction.items.build
```

* You can find the properties of Payment here: <https://docs.barion.com/Payment-Start-v2>,

* for the properties of Transaction see here: <https://docs.barion.com/PaymentTransaction>
(*Note*: Transaction is used not just for starting the payment but to collect transaction details during the payment lifecycle.)

* and for Item properties: <https://docs.barion.com/Item>

To check if all required properties are filled out you can use Rails built in validation:

```ruby
unless payment.valid?
payment.errors.object.each { |error|
  puts error.full_message
}
```

Once the payment is prepared you can start it by issuing

```ruby
payment.execute
```

This will send the required API requests to the Barion Gateway, depending on the `::Barion.sandbox` value either to the Test or the Production environment.

When the payment started you will receive callback(s) from Barion Gateway when the state of your payment has been changed. There are several routes defined by this gem:

```ruby
post 'callback', to: 'main#callback', as: :gateway_callback
get 'land', to: 'main#land', as: :gateway_back
```

The `gateway_callback` route will receive these callbacks from Barion Gateway. Every such message contains a `PaymentId` to identify which Payment has a state change. The gem is automatically tries to call a state refresh and get all the data of the payment from the Gateway.

You can call this manually too by issuing:

```ruby
payment.refresh_state
```

You can read more about this callback mechanism at <https://docs.barion.com/Callback_mechanism>.

#### Finishing reservations and refunds

For `reservation` or `delayed_capture` payments, you can capture the reserved amount:

```ruby
# Captures all transactions on the payment
payment.finish_reservation

# Or specify custom transaction amounts
payment.finish_reservation([{ 'POSTransactionId' => 'TX-1', 'Total' => 15.0 }])
```

To refund a succeeded payment (full or partial):

```ruby
# Refund a specific amount on the first transaction (with an optional comment)
payment.refund(10.0, comment: 'Customer request')

# Refund all transactions in full
payment.refund
```

#### Facilitated payments (`PayeeTransactions`)

For marketplace or platform scenarios described in [Barion Facilitated Payments](https://docs.barion.com/Facilitated_payments), a `::Barion::PaymentTransaction` can include nested `payee_transactions` to automatically distribute funds to sellers or contributors once the primary transaction succeeds:

```ruby
payment = ::Barion::Payment.new(currency: 'EUR')
transaction = payment.payment_transactions.build(
  pos_transaction_id: 'ORDER-100',
  payee: 'facilitator@example.com'
)
transaction.items.build(
  name: 'Marketplace item',
  description: 'Sold via platform',
  quantity: 1,
  unit: 'pcs',
  unit_price: 100.0
)

# Distribute funds from the primary transaction to sellers/contributors
transaction.payee_transactions.build(
  pos_transaction_id: 'PAYOUT-SELLER-1',
  payee: 'seller@example.com',
  total: 85.0,
  comment: 'Seller payout'
)
transaction.payee_transactions.build(
  pos_transaction_id: 'PAYOUT-AGENT-1',
  payee: 'agent@example.com',
  total: 10.0,
  comment: 'Agent commission'
)

payment.save!
payment.execute
```

* Child `payee_transactions` do not require `items` or a direct `payment` association.
* Each `payee_transaction` must have a positive `total`, and the sum of `payee_transactions` totals cannot exceed the parent transaction's `total`.
* `PayeeTransactions` are omitted when empty, serialized in `/v2/Payment/Start` when present, and updated automatically on `execute` and `refresh_state`.

#### Per-payment credentials and environment

While `::Barion.config` provides global defaults, individual `::Barion::Payment` instances can override `poskey`, `sandbox`, and `acronym` (for example in multi-store setups):

```ruby
payment = ::Barion::Payment.new(poskey: 'store-poskey', acronym: 'STORE1')
payment.sandbox = false
```

#### Callback and landing notifications

When `MainController#callback` refreshes a payment's state or `MainController#land` is visited, the engine emits `ActiveSupport::Notifications` events:

* `barion.payment.state_refreshed` (payload: `{ payment: @payment }`)
* `barion.payment.landed` (payload: `{ payment: @payment }`)

```ruby
ActiveSupport::Notifications.subscribe('barion.payment.state_refreshed') do |*args|
  event = ActiveSupport::Notifications::Event.new(*args)
  payment = event.payload[:payment]
  # React to payment state change
end
```

### Spree Commerce 5.x Integration

This gem includes an optional Spree 5.x `PaymentMethod` adapter (`Barion::Spree::PaymentMethod`, also aliased as `Spree::Gateway::Barion` when `Spree::Gateway` is defined). It loads automatically when `Spree::PaymentMethod` is present, or you can require it explicitly:

```ruby
require 'barion/spree'
```

#### Setup in a Spree 5.x app

1. Install migrations and mount the engine:

```bash
bundle exec rails barion:install:migrations
bundle exec rails db:migrate SCOPE=barion
```

```ruby
# config/routes.rb
mount ::Barion::Engine, at: '/barion'
```

1. In Spree Admin, create a new Payment Method using `Barion::Spree::PaymentMethod` (or `Spree::Gateway::Barion`) and configure its preferences:
   * `poskey`: Your Barion shop POSKey
   * `publickey`: Your Barion shop PublicKey
   * `pixel_id`: Your Barion Pixel ID
   * `sandbox`: `true` for Test shop, `false` for Production (default: `true`)
   * `default_payee`: Registered Barion wallet email address for your shop
   * `acronym`: Optional prefix for generated `payment_request_id` values

#### Supported gateway operations

* `authorize` — starts a `reservation` payment and returns `gateway_url` in `response.params['gateway_url']`
* `purchase` — starts an `immediate` payment and returns `gateway_url` in `response.params['gateway_url']`
* `capture` — calls `finish_reservation` on a reserved payment
* `credit` — calls `refund` for full or partial refunds
* `void` / `cancel` — releases a reservation (`Total: 0.0`) or refunds a succeeded payment

When Barion posts to `callback`, `Barion::Spree::CallbackSubscriber` automatically listens to `barion.payment.state_refreshed` and transitions the matching `Spree::Payment` (`complete!`, `pend!`, `failure!`, or `void!`).

#### Payment successful

When a payment is completed at the Barion Gateway it will automatically redirect the user back to your application. By default every payment request will held this redirect URL, which points to this gem's `:gateway_back` route.
You can change this however by setting the URL in the actual payment when creating it.

#### Payment failed

When a payment hasn't been completed if will eventually timeout at the Gateway. But if there was an issue of

### Error handling

The gem has a lightweight wrapper for errors that the Barion API reports.

When executing a payment (or in fact any other method which has an API call behind) an error can happen which the Barion API returns.

The gem will raise a ``::Barion::Error`` type exception when receives such error(s). If multiple errors are returned, the exception will have an `errors` property which will contains all errors in an array also wrapped by ``::Barion::Error``.

``::Barion::Error`` has the following properties:

```ruby
error = ::Barion::Error.new
error.title # Holds the value of Title attribute of the API error
error.message # Holds the value of Description attribute of the API error
error.error_code # Holds the value of ErrorCode attribute of the API error
error.happened_at # Holds the value of HappenedAt attribute of the API error
error.auth_data # Holds the value of AuthData attribute of the API error
error.endpoint # Holds the value of Endpoint attribute of the API error
```

### Security

When a payment has been sent to the gateway it will become readonly for Rails. Only the Gateway is allowed to change its state trough the callbacks.

To achieve this, a hash is calculated for every payment when validating it. This hash will be stored in the DB and when a record is loaded in Rails it will be checked against the stored hash. If the hash does not match with the stored data a `::Barion::TamperedData` exception will be raised and the record will not be loaded. This basically mean that the data in the DB has been tampered outside this gem and cannot be considered financially safe.

## Contributing

We encourage you to contribute to this Barion gem!
To run tests:

1. Fork the repository
2. Check out your fork of this repo
3. Set up rbenv and add rbenv-vars as plugin
4. Set up your variables in .rbenv-vars like this:

    ```ruby
    CODECOV_TOKEN=<your token from Codecov.io>
    TEST_PAYEE=<your registered test shop email address at Barion>
    TEST_PIXEL_ID=<your test pixel id from Barion>
    TEST_POSKEY=<your test poskey from Barion>
    TEST_PUBKEY=<your test pubkey from Barion>
    ```

5. Run ``rails t`` to see if tests are working.
6. start modifying the code and run tests all the time.
7. Submit pull-request when done.

### Reporting issues or requesting features

This gem uses [GitHub Issue Tracking](https://github.com/meter-reader/barion/issues) to track issues (primarily bugs and contributions of new code). If you've found a bug  or have a good idea of a cool feature, this is the place to start. You'll need to create a (free) GitHub account in order to submit an issue, to comment on them, or to create pull requests.

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).
