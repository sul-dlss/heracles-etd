# frozen_string_literal: true

# Applies a Peoplesoft delivery to the submission for its dissertation, creating the submission
# (and registering it with SDR) on the dissertation's first delivery.
#
# The whole delivery runs in one transaction that locks the submission's row as it loads it, so
# concurrent (e.g., duplicate) deliveries for a dissertation are applied one after the other, each
# working from the submission as the previous one left it.
class ApplyPeoplesoftDelivery
  # The outcome of a delivery: the submission it was applied to, and whether it created that submission
  Result = Data.define(:submission, :created) do
    alias_method :created?, :created
  end

  def self.call(...)
    new(...).call
  end

  # @param delivery_params [ActiveSupport::HashWithIndifferentAccess] the permitted Peoplesoft delivery
  def initialize(delivery_params:)
    @delivery_params = delivery_params
  end

  # @return [Result]
  # @raise [ActiveRecord::RecordNotUnique] if the delivery still conflicts after one retry
  def call
    apply
  rescue ActiveRecord::RecordNotUnique
    # A concurrent first-time delivery for this dissertation inserted the submission after this
    # delivery looked for it. That delivery has committed by now (Postgres holds a conflicting
    # insert until then), so apply this one again, this time as an update.
    raise if @retried

    @retried = true
    retry
  end

  private

  attr_reader :delivery_params

  def apply
    # requires_new, so a conflicting insert rolls back only this attempt (and not, e.g., a caller's
    # enclosing transaction) before the retry.
    Submission.transaction(requires_new: true) do
      submission = Submission.lock.find_by(dissertation_id:) || Submission.new(dissertation_id:)
      created = submission.new_record?

      update_submission!(submission)
      PeoplesoftService.update(submission:, submission_params: delivery_params)
      submission.generate_and_attach_augmented_file!

      Result.new(submission:, created:)
    end
  end

  def update_submission!(submission)
    submission.assign_attributes(attributes)
    submission.druid ||= RegisterService.register(submission:).externalIdentifier
    submission.save!
  end

  def attributes
    @attributes ||= PeoplesoftSubmissionAttributes.call(delivery_params:)
  end

  def dissertation_id
    delivery_params.fetch(:dissertationid)
  end
end
