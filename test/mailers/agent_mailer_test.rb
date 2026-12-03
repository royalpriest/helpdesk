require "test_helper"

class AgentMailerTest < ActionMailer::TestCase
  test "invitation links to the password page" do
    email = AgentMailer.invitation(users(:two))
    assert_equal [ "two@example.com" ], email.to
    assert_match "/invitations/", email.text_part.body.to_s
  end

  test "assigned names who assigned it and links to the ticket" do
    ticket = tickets(:invoice)
    email = AgentMailer.assigned(ticket, assigned_by: users(:two))

    assert_equal [ "one@example.com" ], email.to
    assert_match "Sam Support assigned you #{ticket.reference}", email.subject
    assert_match "/tickets/#{ticket.id}", email.text_part.body.to_s
  end

  test "new ticket names the customer and quotes the first message" do
    ticket = tickets(:login)
    email = AgentMailer.new_ticket(ticket, users(:two))

    assert_equal [ "two@example.com" ], email.to
    assert_match "New ticket from #{ticket.customer.display_name}: #{ticket.reference}", email.subject
    assert_match "/tickets/#{ticket.id}", email.text_part.body.to_s
    assert_match ticket.messages.first.body, email.text_part.body.to_s
  end

  test "customer replied quotes the reply and links to the ticket" do
    message = tickets(:invoice).add_customer_message!(body: "Any news on the invoice?")
    email = AgentMailer.customer_replied(message, users(:one))

    assert_equal [ "one@example.com" ], email.to
    assert_match "replied: #{message.ticket.reference} Invoice question", email.subject
    assert_match "Any news on the invoice?", email.text_part.body.to_s
    assert_match "/tickets/#{message.ticket.id}", email.html_part.body.to_s
  end
end
