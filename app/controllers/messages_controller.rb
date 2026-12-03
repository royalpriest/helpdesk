# Agent replies and internal notes on a ticket.
class MessagesController < ApplicationController
  def create
    ticket = Ticket.find(params[:ticket_id])
    message_params = params.expect(message: [ :body, attachments: [] ])
    body = message_params[:body]
    attachments = Array(message_params[:attachments]).compact_blank

    if body.blank?
      redirect_to ticket, alert: "Reply can't be blank."
    elsif params[:note]
      ticket.add_internal_note!(user: Current.user, body: body, attachments: attachments)
      redirect_to ticket, notice: "Note added."
    elsif params[:close]
      ticket.add_agent_reply!(user: Current.user, body: body, attachments: attachments)
      ticket.close_and_request_rating!
      redirect_to ticket, notice: "Reply sent and ticket closed."
    else
      ticket.add_agent_reply!(user: Current.user, body: body, attachments: attachments)
      redirect_to ticket, notice: "Reply sent."
    end
  end
end
