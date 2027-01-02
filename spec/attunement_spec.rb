# frozen_string_literal: true

require_relative 'spec_helper'

load_lic_class('attunement.lic', 'Attunement')

RSpec.describe Attunement do
  include GameLineFeed

  # DR-Tenuk/2027/01/2027-01-02_00-49-44.xml:6138
  let(:perceived) { 'You reach out with your senses and see blinding (21/21) streams of golden Holy mana radiating through the area.' }
  let(:settings) { OpenStruct.new }

  # Build without initialize, which parses args and trains straight away.
  def attunement(here: false, rooms: Float::INFINITY, skill: 'Attunement')
    instance = Attunement.allocate
    instance.instance_variable_set(:@here, here)
    instance.instance_variable_set(:@room_count, rooms)
    instance.instance_variable_set(:@skill_to_train, skill)
    instance.instance_variable_set(:@exp_stop_mindstate, 34)
    instance
  end

  before do
    allow(DRStats).to receive(:moon_mage?).and_return(false)
    allow(DRStats).to receive(:trader?).and_return(false)
    allow(DRCT).to receive(:walk_to).and_return(true)
    SessionVars.attunement_start_room = { 'Attunement' => 2 }
  end

  describe '#train_skill' do
    context 'with here and rooms=1' do
      it 'perceives once in the current room without reading the room list' do
        sent = bput_replying(perceived)
        runner = attunement(here: true, rooms: 1)
        expect(runner).not_to receive(:get_rooms)

        runner.train_skill(settings)

        expect(DRCT).to have_received(:walk_to).with(Room.current.id).once
        expect(sent).to eq(['perceive'])
      end

      it 'leaves the saved room rotation where the last walking run left it' do
        bput_replying(perceived)

        attunement(here: true, rooms: 1).train_skill(settings)

        expect(SessionVars.attunement_start_room).to eq('Attunement' => 2)
      end

      # The guard that resets a rotation past the end of the list must not
      # measure the saved index against the one-room list of a here run.
      it 'keeps a saved rotation index larger than the one-room list' do
        SessionVars.attunement_start_room = { 'Attunement' => 3 }
        bput_replying(perceived)

        attunement(here: true, rooms: 1).train_skill(settings)

        expect(SessionVars.attunement_start_room).to eq('Attunement' => 3)
      end

      it 'does not perceive once the skill has reached the stop mindstate' do
        DRSkill._set_xp('Attunement', 34)
        sent = bput_replying(perceived)

        attunement(here: true, rooms: 1).train_skill(settings)

        expect(sent).to be_empty
      end
    end

    context 'without here' do
      it 'walks the next room in the list and advances the rotation' do
        bput_replying(perceived)
        runner = attunement(rooms: 1)
        allow(runner).to receive(:get_rooms).and_return([10, 20, 30])

        runner.train_skill(settings)

        expect(DRCT).to have_received(:walk_to).with(30).once
        expect(SessionVars.attunement_start_room).to eq('Attunement' => 0)
      end
    end
  end

  describe '#get_perceive_command' do
    before { allow(DRStats).to receive(:moon_mage?).and_return(true) }

    # magic-training starts a new attunement run for every perceive, so the
    # rotation has to carry over from one run to the next.
    it 'carries the lunar perceive rotation over to the next run' do
      commands = Array.new(4) { attunement(here: true, rooms: 1).get_perceive_command }

      expect(commands).to eq(['perceive mana', 'perceive moons in sky', 'perceive planets', 'perceive mana'])
    end
  end

  describe 'lunar perceives' do
    # DR-Saelia/2024/01/2024-01-02-1.log.gz:75662
    let(:mana_reply) { ['You reach out with your senses and see glaring (19/21) streams of cold, white Lunar mana available for the Fabrication book.', 'Roundtime: 3 sec.'] }
    # DR-Saelia/2024/01/2024-01-02-1.log.gz:75674-75677 and 75683 (Yavash's lines left out)
    let(:moons_reply) do
      ['Katamba is a third quarter moon, low in the western sky.',
       "You're certain that Katamba is twenty-three degrees above the western horizon.",
       'It is contributing a moderate (4/7) amount of mana.',
       'Xibar is a waning crescent moon and is not visible.  Although you cannot see it, you can sense it should rise in about 6 anlaen.',
       'Roundtime: 9 sec.']
    end
    # DR-Saelia/2024/01/2024-01-02-1.log.gz:75645, 75646, 75655 and 75656 (eight planets left out)
    let(:planets_reply) do
      ['The sun is deep within perceivable range.',
       'The planet Verena is deep within perceivable range.',
       'The planet Amlothi is within perceivable range.',
       'Roundtime: 3 sec.']
    end

    before { allow(DRStats).to receive(:moon_mage?).and_return(true) }

    # magic-training promises one perceive per run; before, every run after
    # the first sent moons, planets and then mana, because only mana's reply
    # counted as success.
    it 'sends one command per here rooms=1 run, rotating mana, moons and planets' do
      sent = bput_replying_to('perceive mana' => mana_reply, 'perceive moons in sky' => moons_reply, 'perceive planets' => planets_reply)

      3.times { attunement(here: true, rooms: 1).train_skill(settings) }

      expect(sent).to eq(['perceive mana', 'perceive moons in sky', 'perceive planets'])
    end

    it 'still tries the next command when something in the room interferes' do
      # DR-Saelia/2026/02/2026-02-22_00-41-43.log.gz:28170
      interfering = ['Something in the area is interfering with your ability to perceive power.']
      sent = bput_replying_to('perceive mana' => interfering, 'perceive moons in sky' => moons_reply)

      attunement(here: true, rooms: 1).train_skill(settings)

      expect(sent).to eq(['perceive mana', 'perceive moons in sky'])
    end
  end

  # The argument lists the other scripts send must parse the way they mean.
  describe 'arguments from calling scripts' do
    def start_with(*argv)
      $parse_args_model = true
      $script_vars = ArgParserModel.caller_vars(argv)
      $test_settings = OpenStruct.new(attunement_target_increment: 17)
      stub_const('CharSettings', { 'rooms' => {} })
      trained = nil
      allow_any_instance_of(Attunement).to receive(:train_skill) { |instance, _settings| trained = instance }
      Attunement.new
      trained
    end

    # Not an Empath here: the harness's public `health` answers
    # args.health on the parsed OpenStruct, which Lich (no global `health`)
    # leaves nil, and would turn this into a health walk.
    it "reads magic-training's 'here rooms=1' as one perceive in place" do
      run = start_with('here', 'rooms=1')

      expect(run.instance_variable_get(:@here)).to be_truthy
      expect(run.instance_variable_get(:@room_count)).to eq(1)
      expect(run.instance_variable_get(:@skill_to_train)).to eq('Attunement')
    end

    it "reads 'health 12' as an Empathy walk for 12 mindstates" do
      allow(DRStats).to receive(:empath?).and_return(true)
      DRSkill._set_xp('Empathy', 18)

      run = start_with('health', '12')

      expect(run.instance_variable_get(:@here)).to be_falsey
      expect(run.instance_variable_get(:@skill_to_train)).to eq('Empathy')
      expect(run.instance_variable_get(:@exp_stop_mindstate)).to eq(30)
    end
  end
