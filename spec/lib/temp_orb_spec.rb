require 'app_helper'

RSpec.describe TempOrb do
  describe ".dim_leds" do
    it "halves RGB values" do
      expect(TempOrb.dim_leds(RGB: [220, 172, 120], FX: "none")).to eq(RGB: [110, 86, 60], FX: "none")
    end

    it "halves secondaryRGB when present" do
      leds = { RGB: [220, 172, 120], FX: "breathingRingHalf", secondaryRGB: [255, 0, 0] }
      expect(TempOrb.dim_leds(leds)).to eq(RGB: [110, 86, 60], FX: "breathingRingHalf", secondaryRGB: [127, 0, 0])
    end

    it "does not mutate the original" do
      original = { RGB: [200, 100, 50], FX: "none" }
      TempOrb.dim_leds(original)
      expect(original[:RGB]).to eq([200, 100, 50])
    end
  end

  describe ".dim_action" do
    it "dims both topLEDs and bottomLEDs" do
      action = {
        action: "updateLEDs", timing: "initial",
        topLEDs: { RGB: [255, 0, 0], FX: "breathingRingHalf" },
        bottomLEDs: { RGB: [12, 105, 255], FX: "none" },
      }
      dimmed = TempOrb.dim_action(action)
      expect(dimmed[:topLEDs]).to eq(RGB: [127, 0, 0], FX: "breathingRingHalf")
      expect(dimmed[:bottomLEDs]).to eq(RGB: [6, 52, 127], FX: "none")
    end

    it "preserves timing and action type" do
      action = {
        action: "updateLEDs", timing: "2026-01-09T19:00:00Z",
        topLEDs: { RGB: [100, 100, 100], FX: "none" },
        bottomLEDs: { RGB: [100, 100, 100], FX: "none" },
      }
      dimmed = TempOrb.dim_action(action)
      expect(dimmed[:action]).to eq("updateLEDs")
      expect(dimmed[:timing]).to eq("2026-01-09T19:00:00Z")
    end

    it "handles secondaryRGB" do
      action = {
        action: "updateLEDs", timing: "initial",
        topLEDs: { RGB: COLORS[BONIF][0..2], FX: "none", secondaryRGB: [255, 0, 0] },
        bottomLEDs: { RGB: [12, 105, 255], FX: "none" },
      }
      dimmed = TempOrb.dim_action(action)
      expect(dimmed[:topLEDs][:secondaryRGB]).to eq([127, 0, 0])
    end

    it "does not mutate the original" do
      action = {
        action: "updateLEDs", timing: "initial",
        topLEDs: { RGB: [200, 100, 50], FX: "none" },
        bottomLEDs: { RGB: [100, 200, 50], FX: "none" },
      }
      TempOrb.dim_action(action)
      expect(action[:topLEDs][:RGB]).to eq([200, 100, 50])
      expect(action[:bottomLEDs][:RGB]).to eq([100, 200, 50])
    end
  end

  describe ".apply_dimming" do
    # Winter: sunrise 08:42 (clamped to 08:00), sunset 17:13 (clamped to 20:00)
    # Summer: sunrise 05:46 (unclamped), sunset 21:57 (unclamped)

    let(:red_blue_action) {
      { action: "updateLEDs", timing: "initial",
        topLEDs: { RGB: COLORS[RED], FX: "none" }, bottomLEDs: { RGB: COLORS[BLUE], FX: "none" } }
    }

    it "dims actions during night (winter, 21h)" do
      travel_to Time.new(2026, 1, 9, 21, 0, 0, "+01:00") # 21:00 CET, after clamped sunset (20:00)
      result = TempOrb.apply_dimming([red_blue_action], Time.now)
      led = result.find { _1[:timing] == "initial" }
      expect(led[:topLEDs][:RGB]).to eq(COLORS[RED].map { _1 / 2 })
      expect(led[:bottomLEDs][:RGB]).to eq(COLORS[BLUE].map { _1 / 2 })
    end

    it "does not dim actions during daytime (winter, 15h)" do
      travel_to Time.new(2026, 1, 9, 15, 0, 0, "+01:00") # 15:00 CET, before clamped sunset
      result = TempOrb.apply_dimming([red_blue_action], Time.now)
      led = result.find { _1[:timing] == "initial" }
      expect(led[:topLEDs][:RGB]).to eq(COLORS[RED])
      expect(led[:bottomLEDs][:RGB]).to eq(COLORS[BLUE])
    end

    it "inserts sunset transition action (summer)" do
      travel_to Time.new(2026, 6, 20, 20, 0, 0, "+02:00") # 20:00 CEST, before sunset ~21:57
      bright_action = { **red_blue_action, timing: Time.now.utc.iso8601 }
      result = TempOrb.apply_dimming([bright_action], Time.now)
      sunset_action = result.find { _1[:timing] == "2026-06-20T19:57:00Z" }
      expect(sunset_action).to be_present
      expect(sunset_action[:topLEDs][:RGB]).to eq(COLORS[RED].map { _1 / 2 })
    end

    it "inserts sunrise transition action (summer)" do
      travel_to Time.new(2026, 6, 20, 3, 0, 0, "+02:00") # 03:00 CEST, before sunrise ~05:46
      night_action = { **red_blue_action, timing: Time.now.utc.iso8601 }
      result = TempOrb.apply_dimming([night_action], Time.now)
      sunrise_action = result.find { _1[:timing] == "2026-06-20T03:46:00Z" }
      expect(sunrise_action).to be_present
      expect(sunrise_action[:topLEDs][:RGB]).to eq(COLORS[RED]) # full brightness
    end

    it "does not insert solar transitions at or after error_noData" do
      travel_to Time.new(2026, 1, 9, 21, 0, 0, "+01:00")
      error_no_data = { action: "error_noData", timing: "2026-01-09T23:00:00Z" }
      result = TempOrb.apply_dimming([red_blue_action, error_no_data], Time.now)

      expect(result.select { _1[:action] == "updateLEDs" }.map { _1[:timing] }).to eq(["initial"])
      expect(result).to include(error_no_data)
    end

    it "does not touch non-LED actions" do
      travel_to Time.new(2026, 1, 9, 22, 0, 0, "+01:00")
      sync = { action: "syncAPI", timing: "2026-01-09T22:30:00Z" }
      result = TempOrb.apply_dimming([red_blue_action, sync], Time.now)
      expect(result).to include(sync)
    end
  end

  describe ".actions_for ordering" do
    let(:now) { Time.new(2026, 1, 9, 21, 0, 0, "+01:00") }

    it "orders actions by time for every contract" do
      cases = [
        [now, "tempo", {}, RED, BLUE],
        [now, "ejp", {}, RED, BLUE],
        [Time.new(2026, 1, 9, 12, 30, 0, "+01:00"), "zen_flex", {}, RED, BLUE],
        [Time.new(2026, 1, 9, 20, 30, 0, "+01:00"), "hphc", { hc_ranges: [["22:00", "06:00"]] }, nil, nil],
        [now, "hphc", {}, nil, nil],
      ]

      cases.each do |time, mode, settings, today, tomorrow|
        actions = TempOrb.actions_for(time, mode:, settings:, today:, tomorrow:)
        scheduled = actions.drop(1)

        expect(actions.first[:timing]).to eq("initial"), mode
        expect(actions.map { _1[:action] }).to include("syncAPI")
        expect(scheduled.map { Time.parse(_1[:timing]) }).to eq(scheduled.map { Time.parse(_1[:timing]) }.sort), mode
      end
    end

    it "keeps the order of actions with the same timing (the last one wins)" do
      # Winter: sunset is at the end of the peak hours (20:00), both update the LEDs
      actions = TempOrb.actions_for(Time.new(2026, 1, 1, 1, 17, 0, "+01:00"), mode: "zen_flex", today: RED, tomorrow: BLUE)
      effects = actions.select { _1[:timing] == "2026-01-01T19:00:00Z" }.map { _1[:topLEDs][:FX] }

      expect(effects).to eq(["breathingRingHalf", "none"])
    end

    it "orders error_noData by timing rather than action type" do
      actions = TempOrb.actions_for(now, mode: "hphc", settings: {})
      error_index = actions.index { _1[:action] == "error_noData" }
      sync_index = actions.index { _1[:action] == "syncAPI" }

      expect(error_index).to be < sync_index
    end

    it "places syncAPI between LED actions when its time falls between their timings" do
      actions = TempOrb.actions_for(now, mode: "tempo", today: RED, tomorrow: BLUE)
      sync_index = actions.index { _1[:action] == "syncAPI" }

      expect(actions[sync_index - 1][:action]).to eq("updateLEDs")
      expect(actions[sync_index + 1][:action]).to eq("updateLEDs")
      expect(Time.parse(actions[sync_index - 1][:timing])).to be < Time.parse(actions[sync_index][:timing])
      expect(Time.parse(actions[sync_index][:timing])).to be < Time.parse(actions[sync_index + 1][:timing])
    end

    it "does not schedule LED actions after midnight when Zen Flex tomorrow is unknown" do
      time = Time.new(2026, 10, 27, 15, 56, 4, "+01:00")
      actions = TempOrb.actions_for(time, mode: "zen_flex", today: ECO, tomorrow: UNKNOWN)
      error_no_data = actions.find { _1[:action] == "error_noData" }
      scheduled_leds = actions.select { _1[:action] == "updateLEDs" && _1[:timing] != "initial" }

      expect(error_no_data[:timing]).to eq("2026-10-27T23:00:00Z")
      expect(scheduled_leds).not_to be_empty
      expect(scheduled_leds.map { Time.parse(_1[:timing]) }.max).to be < Time.parse(error_no_data[:timing])
      expect(actions.map { _1[:timing] }).not_to include("2026-10-28T06:28:00Z", "2026-10-28T19:00:00Z")
    end

    it "does not schedule LED actions when today's Zen Flex color is unknown" do
      time = Time.new(2026, 10, 27, 15, 56, 4, "+01:00")
      actions = TempOrb.actions_for(time, mode: "zen_flex", today: UNKNOWN, tomorrow: RED)
      initial = actions.find { _1[:timing] == "initial" }
      scheduled_leds = actions.select { _1[:action] == "updateLEDs" && _1[:timing] != "initial" }
      error_no_data = actions.find { _1[:action] == "error_noData" }

      expect(initial[:topLEDs][:RGB]).to eq(COLORS[UNKNOWN])
      expect(initial[:bottomLEDs][:RGB]).to eq(COLORS[UNKNOWN])
      expect(scheduled_leds).to be_empty
      expect(error_no_data[:timing]).to eq("2026-10-27T14:56:04Z")
    end
  end
end
