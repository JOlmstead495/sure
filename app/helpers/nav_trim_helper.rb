# Fork-only: drops main-nav entries named in config.x.hidden_nav_items.
# Matching is by destination path, so the layout's nav list stays untouched.
module NavTrimHelper
  NAV_KEYS = %w[bills reports plan budgets portfolio assistant].freeze

  def trim_nav_items(items)
    hidden = hidden_nav_paths
    return items if hidden.empty?

    items.reject { |item| hidden.include?(item[:path]) }
  end

  private
    def hidden_nav_paths
      keys = Array(Rails.configuration.x.hidden_nav_items) & NAV_KEYS
      keys.map { |key| nav_path_for(key) }
    end

    def nav_path_for(key)
      case key
      when "bills" then bills_path
      when "reports" then reports_path
      when "plan" then plan_path
      when "budgets" then budgets_path
      when "portfolio" then portfolio_path
      when "assistant" then chats_path
      end
    end
end