end

# crossing-training's Empathy turn runs `attunement health <n> rooms=10` and
# relies on rooms= to end the walk when Empathy stalls below its target, and on
# attunement keeping its place so the next turn carries on from there (the
# startup checks that decide that are covered further down).
RSpec.describe 'Attunement#train_skill room bound' do
  let(:rooms) { [101, 102, 103, 104, 105, 106, 107] }
  let(:walked) { [] }
  let(:stop_walk) { Class.new(StandardError) }

  # An instance in the state #initialize leaves for `attunement health 12
  # rooms=<room_count>` at Empathy 18.
  def walker(room_count)
    Attunement.allocate.tap do |a|
      a.instance_variable_set(:@skill_to_train, 'Empathy')
      a.instance_variable_set(:@room_count, room_count)
      a.instance_variable_set(:@exp_stop_mindstate, 30)
      allow(a).to receive(:get_rooms).and_return(rooms)
      allow(a).to receive(:train_skill_in_room) { |room_id| walked << room_id }
    end
  end

  before do
    SessionVars.attunement_start_room = { 'Empathy' => 0 }
    DRSkill._set_xp('Empathy', 18)
  end

  it 'walks exactly rooms= rooms, wrapping the list, when Empathy never moves' do
    walker(10).train_skill({})

    expect(walked).to eq([101, 102, 103, 104, 105, 106, 107, 101, 102, 103])
  end

  it 'starts the next run where the last one stopped' do
    walker(10).train_skill({})
    walked.clear

    walker(3).train_skill({})

    expect(walked).to eq([104, 105, 106])
  end

  it 'stops before rooms= once Empathy reaches the target' do
    a = walker(10)
    allow(a).to receive(:train_skill_in_room) do |room_id|
      walked << room_id
      DRSkill._set_xp('Empathy', 30) if walked.size == 2
    end

    a.train_skill({})

    expect(walked).to eq([101, 102])
  end

  it 'without rooms= only stops when Empathy reaches the target' do
    a = walker(Float::INFINITY)
    allow(a).to receive(:train_skill_in_room) do |room_id|
      walked << room_id
      raise stop_walk, 'still walking' if walked.size == 50
    end

    expect { a.train_skill({}) }.to raise_error(stop_walk, 'still walking')
    expect(walked.size).to eq(50)
  end
