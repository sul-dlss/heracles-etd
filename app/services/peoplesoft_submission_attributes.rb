# frozen_string_literal: true

# Translates a Peoplesoft delivery into attributes on the Submission model. Readers and reader and
# registrar actions are excluded, since PeoplesoftService applies those separately.
class PeoplesoftSubmissionAttributes
  PHD_REGEX = /p\W*h\W*d/i
  ENG_REGEX = /^eng$/i
  EXCLUDED_KEYS = %i[dissertationid reader title
                     readerapproval readercomment readeractiondttm
                     regapproval regcomment regactiondttm].freeze

  def self.call(...)
    new(...).call
  end

  # @param delivery_params [ActiveSupport::HashWithIndifferentAccess] the permitted Peoplesoft delivery
  def initialize(delivery_params:)
    @delivery_params = delivery_params
  end

  # @return [ActiveSupport::HashWithIndifferentAccess] the attributes, without nil values
  def call # rubocop:disable Metrics/AbcSize
    delivery_params.except(*EXCLUDED_KEYS).tap do |attrs|
      attrs[:dissertation_id] = delivery_params.fetch(:dissertationid)
      attrs[:title] = delivery_params.fetch(:title).squish
      attrs[:etd_type] = attrs.delete(:type)
      attrs[:ps_career] = attrs.delete(:career)
      attrs[:department] = attrs.delete(:program)
      attrs[:major] = attrs.delete(:plan)
      attrs[:degree] = degree
      attrs[:ps_subplan] = attrs.delete(:subplan)[:__content__] if attrs[:subplan]
      attrs[:sub] = "deadline #{attrs.delete(:sub)[:deadline]}" if attrs[:sub]
      attrs[:provost] = attrs.delete(:vpname)
      attrs[:name] = attrs.delete(:name)&.gsub(/,(\S)/, ', \1')
    end.compact
  end

  private

  attr_reader :delivery_params

  def degree
    return 'Ph.D.' if PHD_REGEX.match?(delivery_params[:degree])
    return 'Engineering' if ENG_REGEX.match?(delivery_params[:degree])

    delivery_params[:degree]
  end
end
