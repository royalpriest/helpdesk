# A conversation with a customer.
class Ticket < ApplicationRecord
  include Searchable

  STATUSES = %w[open pending closed].freeze
  RATINGS = %w[good bad].freeze

  belongs_to :customer
  belongs_to :inbox, default: -> { Inbox.default }
  belongs_to :assignee, class_name: "User", optional: true
  has_many :messages, -> { order(:created_at) }, dependent: :destroy, inverse_of: :ticket
  has_one :latest_message, -> { where(internal: false).order(created_at: :desc) }, class_name: "Message"
  has_many :taggings, dependent: :destroy
  has_many :tags, -> { order(:name) }, through: :taggings

  has_secure_token :portal_token

  # Pages showing this ticket, and the inbox, refresh themselves when it changes.
  broadcasts_refreshes
  broadcasts_refreshes_to ->(_ticket) { :tickets }

  enum :status, STATUSES.index_by(&:itself), default: "open", validate: true

  validates :subject, presence: true
  validates :rating, inclusion: { in: RATINGS }, allow_nil: true

  before_save :track_pending_since, if: :status_changed?

  scope :unassigned, -> { where(assignee_id: nil) }
  scope :assigned_to, ->(user) { where(assignee: user) }
  scope :recent_first, -> { order(updated_at: :desc) }
  scope :not_closed, -> { where.not(status: "closed") }
  scope :longest_waiting_first, -> { order(Arel.sql("waiting_since IS NULL, waiting_since ASC, updated_at DESC")) }
  scope :pending_before, ->(time) { pending.where(pending_since: ...time) }

  scope :tagged, ->(name) { name.blank? ? all : where(id: Tagging.joins(:tag).where(tags: { name: name.to_s.downcase }).select(:ticket_id)) }

  def add_tag(name)
    tag = Tag.find_or_create_by!(name: Tag.normalize_value_for(:name, name))
    tags << tag unless tags.include?(tag)
    tag
  end

  scope :rated_since, ->(time) { where(rated_at: time..) }

  # Share of "good" ratings, as a whole percentage, or nil with no ratings.
  def self.satisfaction_score(since: 30.days.ago)
    rated = rated_since(since)
    total = rated.count
    (rated.where(rating: "good").count * 100.0 / total).round if total.positive?
  end

  def rate!(rating, comment: nil)
    update!(rating: rating, rating_comment: comment.presence, rated_at: Time.current)
  end

  def awaiting_rating?
    closed? && rated_at.nil?
  end

  # The inbox filters: "mine", "unassigned", "open" or "all".
  def self.for_filter(filter, user)
    case filter
    when "mine" then assigned_to(user).not_closed
    when "unassigned" then unassigned.not_closed
    when "open" then not_closed
    else all
    end
  end

  # How long the customer has been waiting on the team, or nil if they aren't.
  def waiting_for
    Time.current - waiting_since if open? && waiting_since
  end

  # "calm", "soon" or "late", for colouring the waiting time in the inbox.
  def waiting_level
    seconds = waiting_for
    if seconds.nil? || seconds < 1.hour then "calm"
    elsif seconds < 8.hours then "soon"
    else "late"
    end
  end

  # Closes the ticket and, if surveys are on, asks the customer how it went.
  def close_and_request_rating!
    update!(status: "closed")
    request_rating!
  end

  def request_rating!
    return unless Rails.configuration.x.satisfaction_surveys && closed?

    update!(rating: nil, rating_comment: nil, rated_at: nil)
    TicketMailer.rating_request(self).deliver_later
  end

  # The tag that ties an email thread back to this ticket, e.g. "[#42]".
  def reference
    "[##{id}]"
  end

  # Pulls a ticket id out of a subject like "Re: [#42] Can't log in".
  def self.id_from_subject(subject)
    subject.to_s[/\[#(\d+)\]/, 1]&.to_i
  end

  # Records a customer's message and reopens the ticket if it was closed.
  def add_customer_message!(body:, email_message_id: nil, attachments: [])
    transaction do
      messages.create!(body: body, email_message_id: email_message_id, attachments: attachments)
      self.status = "open"
      self.waiting_since ||= Time.current
      save!
      touch
    end
  end

  # Records a note only agents can see. It isn't emailed and doesn't change the status.
  def add_internal_note!(user:, body:, attachments: [])
    transaction do
      touch
      messages.create!(user: user, body: body, internal: true, attachments: attachments)
    end
  end

  # Records an agent's reply and emails it to the customer.
  def add_agent_reply!(user:, body:, attachments: [])
    message = transaction do
      self.status = "pending" if open?
      self.waiting_since = nil
      save!
      touch
      messages.create!(user: user, body: body, attachments: attachments)
    end
    TicketMailer.reply(message).deliver_later
    message
  end

  private
    def track_pending_since
      self.pending_since = pending? ? Time.current : nil
      self.waiting_since = nil unless open?
    end
end
