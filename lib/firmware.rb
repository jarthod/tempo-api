require "openssl"
require "fileutils"

# Signed Temp'Orb firmware, uploaded from the admin page (see README).
# beta: only offered to beta devices, stable: offered to all devices.
# The binary is stored next to the SQLite database, out of the deployed code.
class Firmware < ActiveRecord::Base
  CHANNELS = %w(beta stable).freeze
  VERSION_FORMAT = /\A\d{1,3}\.\d{1,3}\.\d{1,3}\z/
  MAX_SIZE = 0x1E0000 # app partition of the Temp'Orb (min_spiffs.csv)
  UPDATE_HOURS = 1...4 # Paris time
  PUBLIC_KEYS = Dir[File.expand_path("../config/firmware_keys/*.pem", __dir__)].map { OpenSSL::PKey.read(File.read(_1)) }.freeze

  validates :version, format: { with: VERSION_FORMAT, message: "Version invalide." },
    uniqueness: { message: "Cette version est déjà publiée." }
  validates :channel, inclusion: { in: CHANNELS }
  validates :size, inclusion: { in: 1..MAX_SIZE, message: "Taille du firmware invalide." }
  after_destroy { FileUtils.rm_f(path) }

  def self.dir
    ENV['FIRMWARE_DIR'] || File.join(File.dirname(connection_db_config.database), 'firmware')
  end

  # Publishes temporb-<version>.bin + .sig (made by sign_firmware.py) on the beta channel
  def self.publish(filename, binary, signature)
    version = filename[/\Atemporb-(.+)\.bin\z/, 1]
    firmware = new(version:, size: binary.bytesize, signature: [signature].pack('m0'))
    return firmware unless firmware.valid?

    if signed?(binary, version, signature)
      FileUtils.mkdir_p(dir)
      File.binwrite(firmware.path, binary)
      firmware.save
    else
      firmware.errors.add(:base, "Signature invalide : le firmware n'a pas été signé avec une clé Temp'Orb, ou le fichier a été modifié ou renommé.")
    end
    firmware
  end

  # Same signed message as sign_firmware.py and the Temp'Orb: firmware + marker + version
  def self.signed?(binary, version, signature, keys: PUBLIC_KEYS)
    message = binary.b + "TEMPORB-FW:#{version}".b
    keys.any? do |key|
      key.verify("SHA256", signature, message)
    rescue OpenSSL::PKey::PKeyError # malformed signature
      false
    end
  end

  # Update to offer to a device, nil if it is up to date
  def self.update_for(device)
    return unless device.firmware_version&.match?(VERSION_FORMAT)
    latest = where(channel: device.beta ? CHANNELS : 'stable').max_by(&:number)
    latest if latest && latest.number > Gem::Version.new(device.firmware_version) && File.file?(latest.path)
  end

  # Random time in the update window. Drawn again at each sync, within what is left of
  # the window, so the last draw always happens before the next sync.
  def self.update_time(now)
    now = now.in_time_zone('Europe/Paris')
    return now + rand(now.change(hour: UPDATE_HOURS.end) - now) if UPDATE_HOURS.cover?(now.hour)
    day = now.hour < UPDATE_HOURS.begin ? now : now.tomorrow
    opening = day.change(hour: UPDATE_HOURS.begin)
    opening + rand(day.change(hour: UPDATE_HOURS.end) - opening)
  end

  def number = Gem::Version.new(version)
  def path = File.join(self.class.dir, "temporb-#{version}.bin")

  def action(now, url)
    timing = immediate ? now : Firmware.update_time(now)
    { action: "updateFirmware", timing: timing.utc.iso8601, version:, url:, size:, signature: }
  end
end
