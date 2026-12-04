# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PeoplesoftService do
  describe '.update' do
    let(:submission) { create(:submission) }
    let(:submission_params) do
      {
        reader: [
          { sunetid: ' ', name: 'Reader,External', type: 'ext', readerrole: 'External Reader' },
          { sunetid: 'READ1', name: 'Reader,Advisor', type: 'int', readerrole: 'Doct Dissert Advisor (AC)' }
        ]
      }.with_indifferent_access
    end

    before do
      create(:reader, submission:, name: 'Reader,Old', position: 1)
    end

    it 'replaces the readers with those in the delivery, in sorted order' do
      described_class.update(submission:, submission_params:)

      expect(submission.readers.reload.pluck(:name, :position)).to eq [['Reader,Advisor', 1], ['Reader,External', 2]]
    end
  end
end
