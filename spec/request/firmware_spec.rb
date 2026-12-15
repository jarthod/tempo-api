require 'app_helper'

RSpec.describe 'Firmware updates' do
  let(:json) { JSON.parse(last_response.body) }
  let(:key) { OpenSSL::PKey::EC.generate('prime256v1') } # throwaway key
  let(:binary) { "\xE9firmware".b }
  let(:update) { json['actions'].find { _1['action'] == 'updateFirmware' } }
  before do
    stub_const('Firmware::PUBLIC_KEYS', [OpenSSL::PKey::EC.generate('prime256v1'), key])
    travel_to Time.utc(2026, 12, 15, 12)
  end

  after { FileUtils.rm_f(Dir.glob(File.join(Firmware.dir, '*'))) }

  def sign(version) = key.sign('SHA256', binary + "TEMPORB-FW:#{version}".b)
  def publish(version, channel: 'beta')
    Firmware.publish("temporb-#{version}.bin", binary, sign(version)).tap { _1.update!(channel:) }
  end

  def sync(fw, id: '569dc4da3bd8')
    post "/?id=#{id}&today=1&tomorrow=2", { fw: }.compact.to_json, 'CONTENT_TYPE' => 'application/json'
    expect(last_response).to be_ok
  end

  def upload(*files)
    parts = files.map do |name, content|
      Rack::Test::UploadedFile.new(StringIO.new(content), 'application/octet-stream', true, original_filename: name)
    end
    post '/admin/firmware', files: parts
    expect(last_response.status).to eq(303).or eq(302)
    last_request.session['flash']
  end

  it "has the two real public keys, P-256 and without private part" do
    keys = Dir['config/firmware_keys/*.pem'].map { OpenSSL::PKey.read(File.read(_1)) }
    expect(keys.map { [_1.group.curve_name, _1.private?] }).to eq([['prime256v1', false]] * 2)
  end

  describe "update action" do
    it "offers a stable version at night, with a downloadable binary" do
      firmware = publish('1.2.0', channel: 'stable')
      sync('1.1.0')
      expect(update).to include('version' => '1.2.0', 'size' => binary.bytesize, 'signature' => firmware.signature,
        'url' => 'http://example.org/firmware/1.2.0.bin')
      expect(Time.iso8601(update['timing'])).to be_between(Time.utc(2026, 12, 16, 0), Time.utc(2026, 12, 16, 3))
      expect(Device.last.firmware_version).to eq('1.1.0')

      get update['url']
      expect(last_response.body.b).to eq(binary)
      expect(last_response.headers['Content-Length']).to eq(binary.bytesize.to_s)
    end

    it "offers a beta version to beta devices only" do
      publish('1.2.0', channel: 'stable')
      publish('1.10.0')
      sync('1.1.0')
      expect(update['version']).to eq('1.2.0')
      Device.last.update!(beta: true)
      sync('1.1.0')
      expect(JSON.parse(last_response.body)['actions'].last['version']).to eq('1.10.0')
    end

    it "offers an immediate beta version right away, to beta devices only" do
      publish('1.2.0').update!(immediate: true)
      sync('1.1.0')
      expect(last_response.body).not_to include('updateFirmware')
      Device.last.update!(beta: true)
      sync('1.1.0')
      action = JSON.parse(last_response.body)['actions'].last
      expect(action).to include('version' => '1.2.0', 'timing' => '2026-12-15T12:00:00Z')
    end

    it "offers nothing to an up to date, newer, or legacy device" do
      publish('1.2.0', channel: 'stable')
      ['1.2.0', '1.10.0', 'foo', nil].each do |version|
        sync(version)
        expect(last_response.body).not_to include('updateFirmware')
      end
      get '/?id=569dc4da3bd8&today=1&tomorrow=2'
      expect(last_response.body).not_to include('updateFirmware')
    end

    it "offers nothing if the binary is missing" do
      File.delete(publish('1.2.0', channel: 'stable').path)
      sync('1.1.0')
      expect(update).to be_nil
      get '/firmware/1.2.0.bin'
      expect(last_response.status).to eq(404)
    end
  end

  describe ".update_time" do
    { "before midnight" => [[2026, 7, 1, 23, 30], [2, 1], [2, 4]],
      "before the window" => [[2026, 7, 1, 0, 30], [1, 1], [1, 4]],
      "within the window" => [[2026, 7, 1, 3, 30], [1, 3, 30], [1, 4]],
      "after the window" => [[2026, 7, 1, 4, 0], [2, 1], [2, 4]] }.each do |name, (now, from, to)|
      it "is in the next window #{name}" do
        zone = ActiveSupport::TimeZone['Europe/Paris']
        times = Array.new(50) { Firmware.update_time(zone.local(*now)) }
        expect(times).to all(be_between(zone.local(2026, 7, *from), zone.local(2026, 7, *to)))
      end
    end
  end

  describe "admin" do
    it "requires the password" do
      post '/admin/firmware'
      expect(last_response.status).to eq(401)
      post '/admin/firmware/1/stable'
      expect(last_response.status).to eq(401)
      post '/admin/firmware/1/immediate'
      expect(last_response.status).to eq(401)
      delete '/admin/firmware/1'
      expect(last_response.status).to eq(401)
      post '/admin/beta', id: '1', beta: '1'
      expect(last_response.status).to eq(401)
    end

    context "with password" do
      before { basic_authorize 'admin', 'test' }

      it "publishes on beta, then stable, then removes" do
        flash = upload(['temporb-1.2.0.sig', sign('1.2.0')], ['temporb-1.2.0.bin', binary])
        expect(flash).to eq('notice' => "Firmware 1.2.0 publié sur le canal bêta.")
        firmware = Firmware.last
        expect(firmware.channel).to eq('beta')
        expect(File.binread(firmware.path)).to eq(binary)

        post "/admin/firmware/#{firmware.id}/stable"
        expect(firmware.reload.channel).to eq('stable')
        delete "/admin/firmware/#{firmware.id}"
        expect(Firmware.count).to eq(0)
        expect(File.exist?(firmware.path)).to be(false)
      end

      it "sends a beta version immediately, never a stable one" do
        firmware = publish('1.2.0')
        post "/admin/firmware/#{firmware.id}/immediate"
        expect(firmware.reload.immediate).to be(true)
        post "/admin/firmware/#{firmware.id}/stable"
        expect(firmware.reload).to have_attributes(channel: 'stable', immediate: false)
        post "/admin/firmware/#{firmware.id}/immediate"
        expect(firmware.reload.immediate).to be(false)
      end

      it "refuses requests coming from another site" do
        firmware = publish('1.2.0')
        ['http://evil.example', 'null'].each do |origin|
          post "/admin/firmware/#{firmware.id}/stable", {}, 'HTTP_ORIGIN' => origin
          expect(last_response.status).to eq(403)
        end
        expect(firmware.reload.channel).to eq('beta')
        post "/admin/firmware/#{firmware.id}/stable", {}, 'HTTP_ORIGIN' => 'http://example.org'
        expect(firmware.reload.channel).to eq('stable')
      end

      it "refuses a wrong signature, a renamed or a modified file" do
        [['1.2.0', binary, 'garbage'], ['1.3.0', binary, sign('1.2.0')], ['1.2.0', binary + 'x', sign('1.2.0')],
         ['1.2.0', binary, OpenSSL::PKey::EC.generate('prime256v1').sign('SHA256', binary + 'TEMPORB-FW:1.2.0')]].each do |version, bin, sig|
          flash = upload(["temporb-#{version}.bin", bin], ["temporb-#{version}.sig", sig])
          expect(flash['alert']).to include('Signature invalide')
        end
        expect(Firmware.count).to eq(0)
        expect(Dir.children(Firmware.dir)).to be_empty
      end

      it "refuses missing files, bad names and already published versions" do
        expect(upload(['temporb-1.2.0.bin', binary])['alert']).to include('deux fichiers')
        expect(upload(['../1.2.0.bin', binary], ['a.sig', 'x'])['alert']).to include('Version invalide')
        publish('1.2.0')
        expect(upload(['temporb-1.2.0.bin', binary], ['temporb-1.2.0.sig', sign('1.2.0')])['alert']).to include('déjà publiée')
        expect(File.exist?(Firmware.last.path)).to be(true)
      end

      it "adds and removes beta devices" do
        device = Device.create!(id: 95235612490712)
        post '/admin/beta', id: '569DC4DA3BD8', beta: '1'
        expect(device.reload.beta).to be(true)
        post '/admin/beta', id: device.id
        expect(device.reload.beta).to be(false)
        post '/admin/beta', id: '123', beta: '1'
        expect(last_request.session['flash']['alert']).to include("Aucun Temp'Orb")
      end
    end
  end
end
