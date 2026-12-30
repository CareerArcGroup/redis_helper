require 'test_helper'
require 'yaml'

describe Redis::RedisHelper do
  before(:all) do
    config_path = "redis.yml"

    if File.exist?(config_path)
      Redis::RedisHelper.redis = Redis.new(YAML.load(File.read(config_path)))
    else
      puts "No redis.yml file found in root directory, using default connection settings..."
      Redis::RedisHelper.redis = Redis.new
    end

    class Redis::RedisBackedObject
      include Redis::RedisHelper

      # all redis-backed object must
      # define a (unique) id property
      def id; 42 end

      value :first_name
      value :updated_at, :marshal => true
      value :key_location, :expiration => 10
      value :milk, :expire_at => Time.now + 100
      value :proc_expiration, expire_at: -> { Time.now + 100 }
      value :current_galaxy, :global => true
      counter :num_grapes
      list :shopping_list, :marshal => true
      list :purchased_items, :marshal => true
      set :numbers, :marshal => true
      sorted_set :high_scores
      hash_set :user_info, :marshal => true
      lock :shared_state, :timeout => 1, :poll_interval => 1
    end

    @obj = Redis::RedisBackedObject.new
  end

  describe 'A redis-backed object' do
    describe 'A simple value property' do
      it 'should store the value in redis' do
        key = @obj.first_name.key
        @obj.first_name = "John"

        expect(Redis::RedisHelper.redis.get(key)).to eq "John"
      end

      it 'should retrieve the value from redis' do
        key = @obj.first_name.key
        Redis::RedisHelper.redis.set(key, 'Randall')

        expect(@obj.first_name).to eq "Randall"
      end

      it 'should handle nil values' do
        @obj.first_name = 'Lorax'
        expect(@obj.first_name).to eq "Lorax"

        @obj.first_name = nil
        expect(@obj.first_name).to be_nil
      end

      it 'should handle class variables' do
        Redis::RedisBackedObject.current_galaxy = "Milky Way"
        expect(Redis::RedisBackedObject.current_galaxy).to eq "Milky Way"
      end

      it 'should marshal objects when configured to do so' do
        @obj.updated_at = Time.now
        expect(@obj.updated_at.value.class).to eq Time
      end

      it 'should respect value expiration (absolute)' do
        @obj.milk = 'Yummy'

        expect(@obj.milk).to eq 'Yummy'
        expect(@obj.milk.ttl).to be > 0
        expect(@obj.milk.ttl).to be <= 100
      end

      it 'should respect value expiration (relative)' do
        @obj.key_location = 'On my desk'

        expect(@obj.key_location).to eq 'On my desk'
        expect(@obj.key_location.ttl).to be > 0
        expect(@obj.key_location.ttl).to be <= 10
      end

      it 'should respect value of expiration (dynamic)' do
        @obj.proc_expiration = '1'

        expect(@obj.proc_expiration).to eq('1')
        expect(@obj.proc_expiration.ttl).to be > 0
        expect(@obj.proc_expiration.ttl).to be <= 100
      end

      it 'should support counters' do
        @obj.num_grapes.reset
        expect(@obj.num_grapes).to eq 0
        expect(@obj.num_grapes.increment).to eq 1
        expect(@obj.num_grapes).to eq 1
        expect(@obj.num_grapes.decrement).to eq 0
        expect(@obj.num_grapes).to eq 0
        expect(@obj.num_grapes.get_set(10)).to eq 0
        expect(@obj.num_grapes).to eq 10
      end

      it 'should support rewindable blocks for counters' do
        @obj.num_grapes.reset
        @obj.num_grapes.increment { |count| 'nice!' }

        expect(@obj.num_grapes).to eq(1)

        @obj.num_grapes.increment { |count| nil }

        expect(@obj.num_grapes).to eq(1)

        @obj.num_grapes.increment(5) { |count| 'super nice!' }

        expect(@obj.num_grapes).to eq(6)
      end
    end

    describe 'A list property' do
      it 'should handle lists of simple values' do
        @obj.shopping_list.clear!

        expect(@obj.shopping_list).to be_empty

        @obj.shopping_list << 'zebras'

        expect(@obj.shopping_list).to eq %w(zebras)

        @obj.shopping_list.clear!

        expect(@obj.shopping_list).to be_empty

        @obj.shopping_list << 'apples'

        expect(@obj.shopping_list).to eq %w(apples)

        @obj.shopping_list.unshift 'bananas'

        expect(@obj.shopping_list.to_s).to eq 'bananas, apples'
        expect(@obj.shopping_list).to eq %w(bananas apples)

        @obj.shopping_list.push 'cucumbers'

        expect(@obj.shopping_list).to eq %w(bananas apples cucumbers)
        expect(@obj.shopping_list.first).to eq 'bananas'
        expect(@obj.shopping_list.last).to eq 'cucumbers'

        @obj.shopping_list << 'durian'

        expect(@obj.shopping_list).to eq %w(bananas apples cucumbers durian)
        expect(@obj.shopping_list[0]).to eq 'bananas'
        expect(@obj.shopping_list[1]).to eq 'apples'
        expect(@obj.shopping_list[2]).to eq 'cucumbers'
        expect(@obj.shopping_list[3]).to eq 'durian'

        expect(@obj.shopping_list.include?('cucumbers')).to be true
        expect(@obj.shopping_list.include?('eggplant')).to be false

        expect(@obj.shopping_list.pop).to eq 'durian'
        expect(@obj.shopping_list[0]).to eq @obj.shopping_list.at(0)
        expect(@obj.shopping_list[1]).to eq @obj.shopping_list.at(1)
        expect(@obj.shopping_list[2]).to eq @obj.shopping_list.at(2)
        expect(@obj.shopping_list).to eq %w(bananas apples cucumbers)

        expect(@obj.shopping_list.shift).to eq 'bananas'
        expect(@obj.shopping_list).to eq ['apples', 'cucumbers']

        @obj.shopping_list << 'eggplant' << 'figs' << 'eggplant'

        expect(@obj.shopping_list).to eq %w(apples cucumbers eggplant figs eggplant)
        expect(@obj.shopping_list.delete!('eggplant')).to eq 2
        expect(@obj.shopping_list).to eq %w(apples cucumbers figs)

        @obj.shopping_list << 'grapes'

        expect(@obj.shopping_list).to eq %w(apples cucumbers figs grapes)
        expect(@obj.shopping_list[0..2]).to eq %w(apples cucumbers figs)
        expect(@obj.shopping_list[1, 3]).to eq %w(cucumbers figs grapes)
        expect(@obj.shopping_list.length).to eq 4
        expect(@obj.shopping_list.size).to eq 4

        @obj.shopping_list.push('habaneros', 'illy')

        expect(@obj.shopping_list).to eq %w(apples cucumbers figs grapes habaneros illy)

        i = -1
        @obj.shopping_list.each do |item|
          expect(item).to eq @obj.shopping_list[i += 1]
        end

        @obj.shopping_list.each_with_index do |item,i|
          expect(item).to eq @obj.shopping_list[i]
        end

        coll = @obj.shopping_list.collect {|item| item}
        expect(coll).to eq %w(apples cucumbers figs grapes habaneros illy)

        @obj.shopping_list << 'apples'
        coll = @obj.shopping_list.select {|item| item == 'apples'}
        expect(coll).to eq %w(apples apples)

        @obj.purchased_items.clear!
        @obj.shopping_list.pop_push(@obj.purchased_items)

        expect(@obj.purchased_items).to eq %w(apples)
        expect(@obj.shopping_list).to eq %w(apples cucumbers figs grapes habaneros illy)
      end
    end

    describe 'A set property' do
      it 'should return random members' do
        numbers = [1, 2, 3, 4, 5]

        @obj.numbers.clear!

        expect(@obj.numbers.random_member).to be_nil
        expect(@obj.numbers.random_member(3)).to eq([])

        @obj.numbers.merge(numbers)

        expect(numbers).to include(@obj.numbers.random_member)
        expect(@obj.numbers.random_member(3).size).to eq(3)

        @obj.numbers.add(42)
        expect(@obj.numbers.member?(42)).to be true

        @obj.numbers.delete(42)
        expect(@obj.numbers.member?(42)).to be false

        @obj.numbers.delete_if(&:odd?)
        expect(@obj.numbers).to eq [2, 4]
      end
    end

    describe 'A sorted set property' do
      it 'should handle sorted sets of somple values' do
        @obj.high_scores.clear!

        expect(@obj.high_scores).to_not include('Stephen')
        expect(@obj.high_scores).to be_empty

        @obj.high_scores['Stephen'] = 9000

        expect(@obj.high_scores).to include('Stephen')
        expect(@obj.high_scores.score('Stephen')).to eq 9000
        expect(@obj.high_scores.size).to eq 1

        @obj.high_scores.add('Patrick', -1000000)

        expect(@obj.high_scores['Patrick']).to eq(-1000000)

        @obj.high_scores['Hodor'] = 400
        @obj.high_scores['John Snow'] = 500
        @obj.high_scores['Ygritte'] = 100
        @obj.high_scores['Bill'] = -200
        @obj.high_scores['Sam'] = -5000

        expect(@obj.high_scores.size).to be 7
        expect(@obj.high_scores.range_by_score(0, 600).size).to eq 3
        expect(@obj.high_scores.range_by_score(-200, 100).size).to eq 2
        expect(@obj.high_scores.range_by_score('-inf', 0).size).to eq 3
      end
    end

    describe 'A hash set property' do
      it 'decrements hash fields by floating point amounts' do
        scores = Redis::HashSet.new("#{@obj.user_info.key}:scores")
        scores.clear!

        expect(scores.decrement_by_float('total', 0.25)).to eq -0.25
        expect(scores.decrement_by_float('total')).to eq -1.25
        expect(scores['total']).to eq '-1.25'
      end

      it 'should handle hash sets' do
        @obj.user_info.clear!

        expect(@obj.user_info).to be_empty

        @obj.user_info['name'] = 'Alice'
        @obj.user_info['age'] = 30

        expect(@obj.user_info['name']).to eq 'Alice'
        expect(@obj.user_info['age']).to eq 30
        expect(@obj.user_info.size).to eq 2

        @obj.user_info['age'] = 31

        expect(@obj.user_info['age']).to eq 31

        @obj.user_info.delete!('name')

        expect(@obj.user_info).to_not include('name')
        expect(@obj.user_info).to include('age')

        @obj.user_info.bulk_set('city' => 'New York', 'occupation' => 'Developer')

        expect(@obj.user_info['city']).to eq 'New York'
        expect(@obj.user_info['occupation']).to eq 'Developer'
      end
    end

    describe 'A lock property' do
      it 'provides a mutex lock' do
        @obj.shared_state_lock.clear

        expect(@obj.shared_state_lock.lock { "Locked!" }).to eq "Locked!"

        @obj.redis.set(@obj.shared_state_lock.key, Time.now.to_f + 10)

        expect(@obj.shared_state_lock.locked?).to be true
        expect(@obj.shared_state_lock.lock(timeout: 0) { "Locked!" }).to be_nil

        expect {
          @obj.shared_state_lock.lock(timeout: 1) { "Locked!" }
        }.to raise_error(Redis::Lock::LockTimeout)
      end
    end
  end
end
