require 'app_helper'

RSpec.describe 'Temp\'Orb config backup' do
  let(:json) { JSON.parse(last_response.body) }
  let(:now) { Time.utc(2026, 12, 15, 12, 0, 0) }
  before { travel_to now }

  # today/tomorrow given so no color API is called
  def sync(body)
    post '/?id=569dc4da3bd8&today=1&tomorrow=2', body.is_a?(String) ? body : body.to_json, 'CONTENT_TYPE' => 'application/json'
    expect(last_response).to be_ok
  end

  describe 'GET /contracts' do
    it "lists the contracts for the captive portal, with a note for HP/HC only" do
      get '/contracts'
      expect(last_response).to be_ok
      contracts = json['contracts']
      expect(contracts.first(4).map { _1['id'] }).to eq(%w(tempo ejp zen_flex hphc))
      expect(contracts.size).to eq(16) # DEV ONLY: fake contracts
      expect(contracts.map { _1['id'] }).to all(match(/\A[a-z0-9_]{1,16}\z/))
      expect(last_response.body.bytesize).to be_between(7000, 8192)
      expect(contracts.first).to eq('id' => 'tempo', 'name' => 'Tempo', 'description' => Contract.description_for('tempo'))
      expect(contracts[3]['note']).to include('config.temporb.fr')
      expect(last_response.headers['Set-Cookie']).to be_nil
    end
  end

  describe 'POST /' do
    it "applies a contract chosen in the captive portal (pending), even HP/HC without hours" do
      sync(config: { mode: 'hphc', pending: true })
      device = Device.find(95235612490712)
      expect(device.mode).to eq('hphc')
      expect(device.config_updated_at).to eq(now)
      expect(json['config']).to eq('mode' => 'hphc', 'settings' => {}, 'updated_at' => '2026-12-15T12:00:00Z')
      expect(json['mode']).to eq('hphc')
      expect(json['actions']).not_to be_empty
    end

    it "keeps the server settings when the portal choice is applied" do
      Device.create!(id: 95235612490712, mode: 'hphc', settings: { 'hc_ranges' => [['22:00', '06:00']] })
      sync(config: { mode: 'tempo', settings: { 'hc_ranges' => [['01:00', '02:00']] }, pending: true })
      expect(json['config']['mode']).to eq('tempo')
      expect(json['config']['settings']).to eq('hc_ranges' => [['22:00', '06:00']])
    end

    it "ignores an unknown contract and sends back the server copy" do
      Device.create!(id: 95235612490712, mode: 'ejp', config_updated_at: 1.day.ago)
      sync(config: { mode: 'foo', pending: true })
      expect(Device.find(95235612490712).mode).to eq('ejp')
      expect(json['config']).to eq('mode' => 'ejp', 'settings' => {}, 'updated_at' => '2026-12-14T12:00:00Z')
    end

    it "restores a lost server copy from the device backup" do
      backup = { mode: 'hphc', settings: { hc_ranges: [['22:30', '06:30']] }, updated_at: '2026-10-01T08:00:00Z' }
      sync(config: backup, first_seen: '2025-02-11T16:06:13Z')
      device = Device.find(95235612490712)
      expect(device.mode).to eq('hphc')
      expect(device.hc_ranges).to eq([['22:30', '06:30']])
      expect(device.config_updated_at).to eq(Time.utc(2026, 10, 1, 8))
      expect(device.created_at).to eq(Time.utc(2025, 2, 11, 16, 6, 13))
      expect(json['config']['updated_at']).to eq('2026-10-01T08:00:00Z')
      expect(json['first_seen']).to eq('2025-02-11T16:06:13Z')
    end

    it "keeps a more recent change made on the config page" do
      Device.create!(id: 95235612490712, mode: 'ejp', config_updated_at: Time.utc(2026, 12, 1))
      sync(config: { mode: 'tempo', settings: {}, updated_at: '2026-10-01T08:00:00Z' })
      expect(Device.find(95235612490712).mode).to eq('ejp')
      expect(json['config']).to eq('mode' => 'ejp', 'settings' => {}, 'updated_at' => '2026-12-01T00:00:00Z')
    end

    it "ignores an invalid, oversized or future backup" do
      Device.create!(id: 95235612490712, mode: 'ejp', config_updated_at: Time.utc(2026, 1, 1))
      sync(config: { mode: 'hphc', settings: { hc_ranges: '22:00' }, updated_at: '2026-10-01T08:00:00Z' })
      sync(config: { mode: 'tempo', settings: { big: 'x' * 600 }, updated_at: '2026-10-01T08:00:00Z' })
      sync(config: { mode: 'tempo', settings: {}, updated_at: '2027-01-01T00:00:00Z' })
      device = Device.find(95235612490712)
      expect(device.mode).to eq('ejp')
      expect(device.settings).to be_nil
    end

    it "dates a server copy that was never dated so the device can back it up" do
      Device.create!(id: 95235612490712, mode: 'ejp', created_at: Time.utc(2025, 3, 1))
      sync({})
      expect(json['config']).to eq('mode' => 'ejp', 'settings' => {}, 'updated_at' => '2025-03-01T00:00:00Z')
      expect(json['first_seen']).to eq('2025-03-01T00:00:00Z')
    end

    it "only moves the first connection back, and not before 2024" do
      Device.create!(id: 95235612490712, created_at: Time.utc(2025, 3, 1))
      sync(first_seen: '2025-06-01T00:00:00Z')
      sync(first_seen: '2023-12-31T00:00:00Z')
      sync(first_seen: 'garbage')
      expect(Device.find(95235612490712).created_at).to eq(Time.utc(2025, 3, 1))
    end

    it "still sends the colors when the body is not valid JSON" do
      sync('{not json')
      expect(json['mode']).to eq('tempo')
      expect(json['actions']).not_to be_empty
      expect(json['config']['mode']).to eq('tempo')
    end
  end

  it "GET / (legacy firmware) is unchanged" do
    get '/?id=569dc4da3bd8&today=1&tomorrow=2'
    expect(last_response).to be_ok
    expect(json.keys).to eq(%w(mode time actions))
  end

  it "the config page dates its changes and still requires HP/HC hours" do
    device = Device.create!(id: 95235612490712, mode: 'tempo')
    patch '/id/569dc4da3bd8', mode: 'ejp'
    expect(device.reload.config_updated_at).to eq(now)

    patch '/id/569dc4da3bd8', mode: 'hphc', hc_night_start: '', hc_night_end: ''
    expect(last_response.status).to eq(422)
    patch '/id/569dc4da3bd8', mode: 'hphc'
    expect(last_response.status).to eq(422)
    expect(device.reload.mode).to eq('ejp')
  end
end
