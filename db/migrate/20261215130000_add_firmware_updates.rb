# Remote firmware updates: published versions, beta devices and last version seen
class AddFirmwareUpdates < ActiveRecord::Migration[8.0]
  def change
    create_table :firmwares do |t|
      t.string :version, null: false, index: { unique: true }
      t.string :channel, null: false, default: 'beta'
      t.string :signature, null: false # Base64
      t.integer :size, null: false
      t.timestamps
    end
    add_column :devices, :beta, :boolean, null: false, default: false
    add_column :devices, :firmware_version, :string
  end
end
