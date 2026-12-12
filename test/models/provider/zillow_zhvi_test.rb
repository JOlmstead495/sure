require "test_helper"

class Provider::ZillowZhviTest < ActiveSupport::TestCase
  BASE = "https://files.zillowstatic.com/research/public_csvs/zhvi".freeze
  CONDO_URL = "#{BASE}/Zip_zhvi_uc_condo_tier_0.33_0.67_sm_sa_month.csv".freeze
  ALL_HOMES_URL = "#{BASE}/Zip_zhvi_uc_sfrcondo_tier_0.33_0.67_sm_sa_month.csv".freeze

  setup do
    @provider = Provider::ZillowZhvi.new
  end

  # Zillow's layout: region metadata columns, then one column per month end.
  # The newest month can be blank for a ZIP that has no estimate yet.
  def csv(rows)
    header = %w[RegionID SizeRank RegionName RegionType StateName State City Metro CountyName 2026-08-31 2026-09-30 2026-10-31]
    ([ header.join(",") ] + rows.map { |row| row.join(",") }).join("\n") + "\n"
  end

  def condo_csv
    csv([
      [ 1, 10, "60613", "zip", "IL", "IL", "Chicago", "\"Chicago-Naperville-Elgin, IL-IN\"", "Cook County", "320000", "325000", "330000" ],
      [ 2, 11, "60657", "zip", "IL", "IL", "Chicago", "\"Chicago-Naperville-Elgin, IL-IN\"", "Cook County", "460000", "470000", "" ]
    ])
  end

  def lookup(**overrides)
    @provider.fetch_property_valuation(
      line1: "1647 W Addison St", locality: "Chicago", region: "IL", postal_code: "60613",
      current_value: 375_000, index_month: nil, condo: true, **overrides
    )
  end

  test "anchors on the current value at the newest index month when first linked" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup

    assert response.success?
    assert_equal 375_000, response.data.valuation
    assert_equal "USD", response.data.currency
    assert_equal Date.new(2026, 10, 31), response.data.index_month
  end

  test "moves the value by the ZIP index change since the anchor month" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup(current_value: 375_000, index_month: Date.new(2026, 8, 31))

    assert response.success?
    # 375,000 * 330,000 / 320,000, rounded to the dollar
    assert_equal 386_719, response.data.valuation
    assert_equal Date.new(2026, 10, 31), response.data.index_month
  end

  test "keeps the value when the index has no newer month" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup(index_month: Date.new(2026, 10, 31))

    assert_equal 375_000, response.data.valuation
  end

  test "uses the newest month that has a value for the ZIP" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup(postal_code: "60657-1234", current_value: 820_000, index_month: Date.new(2026, 8, 31))

    assert_equal Date.new(2026, 9, 30), response.data.index_month
    assert_equal 837_826, response.data.valuation
  end

  test "uses the all-homes index for properties that are not condos" do
    stub = stub_request(:get, ALL_HOMES_URL).to_return(status: 200, body: condo_csv)

    assert lookup(condo: false).success?
    assert_requested stub
  end

  test "downloads each index file once per provider instance" do
    stub = stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    lookup
    lookup(postal_code: "60657")

    assert_requested stub, times: 1
  end

  test "fails for a ZIP that Zillow does not cover" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup(postal_code: "99999")

    assert_not response.success?
    assert_kind_of Provider::ZillowZhvi::Error, response.error
    assert_match "99999", response.error.message
  end

  test "fails when the anchor month is missing from the index" do
    stub_request(:get, CONDO_URL).to_return(status: 200, body: condo_csv)

    response = lookup(index_month: Date.new(2019, 1, 31))

    assert_not response.success?
    assert_kind_of Provider::ZillowZhvi::Error, response.error
  end

  test "fails without a positive current value to start from" do
    response = lookup(current_value: 0)

    assert_not response.success?
    assert_kind_of Provider::ZillowZhvi::Error, response.error
  end

  test "is index based and not offered for creating a property" do
    assert Provider::ZillowZhvi.index_based?
    assert_not Provider::Rentcast.index_based?
  end
end
