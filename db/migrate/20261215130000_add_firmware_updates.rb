# Config backup and remote firmware updates: published versions, beta devices and last version seen
class AddFirmwareUpdates < ActiveRecord::Migration[8.0]
  def change
    create_table :firmwares do |t|
      t.string :version, null: false, index: { unique: true }
      t.string :channel, null: false, default: 'beta'
      t.string :signature, null: false # Base64
      t.integer :size, null: false
      t.boolean :immediate, null: false, default: false # beta: installed at the next sync, not at night
      t.timestamps
    end
    # When the contract/settings were last changed (by the config page, the captive
    # portal or a restore from the Temp'Orb backup). Not updated_at: it is touched on
    # every API request.
    add_column :devices, :config_updated_at, :datetime
    add_column :devices, :beta, :boolean, null: false, default: false
    add_column :devices, :firmware_version, :string
  end
end
