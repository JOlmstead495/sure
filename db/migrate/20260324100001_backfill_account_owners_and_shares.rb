class BackfillAccountOwnersAndShares < ActiveRecord::Migration[7.2]
  # Minimal models local to this migration. The app's Account model declares
  # enums on columns that later migrations add (logo_selection), so loading it
  # here fails with "Undeclared attribute type for enum" on any install
  # upgrading from before those migrations.
  class MigrationFamily < ActiveRecord::Base
    self.table_name = "families"
  end

  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
  end

  class MigrationAccount < ActiveRecord::Base
    self.table_name = "accounts"
  end

  class MigrationAccountShare < ActiveRecord::Base
    self.table_name = "account_shares"
  end

  def up
    # Existing families keep current behavior: all accounts shared
    MigrationFamily.update_all(default_account_sharing: "shared")

    # For each family, assign all accounts to the admin (or first user)
    MigrationFamily.find_each do |family|
      users = MigrationUser.where(family_id: family.id)
      admin = users.find_by(role: %w[admin super_admin]) || users.order(:created_at).first
      next unless admin

      accounts = MigrationAccount.where(family_id: family.id)
      accounts.where(owner_id: nil).update_all(owner_id: admin.id)

      # Create shares for non-owner members (preserves current full-access behavior)
      member_ids = users.where.not(id: admin.id).pluck(:id)
      account_ids = accounts.pluck(:id)

      if member_ids.any? && account_ids.any?
        records = member_ids.product(account_ids).map do |user_id, account_id|
          { user_id: user_id, account_id: account_id, permission: "full_control",
            include_in_finances: true, created_at: Time.current, updated_at: Time.current }
        end

        MigrationAccountShare.upsert_all(records, unique_by: %i[account_id user_id])
      end
    end

    # Owner is enforced at the model level via before_validation callback
    # Keeping nullable at DB level for backward compatibility with tests/seeds
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
