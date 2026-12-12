# Adds the Zillow home value index (ZHVI) as a property valuation source. It
# is index based: a refresh moves the property's current value by the ZIP's
# index change since `avm_index_month`, the index month of the last refresh.
class AddZillowZhviToProperties < ActiveRecord::Migration[8.1]
  def up
    add_column :properties, :avm_index_month, :date

    remove_check_constraint :properties, name: "properties_avm_provider_check"
    add_check_constraint :properties,
      "avm_provider IS NULL OR avm_provider IN ('rentcast', 'realie', 'chimnie', 'terrascoutx', 'zillow_zhvi')",
      name: "properties_avm_provider_check"
  end

  # The restored constraint would reject properties linked to the index, so
  # rollback stops while one exists.
  def down
    if select_value("SELECT 1 FROM properties WHERE avm_provider = 'zillow_zhvi' LIMIT 1")
      raise ActiveRecord::MigrationError, "properties still have avm_provider = 'zillow_zhvi'; set them to NULL before rolling back"
    end

    remove_check_constraint :properties, name: "properties_avm_provider_check"
    add_check_constraint :properties,
      "avm_provider IS NULL OR avm_provider IN ('rentcast', 'realie', 'chimnie', 'terrascoutx')",
      name: "properties_avm_provider_check"

    remove_column :properties, :avm_index_month
  end
end
