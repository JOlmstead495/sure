require "test_helper"

# Fork-only dashboard behavior: the feed freshness strip and the trimmed nav.
class DashboardFreshnessAndNavTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family
    @hidden_nav_was = Rails.configuration.x.hidden_nav_items
  end

  teardown do
    Rails.configuration.x.hidden_nav_items = @hidden_nav_was
  end

  test "dashboard has no freshness strip without linked feeds" do
    get root_path

    assert_response :ok
    assert_select "[data-testid='freshness-strip']", count: 0
  end

  test "dashboard shows one chip per institution, graded by feed age" do
    item = simplefin_item
    feed(item, "Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))
    feed(item, "Sapphire", org: "Chase Bank", balance_date: 10.days.ago, account: accounts(:credit_card))

    get root_path

    assert_response :ok
    assert_select "[data-testid='freshness-strip']", count: 1 do
      assert_select "[data-freshness-level]", count: 2
      assert_select "[data-freshness-level='stale']", text: /Chase Bank.*10d/m
      assert_select "[data-freshness-level='fresh']", text: /Wintrust/
      assert_select "a[href='#{settings_providers_path}']"
    end
  end

  test "dashboard names the stale account behind a chip" do
    feed(simplefin_item, "Sapphire", org: "Chase Bank", balance_date: 10.days.ago, account: accounts(:credit_card))

    get root_path

    assert_select "[data-freshness-level='stale'][title*='#{accounts(:credit_card).name}']"
  end

  test "dashboard warns when the last sync failed" do
    item = simplefin_item
    feed(item, "Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))
    item.syncs.create!(status: "failed", failed_at: 2.hours.ago, error: "Failed to fetch accounts: 307 Temporary Redirect")

    get root_path

    assert_select "[data-testid='freshness-sync-failure']", text: /Last sync failed/
    assert_select "[data-testid='freshness-sync-failure'][title*='307 Temporary Redirect']"
  end

  test "dashboard has no sync warning when the last sync completed" do
    item = simplefin_item
    feed(item, "Checking", org: "Wintrust", balance_date: 1.day.ago, account: accounts(:depository))
    item.syncs.create!(status: "completed", completed_at: 2.hours.ago)

    get root_path

    assert_select "[data-testid='freshness-strip']", count: 1
    assert_select "[data-testid='freshness-sync-failure']", count: 0
  end

  test "nav keeps every entry when nothing is configured as hidden" do
    Rails.configuration.x.hidden_nav_items = []

    get root_path

    assert_select "a[href='#{reports_path}']", minimum: 1
    assert_select "a[href='#{budgets_path}']", minimum: 1
  end

  test "nav drops the entries configured as hidden and keeps the rest" do
    Rails.configuration.x.hidden_nav_items = %w[reports budgets plan bills portfolio assistant]

    get root_path

    assert_response :ok
    assert_select "a[href='#{reports_path}']", count: 0
    assert_select "a[href='#{budgets_path}']", count: 0
    assert_select "a[href='#{transactions_path}']", minimum: 1
  end

  test "hidden nav pages stay reachable by URL" do
    Rails.configuration.x.hidden_nav_items = %w[reports]

    get reports_path

    assert_response :ok
  end

  private
    def simplefin_item
      SimplefinItem.create!(family: @family, name: "SimpleFIN", access_url: "https://example.com/access")
    end

    def feed(item, name, org:, balance_date:, account:)
      sfa = SimplefinAccount.create!(
        simplefin_item: item,
        name: name,
        account_id: "sf_#{name.parameterize}",
        account_type: "checking",
        currency: "USD",
        current_balance: 100,
        balance_date: balance_date,
        org_data: { "name" => org }
      )
      AccountProvider.create!(account: account, provider: sfa)
      sfa
    end
end
