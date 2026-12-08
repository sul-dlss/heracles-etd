# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PeoplesoftSubmissionAttributes do
  describe '.call' do
    subject(:attributes) { described_class.call(delivery_params:) }

    let(:delivery_params) do
      {
        dissertationid: '0001234',
        title: ' My   etd ',
        type: 'Thesis',
        sunetid: 'student1',
        name: 'Doe,Jane',
        degree: 'PHD',
        career: 'GR',
        program: 'Electrical Engineering',
        plan: 'Computer Science',
        subplan: { code: 'AI', __content__: 'Artificial Intelligence' },
        vpname: 'Sam E. Provost',
        readerapproval: 'Approved',
        readercomment: 'Nice work',
        readeractiondttm: '01/02/2024 10:00:00',
        regapproval: 'Approved',
        regcomment: 'Fine',
        regactiondttm: '01/03/2024 10:00:00',
        reader: [{ sunetid: 'READ1', name: 'Reader,First' }]
      }.with_indifferent_access
    end

    it 'maps the delivery onto submission attributes' do
      expect(attributes).to eq(
        'dissertation_id' => '0001234', 'title' => 'My etd', 'etd_type' => 'Thesis', 'sunetid' => 'student1',
        'name' => 'Doe, Jane', 'degree' => 'Ph.D.', 'ps_career' => 'GR', 'department' => 'Electrical Engineering',
        'major' => 'Computer Science', 'ps_subplan' => 'Artificial Intelligence', 'provost' => 'Sam E. Provost'
      )
    end

    context 'when the degree is an engineering degree' do
      before { delivery_params[:degree] = 'ENG' }

      it { is_expected.to include('degree' => 'Engineering') }
    end

    context 'when the degree is neither a Ph.D. nor an engineering degree' do
      before { delivery_params[:degree] = 'MS' }

      it { is_expected.to include('degree' => 'MS') }
    end

    context 'when optional fields are missing' do
      before { delivery_params.except!(:subplan, :vpname, :name, :degree) }

      it 'omits them' do
        expect(attributes.keys).not_to include('ps_subplan', 'provost', 'name', 'degree')
      end
    end
  end
end
