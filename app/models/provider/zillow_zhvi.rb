# Values a property with the Zillow Home Value Index (ZHVI) for its ZIP code.
#
# Zillow publishes the index as free monthly CSV files (around the 16th of
# each month), so there is no API key and no real request budget. The index
# describes the typical home in the ZIP, not this property, so it can't value
# a property on its own: it moves a value the user already trusts. The first
# refresh after linking anchors the property's current value at the newest
# index month; each later refresh scales the current value by the index
# change since the month of the previous refresh.
#
# Condos (an address with a unit, or a condominium/apartment subtype) use the
# condo/co-op index; everything else uses the all-homes index.
class Provider::ZillowZhvi < Provider
  include PropertyValuationConcept

  Error = Class.new(Provider::Error)
  RateLimitError = Class.new(Error)

  # Downloads, not API calls: the files are free. The counter only guards
  # against a runaway loop.
  MAX_REQUESTS_PER_MONTH = 100

  FILES = {
    condo: "Zip_zhvi_uc_condo_tier_0.33_0.67_sm_sa_month.csv",
    all_homes: "Zip_zhvi_uc_sfrcondo_tier_0.33_0.67_sm_sa_month.csv"
  }.freeze

  MONTH_COLUMN = /\A\d{4}-\d{2}-\d{2}\z/

  def self.index_based?
    true
  end

  # The index is published monthly; a refresh sooner finds nothing new.
  def self.refresh_interval
    20.days
  end

  def self.required_address_fields
    %i[postal_code]
  end

  def fetch_property_valuation(line1:, locality: nil, region: nil, postal_code: nil, current_value: nil, index_month: nil, condo: false, **)
    with_provider_response do
      current_value = current_value.to_d
      raise Error.new("No current value to move with the Zillow index; set the property's value first") unless current_value.positive?

      zip = postal_code.to_s.strip.first(5)
      series = index_series(condo ? :condo : :all_homes, zip)
      raise Error.new("Zillow has no #{condo ? 'condo' : 'home'} value index for ZIP #{zip}") if series.blank?

      latest_month, latest_value = series.max_by(&:first)

      valuation =
        if index_month.nil?
          current_value
        else
          base = series[index_month.to_date]
          raise Error.new("Zillow index for ZIP #{zip} has no value for #{index_month}") if base.nil?

          (current_value * latest_value / base).round(0)
        end

      PropertyValuation.new(
        valuation: valuation,
        currency: "USD",
        property_type: nil,
        year_built: nil,
        area_value: nil,
        area_unit: nil,
        index_month: latest_month
      )
    end
  end

  private

    # { Date => BigDecimal } of the months that have a value for the ZIP.
    def index_series(file_key, zip)
      header, lines = index_file(file_key)
      region_col = header.index("RegionName")

      lines.each do |line|
        next unless line.include?(zip)

        row = CSV.parse_line(line)
        next unless row[region_col].to_s.rjust(5, "0") == zip

        return header.each_with_index.each_with_object({}) do |(column, i), series|
          next unless column.match?(MONTH_COLUMN) && row[i].present?

          series[Date.parse(column)] = row[i].to_d
        end
      end

      nil
    end

    # Each file is downloaded once per provider instance; the refresh job
    # reuses one instance for every property.
    def index_file(file_key)
      @index_files ||= {}
      @index_files[file_key] ||= begin
        record_monthly_request!
        body = client.get("#{base_url}/#{FILES.fetch(file_key)}").body
        lines = body.each_line.map(&:chomp)
        [ CSV.parse_line(lines.first), lines.drop(1) ]
      end
    end

    def base_url
      ENV["ZILLOW_ZHVI_URL"].presence || "https://files.zillowstatic.com/research/public_csvs/zhvi"
    end

    def client
      @client ||= Faraday.new do |faraday|
        faraday.request(:retry, { max: 2, interval: 2.0, exceptions: Faraday::Retry::Middleware::DEFAULT_EXCEPTIONS + [ Faraday::ConnectionFailed ] })
        faraday.response :raise_error
        faraday.options.timeout = 120
        faraday.options.open_timeout = 10
        faraday.headers["User-Agent"] = "Sure/property-valuations"
      end
    end
end
