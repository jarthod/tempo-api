# Beta version installed at the next sync of each device, without waiting for the night
class AddImmediateToFirmwares < ActiveRecord::Migration[8.0]
  def change
    add_column :firmwares, :immediate, :boolean, null: false, default: false
  end
end
