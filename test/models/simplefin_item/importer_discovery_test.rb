require "test_helper"

# Account discovery only needs the list of upstream accounts. Asking the
# Bridge for every account's full history on each sync made that request the
# slowest one in the sync; on a busy Bridge it ran past the gateway timeout
# (503, later redirect loops) and failed the whole nightly sync.
class SimplefinItem::ImporterDiscoveryTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @item = SimplefinItem.create!(family: @family, name: "SF Conn", access_url: "https://example.com/access")
    @sync = Sync.create!(syncable: @item)
  end

  test "discovery asks the Bridge for balances only" do
    provider = mock()
    provider.expects(:get_accounts)
      .with { |_url, **opts| opts[:balances_only] == true && opts[:start_date].nil? }
      .returns({ accounts: [ { id: "ACT-1", name: "Checking", balance: "10", currency: "USD" } ] })

    SimplefinItem::Importer.new(@item, simplefin_provider: provider, sync: @sync)
      .send(:perform_account_discovery)

    assert @item.simplefin_accounts.exists?(account_id: "ACT-1")
  end

  test "discovery keeps stored transactions and holdings" do
    txn = { id: "TXN-1", posted: 1.day.ago.to_i, amount: "-5.00", description: "Coffee" }
    holding = { id: "H-1", symbol: "VTI", shares: "2", market_value: "500" }
    sfa = SimplefinAccount.create!(
      simplefin_item: @item, account_id: "ACT-1", name: "Brokerage", currency: "USD",
      current_balance: 500, account_type: "investment",
      raw_transactions_payload: [ txn ], raw_holdings_payload: [ holding ]
    )

    # Bridges may send empty arrays rather than omit the keys in balances-only mode.
    provider = mock()
    provider.expects(:get_accounts).returns({
      accounts: [ { id: "ACT-1", name: "Brokerage", balance: "510", currency: "USD", transactions: [], holdings: [] } ]
    })

    SimplefinItem::Importer.new(@item, simplefin_provider: provider, sync: @sync)
      .send(:perform_account_discovery)

    sfa.reload
    assert_equal [ "TXN-1" ], sfa.raw_transactions_payload.map { |t| t["id"] }
    assert_equal [ "H-1" ], sfa.raw_holdings_payload.map { |h| h["id"] }
    assert_equal 510, sfa.current_balance.to_i
  end
end
