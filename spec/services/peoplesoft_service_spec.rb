# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PeoplesoftService do
  describe '.update' do
    context 'when duplicate Peoplesoft deliveries for a submission are processed concurrently' do
      # Each thread needs its own committed view of the database, so the shared
      # transactional-test connection cannot be used here.
      self.use_transactional_tests = false

      let(:submission) { create(:submission) }
      let(:submission_params) do
        {
          reader: [
            { sunetid: 'READ1', name: 'Reader,First', type: 'int', readerrole: 'Doct Dissert Advisor (AC)' },
            { sunetid: ' ', name: 'Reader,Second', type: 'ext', readerrole: 'External Reader' }
          ]
        }.with_indifferent_access
      end
      let(:first_delivery_paused) { Queue.new }
      let(:first_delivery_released) { Queue.new }

      before do
        create(:reader, submission:, name: 'Reader,First', position: 1)
        create(:reader, submission:, name: 'Reader,Second', position: 2)

        # Pause the first delivery after it has removed the existing readers but
        # before it has created the new ones, i.e., mid-replacement.
        allow(Reader).to receive(:sorted_list).and_wrap_original do |original, *args|
          if Thread.current[:pause_delivery]
            first_delivery_paused << true
            raise 'First delivery was never released' unless first_delivery_released.pop(timeout: 10)
          end
          original.call(*args)
        end
      end

      after do
        Submission.where(id: submission.id).destroy_all
      end

      it 'leaves the submission with a single set of readers' do
        deliveries = []
        begin
          deliveries << start_delivery(pause: true)
          raise 'First delivery never paused' unless first_delivery_paused.pop(timeout: 10)

          deliveries << start_delivery
          wait_until_blocked(blocked: deliveries.last, blocker: deliveries.first)
        ensure
          first_delivery_released << true
          deliveries.each { |delivery| delivery.join(10) }
        end
        deliveries.each(&:value) # re-raise any error from a delivery thread

        expect(submission.readers.reload.pluck(:name)).to eq ['Reader,First', 'Reader,Second']
      end

      # Mimics a request: a freshly loaded submission on the thread's own database connection
      def start_delivery(pause: false)
        Thread.new do
          Thread.current[:pause_delivery] = pause
          ActiveRecord::Base.connection_pool.with_connection do |connection|
            Thread.current[:backend_pid] = connection.select_value('SELECT pg_backend_pid()')
            described_class.update(submission: Submission.find(submission.id), submission_params:)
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
