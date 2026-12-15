# When the contract/settings were last changed (by the config page, the captive
# portal or a restore from the Temp'Orb backup). Not updated_at: it is touched on
# every API request.
class AddConfigUpdatedAtToDevices < ActiveRecord::Migration[8.0]
  def change
    add_column :devices, :config_updated_at, :datetime
  end
end
