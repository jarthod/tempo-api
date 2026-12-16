class Device < ActiveRecord::Base
  TIME_FORMAT = /\A([01]\d|2[0-3]):[0-5]\d\z/
  MAX_SETTINGS_BYTES = 512 # the Temp'Orb keeps a raw backup copy of the settings JSON
  OLDEST_FIRST_SEEN = Time.utc(2024) # no Temp'Orb existed before

  serialize :settings, coder: JSON
  validates :mode, inclusion: { in: Contract::MODES, message: "Veuillez sélectionner un contrat." }
  validate :hc_ranges_must_be_valid
  validate :settings_must_fit_backup
  # created_at & updated_at, config_updated_at (contract or settings change)

  # Temp'Orb sends its ID as raw HEX, but plain digits are read as decimal (legacy IDs)
  def self.parse_id(str)
    str = str.to_s.strip.downcase
    str.match?(/\A[0-9a-f]{12}\z/) && str.match?(/[a-f]/) ? str.to_i(16) : str.to_i
  end

  # Off-peak ranges for the hphc mode: [["22:00", "06:00"], ["12:00", "14:00"]]
  def hc_ranges
    settings&.dig('hc_ranges') || []
  end

  def hc_ranges=(ranges)
    self.settings = (settings || {}).merge('hc_ranges' => ranges)
  end

  # The Temp'Orb keeps a backup of its config and sends it on each POST / (see README):
  # - pending: contract chosen in the captive portal, not acknowledged yet → applied
  #   (contract only, the portal does not edit the settings)
  # - otherwise the most recent copy wins, so a lost server copy gets restored
  # An invalid backup is ignored, the server copy is then sent back to the device.
  def merge_backup(config, first_seen)
    first_seen = Device.parse_time(first_seen)
    self.created_at = first_seen if first_seen && first_seen >= OLDEST_FIRST_SEEN && first_seen < created_at
    return unless config.is_a?(Hash)

    backup_time = Device.parse_time(config['updated_at'])
    if config['pending'] == true
      self.mode = config['mode']
      self.config_updated_at = Time.now
    elsif backup_time && (config_updated_at.nil? || backup_time > config_updated_at)
      self.mode = config['mode']
      self.settings = config['settings'] if config['settings'].is_a?(Hash)
      self.config_updated_at = backup_time
    else
      return
    end
    restore_attributes(%w(mode settings config_updated_at)) unless valid?
  end

  # What the Temp'Orb stores as its backup copy
  def config_backup
    { mode:, settings: settings || {}, updated_at: config_updated_at&.utc&.iso8601 }
  end

  # ISO 8601 time sent by a Temp'Orb, nil if invalid or in the future
  def self.parse_time(value)
    return unless value.is_a?(String)
    time = Time.iso8601(value)
    time unless time > Time.now + 1.minute
  rescue ArgumentError
    nil
  end

  private

  def settings_must_fit_backup
    errors.add(:base, "Paramètres trop volumineux.") if settings.to_json.bytesize > MAX_SETTINGS_BYTES
  end

  def hc_ranges_must_be_valid
    # A contract chosen from the captive portal comes without off-peak hours: they are
    # then entered on the config page, the only place where they are mandatory
    if mode == 'hphc' && hc_ranges.empty? && validation_context == :config_page
      errors.add(:base, "Veuillez renseigner vos heures creuses.")
    end
    return errors.add(:base, "Horaire d'heures creuses invalide.") unless hc_ranges.is_a?(Array) # restored backup
    hc_ranges.each do |range|
      if !range.is_a?(Array) || range.size != 2 || !range.all? { _1.to_s.match?(TIME_FORMAT) }
        errors.add(:base, "Horaire d'heures creuses invalide.")
      elsif range[0] == range[1]
        errors.add(:base, "Les heures de début et de fin doivent être différentes (#{range[0]}).")
      end
    end
  end
end
