# frozen_string_literal: true

require 'resolv'

# Controller for ETD endpoints used by Peoplesoft to transfer data to the ETD system
class EtdsController < ApplicationController
  skip_verify_authorized
  skip_before_action :verify_authenticity_token
  before_action :authenticate

  attr_reader :invalid_xml_message

  # GET /etds
  # only here for peoplesoft ping
  def index
    render plain: 'OK'
  end

  # POST /etds
  # receives xml data from peoplesoft
  def create
    return render status: :bad_request, plain: invalid_xml_message unless valid_xml?

    logger.info("RAW XML: #{request.raw_post}")

    render_delivery(ApplyPeoplesoftDelivery.call(delivery_params: etd_params.to_h))
  end

  private

  def render_delivery(delivery)
    if delivery.created?
      render status: :created, plain: "#{delivery.submission.druid} created"
    else
      render status: :ok, plain: "#{delivery.submission.druid} updated"
    end
  end

  def etd_params
    params.require(:DISSERTATION) # rubocop:disable Rails/StrongParametersExpect
          .permit(:dissertationid, :title, :type, :readerapproval, :readercomment, :regapproval,
                  :regcomment, :documentaccess, :schoolname, :degreeconfyr, :univid, :sunetid,
                  :readeractiondttm, :regactiondttm, :degree, :name, :vpname, :career, :program, :plan,
                  reader: %i[sunetid name_prefix prefix name suffix type univid readerrole finalreader],
                  subplan: %i[code __content__])
  end

  def dissertation_id
    etd_params.fetch(:dissertationid)
  end

  def readers
    Array(etd_params.fetch(:reader))
  end

  # Authentication based on an allow list of server names and IP addresses
  def request_from_authorized_origin?
    begin
      remote_hostname = Resolv.getname(request.remote_addr).downcase
      return true if Settings.ps_servers.include?(remote_hostname)
    rescue Resolv::ResolvError
      return true if Settings.ps_ips.include?(request.remote_addr)
    end
    false
  end

  def authenticate
    case Honeybadger.config[:env]
    when 'qa', 'stage', 'test', 'development'
      http_basic_authenticate_or_request_with(
        name: Settings.dlss_admin,
        password: Settings.dlss_admin_pw,
        realm: 'Application',
        message: 'You are unauthorized to perform this action'
      )
    else # When HB env is UAT or prod
      request_from_authorized_origin? || deny_access
    end
  end

  def valid_xml?
    etd_params && dissertation_id && readers
  rescue StandardError => e
    error_msg = "Unable to process incoming dissertation: #{e.message}"
    @invalid_xml_message = "#{error_msg}\n\nIncoming XML:\n\n#{request.raw_post}"
    logger.error("Error parsing XML from Peoplesoft: #{invalid_xml_message}")
    Honeybadger.notify(error_msg, context: { xml: request.raw_post })
    false
  end
end
