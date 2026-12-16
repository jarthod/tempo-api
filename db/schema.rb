# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_15_130000) do
  create_table "devices", force: :cascade do |t|
    t.boolean "beta", default: false, null: false
    t.datetime "config_updated_at"
    t.datetime "created_at", null: false
    t.string "firmware_version"
    t.string "mode", default: "tempo", null: false
    t.text "settings"
    t.datetime "updated_at", null: false
  end

  create_table "firmwares", force: :cascade do |t|
    t.string "channel", default: "beta", null: false
    t.datetime "created_at", null: false
    t.boolean "immediate", default: false, null: false
    t.string "signature", null: false
    t.integer "size", null: false
    t.datetime "updated_at", null: false
    t.string "version", null: false
    t.index ["version"], name: "index_firmwares_on_version", unique: true
  end
end
