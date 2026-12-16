require_relative "edf"

module Contract
  MODES = %w(tempo ejp zen_flex hphc).freeze

  # Each day_for forces its own timezone rather than trusting the caller to have
  # already converted, so it gives the right answer no matter what zone `time` is in.
  #
  # fetch receives (time, date): tempo/zen_flex only need the date, EJP also needs the
  # full time for its announce-time check.
  CONFIG = {
    'tempo' => {
      name: 'Tempo',
      description: 'Contrat EDF aux tarifs réglementés - Tarif modulé selon la couleur du jour (Bleu, Blanc, Rouge) avec heures creuses entre 22:00 et 06:00.',
      colors: [BLUE, WHITE, RED],
      day_for: ->(time) { (time.in_time_zone('Europe/Paris') - TEMPO_HP_START.hours).to_date },
      fetch: ->(time, date) {
        color = EDF.tempo_color_for(date, api: EDF::TEMPO_APIS[0])
        color = EDF.tempo_color_for(date, api: EDF::TEMPO_APIS[1]) if color <= UNKNOWN
        color
      }
    },
    'ejp' => {
      name: 'EJP',
      description: 'Ancien contrat EDF aux tarifs réglementés - Tarif réduit la plupart des jours, plus élevé pendant les 22 jours EJP (Effacement Jour Pointe).',
      colors: [GREEN, RED],
      day_for: ->(time) { time.in_time_zone('Europe/London').to_date },
      fetch: ->(time, date) { EDF::EJP_OFF_MONTH === date.month ? GREEN : EDF.ejp_color_for(time) }
    },
    'zen_flex' => {
      name: 'Zen Flex',
      description: 'Contrat EDF aux tarifs non réglementés également appelé Zen Week-End Option Flex - Tarif réduit la plupart des jours, avec 22 jours sobriétés plus chers. 17 heures creuses par jour.',
      colors: [ECO, RED, BONIF, BONUS],
      day_for: ->(time) { time.in_time_zone('Europe/Paris').to_date },
      fetch: ->(time, date) { EDF.zen_flex_color_for(date) }
    },
    # No API: off-peak hours are specific to each customer, configured in device settings
    'hphc' => {
      name: 'HP / HC',
      description: "Contrat EDF aux tarifs réglementés - Tarif modulé selon l'heure de la journée (Heures Pleines / Heures Creuses).",
      # Shown by the Temp'Orb captive portal only (GET /contracts)
      note: "Une fois Temp'Orb redémarré, rendez-vous sur config.temporb.fr pour renseigner vos heures creuses.",
      colors: [ECO, ORANGE]
    }
  }.freeze

  def self.cache_key(mode, date) = "#{mode}_color/#{date}"

  def self.name_for(mode)
    CONFIG.dig(mode.to_s, :name) || mode.to_s.upcase
  end

  def self.description_for(mode)
    CONFIG.dig(mode.to_s, :description)
  end

  # Contract list for the Temp'Orb captive portal (GET /contracts)
  def self.portal_list
    CONFIG.map { |id, config| { id:, name: config[:name], description: config[:description], note: config[:note] }.compact } + TEST_CONTRACTS
  end

  # DEV ONLY, never merge: 12 fake contracts (16 in total) to check the captive portal
  # close to its limits: 16 contracts, 8192 bytes, 16-character ids. Choosing one is
  # refused by Device (not in MODES): the server keeps the previous contract.
  TEST_CONTRACTS = (5..16).map do |i|
    text = "Contrat fictif n°#{i}, à ne pas choisir - Tarif réduit l'été & majoré l'hiver, \"heures creuses\" <22:00 à 06:00>. "
    {
      id: i == 16 ? 'test_contract_16' : "test_#{i}",
      name: "Test #{i}",
      description: (text * 5)[0, 430],
      note: ("Note fictive : le serveur ignore ce contrat." if i == 16)
    }.compact
  end.freeze

  def self.colors_for(mode)
    CONFIG.dig(mode.to_s, :colors) || []
  end

  def self.day_for(mode, time)
    calculator = CONFIG.dig(mode.to_s, :day_for)
    calculator ? calculator.call(time) : time.to_date
  end

  def self.set_manual_override(mode, date, color)
    key = cache_key(mode, date)
    color_int = color.to_i
    if color_int <= UNKNOWN || !colors_for(mode).include?(color_int)
      $cache.delete(key)
    else
      $cache.write(key, color_int, expires_in: 48.hours)
    end
  end

  # Single caching layer for all contracts: read the per-day cache (which manual
  # overrides also write into), else fetch fresh and cache it (unless UNKNOWN).
  def self.color_for(mode, time)
    config = CONFIG[mode.to_s]
    return UNKNOWN unless config&.dig(:fetch)

    date = config[:day_for].call(time)
    key = cache_key(mode, date)
    if color = $cache.read(key)
      return color
    end

    color = config[:fetch].call(time, date) || UNKNOWN
    $cache.write(key, color, expires_in: 3.hours) if color > UNKNOWN
    color
  end
end
