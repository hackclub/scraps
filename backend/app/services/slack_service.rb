module SlackService
  SCRAPS_URL = "https://scraps.hackclub.com"

  def self.post(token, method, payload)
    resp = HTTParty.post(
      "https://slack.com/api/#{method}",
      headers: { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" },
      body: payload.to_json
    )
    body = resp.parsed_response
    if body.is_a?(Hash) && body["ok"] == false
      Rails.logger.warn("[SlackService] #{method} to #{payload[:channel] || payload['channel']} failed: #{body['error']}")
    end
    resp
  end

  # slack addition flow
  def self.invite_to_channel(token:, channel_id:, user_slack_id:)
    return false unless token.present? && channel_id.present? && user_slack_id.present?

    resp = post(token, "conversations.invite", { channel: channel_id, users: user_slack_id })
    body = resp.parsed_response.is_a?(Hash) ? resp.parsed_response : {}
    return true if body["ok"]
    return true if body["error"] == "already_in_channel"

    Rails.logger.warn("[SlackService] invite #{user_slack_id} -> #{channel_id} failed: #{body['error'] || resp.code}")
    false
  rescue StandardError => e
    Rails.logger.warn("[SlackService] invite error: #{e.message}")
    false
  end

  def self.send_welcome_dm(token:, user_slack_id:, username: nil)
    return unless token.present? && user_slack_id.present?

    name = username.presence || "there"
    text = "Hi #{name}! Welcome to Scraps. I'm Scrappy, and I've gone ahead and added you to all the relevant channels across the Slack related to Scraps. Have fun!!!"

    post(token, "chat.postMessage", { channel: user_slack_id, text: text }) rescue nil
  end

  def self.notify_project_review(user_slack_id:, project_name:, project_id:, action:, feedback_for_author: nil, reviewer_slack_id: nil, admin_slack_ids: [], scraps_awarded: 0, frontend_url: SCRAPS_URL, token:, rejection_reason: nil)
    return unless token.present? && user_slack_id.present?

    project_url = "#{frontend_url}/projects/#{project_id}"

    if action == "approved"
      blocks = [
        { type: "section", text: { type: "mrkdwn", text: ":tada: Your project *#{project_name}* was approved! Go check it out." } }
      ]
      blocks << { type: "section", text: { type: "mrkdwn", text: "*Feedback from reviewer:*\n#{feedback_for_author}" } } if feedback_for_author.present?
      blocks += [
        { type: "actions", elements: [{ type: "button", text: { type: "plain_text", text: "Check it out" }, url: project_url, action_id: "view_project" }] }
      ]
      post(token, "chat.postMessage", { channel: user_slack_id, text: "Your project was approved!", blocks: blocks }) rescue nil
      return
    end

    emoji, status_text = case action
    when "denied" then [":x:", "needs more work"]
    when "permanently_rejected" then [":no_entry:", "permanently rejected"]
    else [":question:", action]
    end

    author_blocks = [
      { type: "section", text: { type: "mrkdwn", text: "#{emoji} Your project *#{project_name}* has been #{status_text}!" } }
    ]
    author_blocks << { type: "section", text: { type: "mrkdwn", text: "*Feedback from reviewer:*\n#{feedback_for_author}" } } if feedback_for_author.present?
    author_blocks << { type: "section", text: { type: "mrkdwn", text: "*Reason:* #{rejection_reason}" } } if action == "permanently_rejected" && rejection_reason.present?
    author_blocks << { type: "actions", elements: [{ type: "button", text: { type: "plain_text", text: "View Project" }, url: project_url, action_id: "view_project" }] }

    post(token, "chat.postMessage", { channel: user_slack_id, text: "Your project has been #{status_text}", blocks: author_blocks }) rescue nil

    if action == "permanently_rejected" && admin_slack_ids.any?
      admin_blocks = [{ type: "section", text: { type: "mrkdwn", text: ":no_entry: *Project permanently rejected*\n*Project:* #{project_name} (ID: #{project_id})\n*Rejected by:* <@#{reviewer_slack_id}>\n*Reason:* #{rejection_reason}" } }]
      admin_slack_ids.each do |admin_id|
        post(token, "chat.postMessage", { channel: admin_id, text: "Project permanently rejected", blocks: admin_blocks }) rescue nil
      end
    end
  end

  def self.notify_shop_win(token:, user_slack_id:, item_name:, item_image: nil, frontend_url: SCRAPS_URL, activity_channel_id: nil)
    return unless token.present?

    if user_slack_id.present?
      blocks = [
        { type: "section", text: { type: "mrkdwn", text: ":tada: *You won #{item_name} from the Scraps shop!*\nCheck your orders to set your shipping address." } },
        { type: "actions", elements: [{ type: "button", text: { type: "plain_text", text: "View Orders" }, url: "#{frontend_url}/orders", action_id: "view_orders" }] }
      ]
      post(token, "chat.postMessage", { channel: user_slack_id, text: "You won #{item_name}!", blocks: blocks }) rescue nil
    end

    # Public announcement in the scraps activity channel.
    if activity_channel_id.present?
      who = user_slack_id.present? ? "<@#{user_slack_id}>" : "Someone"
      feed_blocks = [{ type: "section", text: { type: "mrkdwn", text: ":scraps: :tada: #{who} just won *#{item_name}* from the shop!" } }]
      feed_blocks << { type: "image", image_url: item_image, alt_text: item_name } if item_image.present?
      post(token, "chat.postMessage", { channel: activity_channel_id, text: "#{user_slack_id.present? ? 'A user' : 'Someone'} won #{item_name}", blocks: feed_blocks, unfurl_links: false }) rescue nil
    end
  end

  def self.tracking_line(tracking)
    value = tracking.to_s.strip
    return "Tracking: `#{value}`" unless value.match?(%r{\Ahttps?://\S+\z}i)

    url = value.gsub("&", "&amp;").gsub("<", "%3C").gsub(">", "%3E").gsub("|", "%7C")
    ":truck: <#{url}|Track your package>"
  end

  def self.notify_order_fulfilled(user_slack_id:, item_name:, tracking_number: nil, user_note: nil, token:, frontend_url: SCRAPS_URL)
    return unless token.present? && user_slack_id.present?

    text = tracking_number.present? ? ":package: *Your order for #{item_name} has been shipped!*\n#{tracking_line(tracking_number)}" : ":package: *Your order for #{item_name} has been fulfilled!*"
    text += "\nHere's a note from the team: #{user_note}" if user_note.present?

    post(token, "chat.postMessage", { channel: user_slack_id, text: text, blocks: [{ type: "section", text: { type: "mrkdwn", text: text } }] }) rescue nil
  end

  def self.notify_orders_fulfilled(user_slack_id:, item_names:, tracking_number: nil, user_note: nil, token:)
    return false unless token.present? && user_slack_id.present? && item_names.any?

    verb = tracking_number.present? ? "shipped" : "fulfilled"
    items = item_names.map { |n| "• #{n}" }.join("\n")
    text = ":package: *Your #{item_names.length == 1 ? 'order has' : 'orders have'} been #{verb}!*\n#{items}"
    text += "\n#{tracking_line(tracking_number)}" if tracking_number.present?
    text += "\nHere's a note from the team: #{user_note}" if user_note.present?

    resp = post(token, "chat.postMessage", { channel: user_slack_id, text: text, blocks: [{ type: "section", text: { type: "mrkdwn", text: text } }] })
    resp.parsed_response.is_a?(Hash) && resp.parsed_response["ok"] == true
  rescue StandardError
    false
  end

  def self.notify_order_undone(token:, user_slack_id:, item_name:, refund:, message: nil)
    return false unless token.present? && user_slack_id.present?

    text = ":leftwards_arrow_with_hook: *Your order for #{item_name} was undone.* #{refund} scraps have been returned to your balance."
    text += "\nHere's a note from the team: #{message}" if message.present?

    resp = post(token, "chat.postMessage", { channel: user_slack_id, text: text, blocks: [{ type: "section", text: { type: "mrkdwn", text: text } }] })
    resp.parsed_response.is_a?(Hash) && resp.parsed_response["ok"] == true
  rescue StandardError
    false
  end

  def self.notify_orders_rejected(token:, user_slack_id:, item_names:, refund:, message:)
    return false unless token.present? && user_slack_id.present?

    items = item_names.map { |n| "• #{n}" }.join("\n")
    text = ":x: *Your #{item_names.length == 1 ? 'order was' : "#{item_names.length} orders were"} rejected.*#{refund > 0 ? " #{refund} scraps have been returned to your balance." : ''}\n#{items}"
    text += "\n*Reason:* #{message}" if message.present?

    resp = post(token, "chat.postMessage", { channel: user_slack_id, text: text, blocks: [{ type: "section", text: { type: "mrkdwn", text: text } }] })
    resp.parsed_response.is_a?(Hash) && resp.parsed_response["ok"] == true
  rescue StandardError
    false
  end

  def self.notify_balance_adjusted(token:, user_slack_id:, amount:, new_balance:, message:)
    return false unless token.present? && user_slack_id.present?

    text = if amount.positive?
      ":moneybag: *#{amount} scraps were added to your balance.*"
    else
      ":money_with_wings: *#{amount.abs} scraps were removed from your balance.*"
    end
    text += " Your new balance is #{new_balance} scraps."
    text += "\n*Reason:* #{message}" if message.present?

    resp = post(token, "chat.postMessage", { channel: user_slack_id, text: text, blocks: [{ type: "section", text: { type: "mrkdwn", text: text } }] })
    resp.parsed_response.is_a?(Hash) && resp.parsed_response["ok"] == true
  rescue StandardError
    false
  end

  ROLE_CHANGE_ALERT_SLACK_IDS =%w[U0828FYS2UC].freeze

  def self.notify_role_change(token:, target_id:, target_username:, target_slack_id:, old_role:, new_role:, changed_by_username:, changed_by_slack_id:)
    return unless token.present?

    esc = ->(s) { s.to_s.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;") }
    who = target_slack_id.present? ? "<@#{target_slack_id}>" : "*#{esc.(target_username)}*"
    by = changed_by_slack_id.present? ? "<@#{changed_by_slack_id}>" : "*#{esc.(changed_by_username)}*"
    alert = %w[admin creator reviewer].include?(new_role) ? ":rotating_light:" : ":bust_in_silhouette:"
    text = "#{alert} *Role changed:* #{who} (user #{target_id}) `#{esc.(old_role)}` → `#{esc.(new_role)}`\nChanged by #{by} · <#{SCRAPS_URL}/admin/users/#{target_id}|view user>"

    ROLE_CHANGE_ALERT_SLACK_IDS.each do |slack_id|
      post(token, "chat.postMessage", { channel: slack_id, text: text, unfurl_links: false }) rescue nil
    end
  end
end
