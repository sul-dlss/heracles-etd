# frozen_string_literal: true

require 'rails_helper'

RSpec.describe ApplyPeoplesoftDelivery do
  let(:dissertation_id) { '0001234' }
  let(:druid) { 'druid:bc789df8765' }
  let(:delivery_params) do
    {
      dissertationid: dissertation_id,
      title: ' My   etd ',
      type: 'Dissertation',
      sunetid: 'student1',
      name: 'Doe,Jane',
      degree: 'PHD',
      career: 'GR',
      program: 'Electrical Engineering',
      plan: 'Computer Science',
      vpname: 'Sam E. Provost',
      reader: [
        { sunetid: 'READ1', name: 'Reader,First', type: 'int', readerrole: 'Doct Dissert Advisor (AC)' },
        { sunetid: ' ', name: 'Reader,Second', type: 'ext', readerrole: 'External Reader' }
      ]
    }.with_indifferent_access
  end

  before do
    allow(RegisterService).to receive(:register)
      .and_return(instance_double(Cocina::Models::DRO, externalIdentifier: druid))
  end

  describe '.call' do
    context 'when the dissertation is new' do
      it 'creates and registers a submission from the delivery' do
        result = described_class.call(delivery_params:)

        expect(result).to be_created
        expect(result.submission).to be_persisted
        expect(result.submission).to have_attributes(
          dissertation_id:, druid:, title: 'My etd', etd_type: 'Dissertation', sunetid: 'student1',
          name: 'Doe, Jane', degree: 'Ph.D.', ps_career: 'GR', department: 'Electrical Engineering',
          major: 'Computer Science', provost: 'Sam E. Provost'
        )
        expect(result.submission.readers.pluck(:name)).to eq ['Reader,First', 'Reader,Second']
        expect(RegisterService).to have_received(:register).once
      end
    end

    context 'when the dissertation already has a submission' do
      let!(:submission) { create(:submission, dissertation_id:, title: 'Old title') }

      it 'updates the existing submission without registering it again' do
        result = described_class.call(delivery_params:)

        expect(result).not_to be_created
        expect(result.submission).to eq submission
        expect(submission.reload).to have_attributes(title: 'My etd', druid: submission.druid)
        expect(RegisterService).not_to have_received(:register)
      end
    end

    context 'when saving the submission keeps hitting a uniqueness violation' do
      before do
        allow(PeoplesoftService).to receive(:update).and_raise(ActiveRecord::RecordNotUnique)
      end

      it 'retries once and then raises' do
        expect { described_class.call(delivery_params:) }.to raise_error(ActiveRecord::RecordNotUnique)
        expect(PeoplesoftService).to have_received(:update).twice
        expect(Submission.find_by(dissertation_id:)).to be_nil
      end
    end

    context 'when deliveries for the same dissertation are processed concurrently' do
      # Each thread needs its own committed view of the database, so the shared
      # transactional-test connection cannot be used here.
      self.use_transactional_tests = false

      let(:first_delivery_paused) { Queue.new }
      let(:first_delivery_released) { Queue.new }

      before do
        # Pause the first delivery after it has saved the submission and removed any existing
        # readers, but before it has created the new ones (i.e., mid-replacement) and committed.
        allow(Reader).to receive(:sorted_list).and_wrap_original do |original, *args|
          if Thread.current[:pause_delivery]
            first_delivery_paused << true
            raise 'First delivery was never released' unless first_delivery_released.pop(timeout: 10)
          end
          original.call(*args)
        end
      end

      after do
        Submission.where(dissertation_id:).destroy_all
      end

      context 'when the submission already exists' do
        # Apply the same delivery beforehand, so the racing deliveries change no submission
        # attributes: nothing but the lock taken on load then makes the second wait for the first.
        before { described_class.call(delivery_params:) }

        it 'leaves the submission with a single set of readers' do
          results = run_racing_deliveries

          expect(results.map(&:created?)).to eq [false, false]
          expect(Submission.find_by(dissertation_id:).readers.pluck(:name)).to eq ['Reader,First', 'Reader,Second']
        end
      end

      context 'when the submission does not exist yet' do
        it 'creates the submission in one delivery and updates it in the other' do
          results = run_racing_deliveries(second_delivery_params: delivery_params.merge(title: 'My revised etd'))

          expect(results.map(&:created?)).to eq [true, false]
          expect(results.map { |result| result.submission.id }.uniq.size).to eq 1
          expect(Submission.where(dissertation_id:).count).to eq 1
          expect(Submission.find_by(dissertation_id:)).to have_attributes(title: 'My revised etd', druid:)
          expect(Submission.find_by(dissertation_id:).readers.pluck(:name)).to eq ['Reader,First', 'Reader,Second']
        end
      end

      # Starts a delivery that pauses mid-transaction, then a second one, and waits until Postgres
      # reports the second blocked by the first before letting the first finish.
      # @return [Array<ApplyPeoplesoftDelivery::Result>] the result of each delivery, in start order
      def run_racing_deliveries(second_delivery_params: delivery_params)
        deliveries = []
        begin
          deliveries << start_delivery(delivery_params, pause: true)
          raise 'First delivery never paused' unless first_delivery_paused.pop(timeout: 10)

          deliveries << start_delivery(second_delivery_params)
          wait_until_blocked(blocked: deliveries.last, blocker: deliveries.first)
        ensure
          first_delivery_released << true
          deliveries.each { |delivery| delivery.join(10) }
        end
        deliveries.map(&:value) # re-raises any error from a delivery thread
      end

      # Mimics a request: a delivery on the thread's own database connection
      def start_delivery(params, pause: false)
        Thread.new do
          Thread.current[:pause_delivery] = pause
          ActiveRecord::Base.connection_pool.with_connection do |connection|
            Thread.current[:backend_pid] = connection.select_value('SELECT pg_backend_pid()')
            described_class.call(delivery_params: params)
          end
        end
      end

      def wait_until_blocked(blocked:, blocker:)
        200.times do
          return if blocking_pids(blocked).include?(blocker[:backend_pid])

          sleep 0.05
        end
        raise 'Second delivery never blocked waiting on the first'
      end

      def blocking_pids(delivery)
        return [] unless delivery[:backend_pid]

        ActiveRecord::Base.connection.select_values(
          ActiveRecord::Base.sanitize_sql(['SELECT unnest(pg_blocking_pids(?))', delivery[:backend_pid]])
        )
      end
    end
  end
end
