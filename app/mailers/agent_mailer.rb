class AgentMailer < ApplicationMailer
  def invitation(user)
    @user = user
    mail subject: "You've been invited to the helpdesk", to: user.email_address
  end

  def assigned(ticket, assigned_by:)
    @ticket = ticket
    @assigned_by = assigned_by
    mail subject: "#{assigned_by.display_name} assigned you #{ticket.reference} #{ticket.subject}",
         to: ticket.assignee.email_address
  end

  # Tells agents a customer opened a new ticket.
  def new_ticket(ticket, agent)
    @ticket = ticket
    @message = ticket.messages.first
    mail subject: "New ticket from #{ticket.customer.display_name}: #{ticket.reference} #{ticket.subject}",
         to: agent.email_address
  end

  # Tells an agent a customer replied on a ticket.
  def customer_replied(message, agent)
    @message = message
    @ticket = message.ticket
    mail subject: "#{@ticket.customer.display_name} replied: #{@ticket.reference} #{@ticket.subject}",
         to: agent.email_address
  end
end
