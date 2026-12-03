require "test_helper"

class TicketsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:one) }

  test "requires sign in" do
    sign_out
    get tickets_path
    assert_redirected_to new_session_path
  end

  test "lists open tickets by default" do
    get tickets_path
    assert_response :success
    assert_select "##{dom_id(tickets(:login))}"
    assert_select "##{dom_id(tickets(:closed))}", count: 0
  end

  test "filters to my tickets" do
    get tickets_path(filter: "mine")
    assert_select "##{dom_id(tickets(:invoice))}"
    assert_select "##{dom_id(tickets(:login))}", count: 0
  end

  test "shows 50 tickets per page with previous and next links" do
    55.times do |i|
      Ticket.create!(customer: customers(:jordan), inbox: inboxes(:support), subject: "Bulk #{i}", status: "open",
        waiting_since: (i + 10).minutes.ago)
    end
    total = Ticket.for_filter("open", users(:one)).count

    get tickets_path(filter: "open", q: "Bulk")
    assert_select ".ticket-list li", 50
    assert_select "a[rel=next][href=?]", tickets_path(filter: "open", q: "Bulk", page: 2)
    assert_select "a[rel=prev]", count: 0

    get tickets_path(filter: "open", q: "Bulk", page: 2)
    assert_select ".ticket-list li", 5
    assert_select "a[rel=prev][href=?]", tickets_path(filter: "open", q: "Bulk")
    assert_select "a[rel=next]", count: 0
    assert_select ".ticket-item[href*='page=2']", 5

    get tickets_path(filter: "open", page: 2)
    assert_select ".ticket-list li", total - 50
  end

  test "ignores a bad page number" do
    get tickets_path(page: "-3")
    assert_response :success
    assert_select "##{dom_id(tickets(:login))}"
  end

  test "shows a ticket with its conversation" do
    get ticket_path(tickets(:invoice))
    assert_response :success
    assert_select ".message", 3
  end

  test "assigns a ticket" do
    patch ticket_path(tickets(:login)), params: { ticket: { assignee_id: users(:two).id } }
    assert_redirected_to ticket_path(tickets(:login))
    assert_equal users(:two), tickets(:login).reload.assignee
  end

  test "rejects an unknown status" do
    patch ticket_path(tickets(:login)), params: { ticket: { status: "bogus" } }
    assert tickets(:login).reload.open?
  end

  test "sends a reply" do
    assert_enqueued_emails 1 do
      post ticket_messages_path(tickets(:login)), params: { message: { body: "On it!" } }
    end
    assert_redirected_to ticket_path(tickets(:login))
    assert_equal users(:one), tickets(:login).messages.last.user
  end

  test "sends a reply with attachments" do
    ticket = tickets(:login)
    file = fixture_file_upload("receipt.txt", "text/plain")

    perform_enqueued_jobs only: ActionMailer::MailDeliveryJob do
      post ticket_messages_path(ticket), params: { message: { body: "Here's your receipt.", attachments: [ "", file ] } }
    end
    assert_redirected_to ticket_path(ticket)
    assert_equal [ "receipt.txt" ], ticket.messages.last.attachments.map { |a| a.filename.to_s }
    assert_equal [ "receipt.txt" ], ActionMailer::Base.deliveries.last.attachments.map(&:filename)
  end

  test "adds an internal note with an attachment" do
    ticket = tickets(:login)
    assert_no_enqueued_emails do
      post ticket_messages_path(ticket), params: { message: { body: "Log from the customer", attachments: [ fixture_file_upload("receipt.txt", "text/plain") ] }, note: "1" }
    end
    note = ticket.messages.last
    assert note.internal?
    assert note.attachments.attached?
  end

  test "send and close replies, closes the ticket and asks for a rating" do
    ticket = tickets(:login)
    assert_enqueued_email_with TicketMailer, :rating_request, args: [ ticket ] do
      post ticket_messages_path(ticket), params: { message: { body: "All fixed now." }, close: "1" }
    end
    assert ticket.reload.closed?
    assert_nil ticket.waiting_since
    assert_equal "All fixed now.", ticket.messages.last.body
  end

  test "won't send a blank reply" do
    assert_no_difference "Message.count" do
      post ticket_messages_path(tickets(:login)), params: { message: { body: " " } }
    end
  end

  test "shows a count next to each filter" do
    get tickets_path
    assert_select ".filters a", text: /Assigned to me\s+1/
    assert_select ".filters a", text: /All tickets\s+3/
  end

  test "shows a message for an empty filter" do
    Ticket.update_all(assignee_id: users(:one).id)
    get tickets_path(filter: "unassigned")
    assert_select "p.empty", "Every open ticket has an owner."
  end

  test "adds an internal note without emailing the customer" do
    ticket = tickets(:login)
    assert_no_enqueued_emails do
      post ticket_messages_path(ticket), params: { message: { body: "Checking with billing" }, note: "Add internal note" }
    end

    note = ticket.messages.last
    assert note.internal?
    assert ticket.reload.open?
  end

  test "agents see internal notes" do
    get ticket_path(tickets(:invoice))
    assert_select ".message.internal", 1
  end

  test "lists the customer's other tickets" do
    get ticket_path(tickets(:login))
    assert_select ".other-tickets ##{dom_id(tickets(:invoice), :other)}"
    assert_select ".other-tickets ##{dom_id(tickets(:login), :other)}", count: 0
  end

  test "hides the other tickets section when there are none" do
    get ticket_path(tickets(:closed))
    assert_select ".other-tickets", count: 0
  end

  test "emails an agent when a teammate assigns them a ticket" do
    assert_enqueued_emails 1 do
      patch ticket_path(tickets(:login)), params: { ticket: { assignee_id: users(:two).id } }
    end
  end

  test "doesn't email you when you assign a ticket to yourself" do
    assert_no_enqueued_emails do
      patch ticket_path(tickets(:login)), params: { ticket: { assignee_id: users(:one).id } }
    end
  end

  test "doesn't email when only the status changes" do
    assert_no_enqueued_emails do
      patch ticket_path(tickets(:invoice)), params: { ticket: { status: "open" } }
    end
  end

  test "searches message bodies" do
    get tickets_path(filter: "all", q: "invalid password")
    assert_select "##{dom_id(tickets(:login))}"
    assert_select "##{dom_id(tickets(:invoice))}", count: 0
  end

  test "searches customer email and keeps the filter" do
    get tickets_path(filter: "open", q: "jordan@")
    assert_select "table.tickets", count: 0
    assert_select "p.empty", /No tickets match/

    get tickets_path(filter: "all", q: "jordan@")
    assert_select "##{dom_id(tickets(:closed))}"
  end

  test "closing a ticket asks the customer for a rating" do
    assert_enqueued_email_with TicketMailer, :rating_request, args: [ tickets(:login) ] do
      patch ticket_path(tickets(:login)), params: { ticket: { status: "closed" } }
    end
  end

  test "no rating request when surveys are turned off" do
    Rails.configuration.x.satisfaction_surveys = false
    assert_no_enqueued_emails do
      patch ticket_path(tickets(:login)), params: { ticket: { status: "closed" } }
    end
  ensure
    Rails.configuration.x.satisfaction_surveys = true
  end

  test "shows the satisfaction score and a ticket's rating" do
    tickets(:closed).rate!("good", comment: "Quick and kind")
    tickets(:invoice).rate!("bad")

    get tickets_path
    assert_select ".satisfaction strong", "50%"

    get ticket_path(tickets(:closed))
    assert_select ".rating.good", /Quick and kind/
  end

  test "filters the inbox by inbox" do
    get tickets_path(filter: "all", inbox: inboxes(:billing).id)
    assert_select "##{dom_id(tickets(:invoice))}"
    assert_select "##{dom_id(tickets(:login))}", count: 0
  end

  test "moves a ticket to another inbox" do
    patch ticket_path(tickets(:login)), params: { ticket: { inbox_id: inboxes(:billing).id } }
    assert_equal inboxes(:billing), tickets(:login).reload.inbox
  end

  test "filters the inbox by tag" do
    get tickets_path(filter: "all", tag: "billing")
    assert_select "##{dom_id(tickets(:invoice))}"
    assert_select "##{dom_id(tickets(:login))}", count: 0
    assert_select "form.save-view"
  end

  test "shows tags on inbox rows" do
    get tickets_path
    assert_select "##{dom_id(tickets(:invoice))} .tag", "billing"
  end

  test "shows how long each ticket has been waiting" do
    get tickets_path
    assert_select "##{dom_id(tickets(:login))} .badge-soon", "Waiting 3h"
    assert_select "##{dom_id(tickets(:invoice))} .badge", "On customer"
  end

  test "lists the longest waiting tickets first" do
    newer = customers(:jordan).tickets.create!(subject: "Newer question")
    newer.add_customer_message!(body: "Hello?")

    get tickets_path
    ids = css_select(".ticket-list li").map { |li| li["id"] }
    assert_operator ids.index(dom_id(tickets(:login))), :<, ids.index(dom_id(newer))
  end

  test "the ticket page keeps the list and its filters" do
    get ticket_path(tickets(:login), filter: "all")
    assert_select ".ticket-list ##{dom_id(tickets(:closed))}"
    assert_select ".ticket-item.current", count: 1
  end
end