end

# The whole start, #initialize included, as Lich 5.27 runs it: CharSettings
# hands a saved container back wrapped in a SettingsProxy
# (lib/common/settings.rb wrap_value_if_container). The proxy's class is not
# Hash, while is_a?, == and != answer for the wrapped value
# (lib/common/settings/settings_proxy.rb), and a write through it is saved.
RSpec.describe 'Attunement startup keeps its place between runs' do
  let(:rooms) { [101, 102, 103, 104, 105, 106, 107] }
  let(:walked) { [] }

  let(:proxy_class) do
    Class.new do
      attr_reader :target

      def initialize(target)
        @target = target
      end

      def is_a?(klass)
        @target.is_a?(klass)
      end

      def ==(other)
        @target == (other.respond_to?(:target) ? other.target : other)
      end

      def !=(other)
        !(self == other)
      end

      def empty?
        @target.empty?
      end

      def [](key)
        value = @target[key]
        value.is_a?(Hash) || value.is_a?(Array) ? self.class.new(value) : value
      end

      def []=(key, value)
        @target[key] = value
      end
    end
  end

  let(:char_settings) do
    store = {}
    wrap = proxy_class
    Object.new.tap do |cs|
      cs.define_singleton_method(:[]) do |name|
        value = store[name]
        value.is_a?(Hash) || value.is_a?(Array) ? wrap.new(value) : value
      end
      cs.define_singleton_method(:[]=) { |name, value| store[name] = value }
    end
  end

  before do
    stub_const('CharSettings', char_settings)
    DRStats.guild = 'Empath'
    DRSkill._set_xp('Empathy', 18)
    $test_settings = OpenStruct.new(hometown: 'Shard', perceive_health_rooms: rooms, attunement_target_increment: 17)
    $parse_args_model = true
  end

  # Runs `;attunement <argv>` once and returns the rooms it walked.
  def run_attunement(*argv)
    $script_vars = [argv.join(' '), *argv]
    walked.clear
    instance = Attunement.allocate
    allow(instance).to receive(:train_skill_in_room) { |room_id| walked << room_id }
    instance.send(:initialize)
    walked.dup
  end

  it 'starts the second run in the same login at the room after the first run stopped' do
    expect(run_attunement('health', '12', 'rooms=3')).to eq([101, 102, 103])

    expect(run_attunement('health', '12', 'rooms=3')).to eq([104, 105, 106])
  end

  it 'starts over at the first room when asked to reset' do
    run_attunement('health', '12', 'rooms=3')

    expect(run_attunement('health', '12', 'rooms=3', 'reset')).to eq([101, 102, 103])
  end

  it 'starts over at the first room when the room list changes' do
    run_attunement('health', '12', 'rooms=3')
    $test_settings.perceive_health_rooms = [201, 202, 203, 204]

    expect(run_attunement('health', '12', 'rooms=3')).to eq([201, 202, 203])
  end

  it 'loads the setup profiles named by the leftover arguments' do
    run_attunement('health', '12', 'rooms=1', 'shard')

    expect($settings_called_with).to eq(['shard'])
  end

  it 'loads only the setup file when no profile is named' do
    run_attunement('health', '12', 'rooms=1')

    expect($settings_called_with).to eq([])
  end
end
