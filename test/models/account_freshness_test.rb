require "test_helper"

class AccountFreshnessTest < ActiveSupport::TestCase
  setup do
    @family = families(:dylan_family)
    @item = SimplefinItem.create!(family: @family, name: "SimpleFIN", access_url: "https://example.com/access")
    travel_to Time.zone.local(2026, 12, 13, 12, 0)
  end

  test "has no institutions when the family has no linked feeds" do
    freshness = AccountFreshness.new(@family)

    assert_empty freshness.institutions
    assert_not freshness.any?
  end

  test "grades a feed by the age of the institution's own balance date" do
    feed("Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))
    feed("Card", org: "Chase Bank", balance_date: 2.days.ago, account: accounts(:credit_card))
    feed("Brokerage", org: "E*Trade", balance_date: 8.days.ago, account: accounts(:investment))

    by_name = AccountFreshness.new(@family).institutions.index_by(&:name)

    assert_equal :fresh, by_name["Wintrust"].level
    assert_equal 1, by_name["Wintrust"].age_days
    assert_equal :aging, by_name["Chase Bank"].level
    assert_equal :stale, by_name["E*Trade"].level
    assert_equal 8, by_name["E*Trade"].age_days
  end

  test "seven days old is still aging, not stale" do
    feed("Card", org: "Chase Bank", balance_date: 7.days.ago, account: accounts(:credit_card))

    assert_equal :aging, AccountFreshness.new(@family).institutions.sole.level
  end

  test "a re-sync that only bumps updated_at does not make a feed fresh" do
    sfa = feed("Card", org: "Chase Bank", balance_date: 10.days.ago, account: accounts(:credit_card))
    sfa.touch

    assert_equal :stale, AccountFreshness.new(@family).institutions.sole.level
  end

  test "an institution is as stale as its stalest account" do
    feed("Sapphire", org: "Chase Bank", balance_date: 10.days.ago, account: accounts(:credit_card))
    feed("United", org: "Chase Bank", balance_date: 1.day.ago, account: accounts(:depository))

    chase = AccountFreshness.new(@family).institutions.sole

    assert_equal "Chase Bank", chase.name
    assert_equal :stale, chase.level
    assert_equal 10, chase.age_days
    assert_equal %w[Sapphire United], chase.feeds.map(&:name)
    assert_equal %i[stale fresh], chase.feeds.map(&:level)
  end

  test "lists the stalest institutions first" do
    feed("Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))
    feed("Brokerage", org: "E*Trade", balance_date: 30.days.ago, account: accounts(:investment))
    feed("Card", org: "Chase Bank", balance_date: 3.days.ago, account: accounts(:credit_card))

    assert_equal [ "E*Trade", "Chase Bank", "Wintrust" ], AccountFreshness.new(@family).institutions.map(&:name)
  end

  test "skips feeds that are unlinked or linked to a disabled account" do
    feed("Unlinked", org: "Fidelity", balance_date: 40.days.ago, account: nil)
    disabled = accounts(:investment)
    disabled.update!(status: "disabled")
    feed("Old 401k", org: "Transamerica", balance_date: 200.days.ago, account: disabled)
    feed("Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))

    assert_equal [ "Wintrust" ], AccountFreshness.new(@family).institutions.map(&:name)
  end

  test "skips feeds that belong to another family" do
    other_item = SimplefinItem.create!(family: families(:empty), name: "Other", access_url: "https://example.com/other")
    SimplefinAccount.create!(simplefin_item: other_item, name: "Theirs", account_id: "sf_other", account_type: "checking",
      currency: "USD", current_balance: 1, balance_date: 30.days.ago, org_data: { "name" => "Elsewhere" })

    assert_empty AccountFreshness.new(@family).institutions
  end

  test "a feed with no balance date is stale with an unknown age" do
    feed("Card", org: "Chase Bank", balance_date: nil, account: accounts(:credit_card))

    chase = AccountFreshness.new(@family).institutions.sole

    assert_equal :stale, chase.level
    assert_nil chase.age_days
    assert_nil chase.as_of
  end

  test "falls back to the connection name when the feed has no institution" do
    feed("Card", org: nil, balance_date: 1.day.ago, account: accounts(:credit_card))

    assert_equal "SimpleFIN", AccountFreshness.new(@family).institutions.sole.name
  end

  test "names the linked accounts that are stale" do
    feed("Sapphire feed", org: "Chase Bank", balance_date: 10.days.ago, account: accounts(:credit_card))
    feed("Checking feed", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))

    assert_equal [ accounts(:credit_card).name ], AccountFreshness.new(@family).stale_account_names
  end

  test "reports the sync failure when the latest sync of a connection failed" do
    @item.syncs.create!(status: "completed", created_at: 2.days.ago, completed_at: 2.days.ago)
    failed = @item.syncs.create!(status: "failed", created_at: 5.hours.ago, failed_at: 5.hours.ago,
      error: "Failed to fetch accounts: 307 Temporary Redirect")

    failure = AccountFreshness.new(@family).sync_failure

    assert_equal failed.failed_at, failure.failed_at
    assert_equal "Failed to fetch accounts: 307 Temporary Redirect", failure.error
    assert_equal 2.days.ago, failure.last_success_at
  end

  test "reports no sync failure once a later sync has completed" do
    @item.syncs.create!(status: "failed", created_at: 2.days.ago, failed_at: 2.days.ago, error: "boom")
    @item.syncs.create!(status: "completed", created_at: 1.hour.ago, completed_at: 1.hour.ago)

    assert_nil AccountFreshness.new(@family).sync_failure
  end

  private
    def feed(name, org:, balance_date:, account:)
      sfa = SimplefinAccount.create!(
        simplefin_item: @item,
        name: name,
        account_id: "sf_#{name.parameterize}",
        account_type: "checking",
        currency: "USD",
        current_balance: 100,
        balance_date: balance_date,
        org_data: org && { "name" => org }
      )
      AccountProvider.create!(account: account, provider: sfa) if account
      sfa
    end
end
