# Fork-only: which main-nav entries to leave out. The pages stay routable;
# only the nav links go. Comma-separated keys from NavTrimHelper::NAV_KEYS,
# e.g. HIDDEN_NAV_ITEMS=reports,budgets,plan,bills,portfolio,assistant
Rails.application.configure do
  config.x.hidden_nav_items = ENV.fetch("HIDDEN_NAV_ITEMS", "").split(",").map(&:strip).reject(&:empty?)
end
