# How current each connected institution's data is, for the dashboard's
# freshness strip.
#
# Age comes from the balance date the institution reported, not from when we
# last synced: a sync rewrites every feed row even when the bank handed back
# the same week-old balance, so `updated_at` says nothing about staleness.
#
# Covers SimpleFIN feeds linked to a visible account. Unlinked feeds and feeds
# for disabled accounts don't reach the dashboard, so they're left out.
class AccountFreshness
  # Days since the reported balance date: 0-1 fresh, 2-7 aging, 8+ stale.
  FRESH_MAX_DAYS = 1
  AGING_MAX_DAYS = 7

  LEVELS = %i[stale aging fresh].freeze

  Feed = Data.define(:name, :account_name, :as_of, :age_days, :level)
  Institution = Data.define(:name, :as_of, :age_days, :level, :feeds)
  SyncFailure = Data.define(:failed_at, :error, :last_success_at)

  def initialize(family, today: Date.current)
    @family = family
    @today = today
  end

  # Stalest first, so the chips worth reading lead the strip.
  def institutions
    @institutions ||= linked_feeds
      .group_by { |sfa| institution_name(sfa) }
      .map { |name, sfas| build_institution(name, sfas) }
      .sort_by { |inst| [ LEVELS.index(inst.level), -(inst.age_days || Float::INFINITY), inst.name ] }
  end

  def any?
    institutions.any?
  end

  # Names of the accounts whose data is stale, for callers that must not
  # explain movements in them (narratives, captions).
  def stale_account_names
    institutions.flat_map(&:feeds).select { |feed| feed.level == :stale }.map(&:account_name)
  end

  # The newest failure among connections whose latest sync failed, or nil.
  def sync_failure
    return @sync_failure if defined?(@sync_failure)

    @sync_failure = items.filter_map { |item| failure_for(item) }.max_by(&:failed_at)
  end

  private
    attr_reader :family, :today

    def items
      @items ||= family.simplefin_items.active.to_a
    end

    def linked_feeds
      SimplefinAccount
        .where(simplefin_item: items)
        .includes(:simplefin_item, :linked_account, :account)
        .select { |sfa| sfa.current_account&.status.in?(Account::VISIBLE_STATUSES) }
    end

    def institution_name(sfa)
      sfa.org_data&.dig("name").presence || sfa.simplefin_item.name
    end

    def build_institution(name, sfas)
      feeds = sfas.map { |sfa| build_feed(sfa) }.sort_by { |feed| [ LEVELS.index(feed.level), feed.name ] }
      stalest = feeds.min_by { |feed| feed.as_of || Date.new(0) }

      Institution.new(name: name, as_of: stalest.as_of, age_days: stalest.age_days, level: stalest.level, feeds: feeds)
    end

    def build_feed(sfa)
      as_of = sfa.balance_date&.in_time_zone&.to_date
      age_days = as_of && [ (today - as_of).to_i, 0 ].max

      Feed.new(name: sfa.name, account_name: sfa.current_account.name, as_of: as_of, age_days: age_days, level: level_for(age_days))
    end

    def level_for(age_days)
      if age_days.nil? || age_days > AGING_MAX_DAYS
        :stale
      elsif age_days > FRESH_MAX_DAYS
        :aging
      else
        :fresh
      end
    end

    def failure_for(item)
      latest = item.syncs.ordered.first
      return nil unless latest&.failed?

      SyncFailure.new(
        failed_at: latest.failed_at || latest.updated_at,
        error: latest.error,
        last_success_at: item.syncs.completed.ordered.first&.completed_at
      )
    end
end
