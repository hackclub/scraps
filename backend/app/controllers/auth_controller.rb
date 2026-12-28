class AuthController < ApplicationController
  CACHET_ATTEMPTS = 3

  HACKCLUB_AUTH_URL = "https://auth.hackclub.com"

  # Scopes granted to this client by HQ (confirmed 2026-09-01). Override via HCAUTH_SCOPE.
  #   phone     -> phone_number
  #   birthdate -> birthdate
  #   address   -> address (OIDC address claim object)
  OAUTH_SCOPE = ENV.fetch("HCAUTH_SCOPE", "openid email name profile verification_status slack_id phone birthdate address")

  def collect_email
    email = params[:email].to_s.strip
    unless email.match?(/\A[^\s@]+@[^\s@]+\.[^\s@]+\z/)
      return render_json({ error: "Invalid email" }, status: :unprocessable_entity)
    end
    UserActivity.create!(email: email, action: "auth_started")
    render_json({ success: true })
  end

  OAUTH_STATE_COOKIE = "oauth_state"
  POST_LOGIN_REDIRECT_COOKIE = "post_login_redirect"

  def login
    nonce = SecureRandom.hex(16)
    cookies[OAUTH_STATE_COOKIE] = {
      value: nonce,
      httponly: true,
      secure: !Rails.env.development?,
      same_site: :lax,
      path: "/",
      expires: 10.minutes.from_now
    }
    next_path = safe_next_path(params[:next])
    if next_path
      cookies[POST_LOGIN_REDIRECT_COOKIE] = {
        value: next_path,
        httponly: true,
        secure: !Rails.env.development?,
        same_site: :lax,
        path: "/",
        expires: 10.minutes.from_now
      }
    else
      cookies.delete(POST_LOGIN_REDIRECT_COOKIE, path: "/")
    end
    redirect_to authorization_url(nonce, params[:r], params[:s]), allow_other_host: true
  end

  def dev_login
    return head :not_found unless Rails.env.development?
    db_host = ActiveRecord::Base.connection_db_config.configuration_hash[:host].to_s
    return render plain: "dev-login is disabled when not on a local database", status: :forbidden unless %w[localhost 127.0.0.1 ::1].include?(db_host)

    username = params[:username].to_s.gsub(/[^a-zA-Z0-9_\-]/, "").presence || "dev_admin"
    role = %w[member reviewer admin creator].include?(params[:role]) ? params[:role] : "admin"
    conn = ActiveRecord::Base.connection
    sub = conn.quote("dev:#{username}")

    user_id = conn.select_value("SELECT id FROM users WHERE sub = #{sub}")
    user_id ||= conn.select_value(<<~SQL)
      INSERT INTO users (sub, username, email, role, has_been_onboarded, tutorial_completed, slack_id, created_at, updated_at)
      VALUES (#{sub}, #{conn.quote(username)}, #{conn.quote("#{username}@dev.local")}, #{conn.quote(role)}, true, true, #{conn.quote(params[:slack_id].presence)}, NOW(), NOW())
      RETURNING id
    SQL
    conn.execute("UPDATE users SET role = #{conn.quote(role)}, updated_at = NOW() WHERE id = #{user_id.to_i}")

    token = SecureRandom.uuid
    expires_at = 7.days.from_now
    conn.execute(
      ActiveRecord::Base.sanitize_sql_array(
        ["INSERT INTO sessions (token, user_id, expires_at, created_at) VALUES (?, ?, ?, NOW())",
         Session.hash_token(token), user_id.to_i, expires_at.utc.iso8601]
      )
    )
    cookies["session"] = { value: token, httponly: true, path: "/", expires: expires_at, same_site: :lax }

    redirect_to "#{ENV.fetch('FRONTEND_URL') { 'http://localhost:5173' }}/admin", allow_other_host: true
  end

  def callback
    code = params[:code]
    frontend_url = ENV.fetch("FRONTEND_URL") { "http://localhost:5173" }

    expected_nonce = cookies[OAUTH_STATE_COOKIE].to_s
    cookies.delete(OAUTH_STATE_COOKIE, path: "/")
    next_path = safe_next_path(cookies[POST_LOGIN_REDIRECT_COOKIE])
    cookies.delete(POST_LOGIN_REDIRECT_COOKIE, path: "/")
    state_nonce, state_rest = params[:state].to_s.split(".", 2)
    unless expected_nonce.present? && state_nonce.present? && ActiveSupport::SecurityUtils.secure_compare(expected_nonce, state_nonce)
      return redirect_to "#{frontend_url}/auth/error?reason=auth-failed", allow_other_host: true
    end

    unless code
      return redirect_to "#{frontend_url}/auth/error?reason=auth-failed", allow_other_host: true
    end

    tokens = exchange_code_for_tokens(code)
    unless tokens
      return redirect_to "#{frontend_url}/auth/error?reason=auth-failed", allow_other_host: true
    end

    me_response = fetch_user_identity(tokens["access_token"])
    unless me_response
      return redirect_to "#{frontend_url}/auth/error?reason=auth-failed", allow_other_host: true
    end

    identity = me_response["identity"]

    # Only "verified" and "pending" get in. Everything else (needs_submission,
    # ineligible, unverified, null, or any future value) is turned away.
    unless %w[verified pending].include?(identity["verification_status"])
      reason = identity["verification_status"] == "needs_submission" ? "needs-verification" : "not-eligible"
      return redirect_to "#{frontend_url}/auth/error?reason=#{reason}", allow_other_host: true
    end

    unless login_permitted?(identity)
      return redirect_to "#{frontend_url}/auth/error?reason=not-allowed", allow_other_host: true
    end

    begin
      user = create_or_update_user(identity, tokens)
    rescue => e
      msg = e.message
      Rails.logger.error("[AUTH] create_or_update_user failed: #{e.class}: #{msg}")
      if msg == "not-eligible"
        return redirect_to "#{frontend_url}/auth/error?reason=not-eligible", allow_other_host: true
      end
      return redirect_to "#{frontend_url}/auth/error?reason=auth-failed", allow_other_host: true
    end

    UserActivity.create!(user_id: user.id, email: identity["primary_email"], action: "auth_completed")

    referral_code, signup_source = state_rest.to_s.split(".", 2)

    if @new_user && referral_code.present?
      begin
        ReferralService.attach(user, referral_code)
      rescue StandardError => e
        Rails.logger.error("[AUTH] referral attach failed: #{e.message}")
      end
    end

    if @new_user && SignupSource.valid_slug?(signup_source)
      begin
        user.update_columns(signup_source: signup_source)
      rescue StandardError => e
        Rails.logger.error("[AUTH] signup source save failed: #{e.message}")
      end
    end

    AirtableUserSyncJob.perform_later(user.id, first_name: @airtable_first_name, last_name: @airtable_last_name)
    SlackChannelJoinJob.perform_later(user.id) if @new_user && user.slack_id.present?

    if user.role == "banned"
      return redirect_to "https://fraud.hackclub.com", allow_other_host: true
    end

    # Check Hackatime ban
    begin
      ht_user = HackatimeService.get_user(identity["primary_email"], identity["slack_id"])
      if ht_user && ht_user[:banned]
        return redirect_to "https://fraud.hackclub.com", allow_other_host: true
      end
    rescue StandardError => e
      Rails.logger.error("[AUTH] Failed to check Hackatime ban: #{e.message}")
    end

    token = SecureRandom.uuid
    expires_at = 7.days.from_now
    ActiveRecord::Base.connection.execute(
      ActiveRecord::Base.sanitize_sql_array(
        ["INSERT INTO sessions (token, user_id, expires_at, created_at) VALUES (?, ?, ?, NOW())",
         Session.hash_token(token), user.id, expires_at.utc.iso8601]
      )
    )

    is_dev = Rails.env.development?
    cookie_opts = {
      value: token,
      httponly: true,
      path: "/",
      expires: expires_at,
      same_site: :lax
    }
    cookie_opts[:secure] = true unless is_dev
    cookies["session"] = cookie_opts

    redirect_url = ERB::Util.html_escape("#{frontend_url}#{next_path || '/dashboard'}")
    render html: "<!DOCTYPE html><html><head><meta http-equiv='refresh' content='0;url=#{redirect_url}'></head><body>Redirecting...</body></html>".html_safe,
           content_type: "text/html"
  end

  def me
    unless current_user
      return render_json({ user: nil })
    end

    if current_user.role == "banned"
      return render_json({ user: nil, banned: true })
    end

    # The tutorial bonus is awarded once in UserController#complete_tutorial;
    # no need to re-check (a locking transaction) on every profile fetch.
    balance = ScrapsService.get_user_scraps_balance(current_user.id)
    render_json({
      user: {
        id: current_user.id,
        username: current_user.username,
        email: current_user.email,
        avatar: current_user.avatar,
        slack_id: current_user.slack_id,
        scraps: balance[:balance],
        role: current_user.role,
        tutorial_completed: current_user.tutorial_completed,
        allow_ship: current_user.allow_ship,
        explore_enabled: SiteSetting.enabled?(:explore)
      }
    })
  end

  def logout
    token = request.cookies["session"]
    if token.present?
      ActiveRecord::Base.connection.execute(
        ActiveRecord::Base.sanitize_sql_array(["DELETE FROM sessions WHERE token = ?", Session.hash_token(token)])
      )
      cookies.delete("session")
    end
    render_json({ success: true })
  end

  private

  def safe_next_path(raw)
    path = raw.to_s
    return nil if path.length > 2000
    return nil unless path.start_with?("/") && !path.start_with?("//")
    return nil if path.match?(/[\x00-\x1f\\]/) || path.start_with?("/auth/")
    path
  end

  def authorization_url(nonce, referral_code = nil, signup_source = nil)
    query = {
      client_id: ENV["HCAUTH_CLIENT_ID"],
      redirect_uri: ENV.fetch("HCAUTH_REDIRECT_URI") { "http://localhost:3000/api/auth/callback/hackclub" },
      response_type: "code",
      scope: OAUTH_SCOPE
    }
    # HC Auth echoes `state` back to the callback unchanged: we use it to carry
    # the referral code through the redirect (the SPA has no server session).
    code = referral_code.to_s.strip.delete(".")
    source = signup_source.to_s.strip.downcase
    source = nil unless SignupSource.valid_slug?(source)
    query[:state] = [nonce, code, source].compact.join(".")
    "#{HACKCLUB_AUTH_URL}/oauth/authorize?#{URI.encode_www_form(query)}"
  end

  def exchange_code_for_tokens(code)
    resp = HTTParty.post(
      "#{HACKCLUB_AUTH_URL}/oauth/token",
      headers: { "Content-Type" => "application/x-www-form-urlencoded" },
      body: URI.encode_www_form(
        client_id: ENV["HCAUTH_CLIENT_ID"],
        client_secret: ENV["HCAUTH_CLIENT_SECRET"],
        redirect_uri: ENV.fetch("HCAUTH_REDIRECT_URI") { "http://localhost:3000/api/auth/callback/hackclub" },
        code: code,
        grant_type: "authorization_code"
      )
    )
    resp.success? ? resp.parsed_response : nil
  rescue StandardError
    nil
  end

  def fetch_user_identity(access_token)
    resp = HTTParty.get(
      "#{HACKCLUB_AUTH_URL}/api/v1/me",
      headers: { "Authorization" => "Bearer #{access_token}" }
    )
    resp.success? ? resp.parsed_response : nil
  rescue StandardError
    nil
  end

  def create_or_update_user(identity, tokens)
    if identity["ysws_eligible"] == false
      raise "not-eligible"
    end

    username = nil
    avatar_url = nil

    # Primary source: Cachet (cachet.dunkirk.sh), a public proxy/cache for Slack
    # profile pictures and display names. Needs no bot scope, unlike users.info.
    if identity["slack_id"].present?
      cachet = fetch_cachet_profile(identity["slack_id"])
      if cachet
        username = cachet["displayName"].presence || cachet["realName"].presence
        # Store the direct slack-edge URL (refreshed each login) rather than the
        # Cachet permalink, so the avatar keeps working if Cachet is unreachable.
        avatar_url = cachet["imageUrl"].presence
      end
    end

    # Secondary: a direct users.info lookup, only useful if the bot token has the
    # users:read scope. Also the source of the Airtable first/last name split.
    if (username.nil? || avatar_url.nil?) && identity["slack_id"].present? && ENV["SLACK_BOT_TOKEN"].present?
      profile = fetch_slack_profile(identity["slack_id"])
      if profile
        username ||= profile["display_name"].presence || profile["real_name"]
        avatar_url ||= profile["image_512"] || profile["image_192"] || profile["image_72"]
        @airtable_first_name = profile["first_name"]
        @airtable_last_name = profile["last_name"]
      end
    end

    # Final fallback: the name from Hack Club Auth (there is no avatar there).
    auth_name = [identity["first_name"], identity["last_name"]]
                .map { |s| s.to_s.strip.presence }.compact.join(" ").presence
    @airtable_first_name ||= identity["first_name"]
    @airtable_last_name ||= identity["last_name"]

    conn = ActiveRecord::Base.connection
    # Present once the `address` / `birthdate` / `phone` scopes are granted; {} / nil otherwise.
    addr = primary_address(identity)
    # HC Auth has no top-level legal name; the primary address carries the legal name.
    legal_first = identity["legal_first_name"].presence || addr["first_name"].presence
    legal_last  = identity["legal_last_name"].presence || addr["last_name"].presence

    existing = conn.select_one(
      "SELECT id FROM users WHERE sub = #{conn.quote(identity['id'])}"
    )
    @new_user = existing.nil?

    if existing
      conn.execute(<<~SQL)
        UPDATE users SET
          username = COALESCE(#{conn.quote(username)}, NULLIF(NULLIF(username, 'Unknown'), ''), #{conn.quote(auth_name)}, username),
          email = COALESCE(#{conn.quote(identity['primary_email'])}, email),
          slack_id = #{conn.quote(identity['slack_id'])},
          first_name = COALESCE(#{conn.quote(identity['first_name'])}, first_name),
          avatar = COALESCE(#{conn.quote(avatar_url)}, avatar),
          verification_status = #{conn.quote(identity['verification_status'])},
          ysws_eligible = #{conn.quote(identity['ysws_eligible'])},
          phone = COALESCE(#{conn.quote(identity['phone_number'])}, phone),
          birthday = COALESCE(#{conn.quote(identity['birthday'])}, birthday),
          legal_first_name = COALESCE(#{conn.quote(legal_first)}, legal_first_name),
          legal_last_name = COALESCE(#{conn.quote(legal_last)}, legal_last_name),
          address_line1 = COALESCE(#{conn.quote(addr['line_1'])}, address_line1),
          address_line2 = COALESCE(#{conn.quote(addr['line_2'])}, address_line2),
          address_city = COALESCE(#{conn.quote(addr['city'])}, address_city),
          address_state = COALESCE(#{conn.quote(addr['state'])}, address_state),
          address_postal_code = COALESCE(#{conn.quote(addr['postal_code'])}, address_postal_code),
          address_country = COALESCE(#{conn.quote(addr['country'])}, address_country),
          updated_at = NOW()
        WHERE sub = #{conn.quote(identity['id'])}
      SQL
      user = User.find(existing["id"])
    else
      conn.execute(<<~SQL)
        INSERT INTO users (
          sub, slack_id, username, first_name, email, avatar,
          verification_status, ysws_eligible, phone, birthday, legal_first_name, legal_last_name,
          address_line1, address_line2, address_city, address_state, address_postal_code, address_country,
          role, tutorial_completed, language, created_at, updated_at
        )
        VALUES (
          #{conn.quote(identity['id'])},
          #{conn.quote(identity['slack_id'])},
          #{conn.quote(username || auth_name)},
          #{conn.quote(identity['first_name'])},
          #{conn.quote(identity['primary_email'] || '')},
          #{conn.quote(avatar_url)},
          #{conn.quote(identity['verification_status'])},
          #{conn.quote(identity['ysws_eligible'])},
          #{conn.quote(identity['phone_number'])},
          #{conn.quote(identity['birthday'])},
          #{conn.quote(legal_first)},
          #{conn.quote(legal_last)},
          #{conn.quote(addr['line_1'])},
          #{conn.quote(addr['line_2'])},
          #{conn.quote(addr['city'])},
          #{conn.quote(addr['state'])},
          #{conn.quote(addr['postal_code'])},
          #{conn.quote(addr['country'])},
          'member', false, 'en', NOW(), NOW()
        )
      SQL
      user = User.find_by!(sub: identity["id"])
    end

    user.update!(access_token: tokens["access_token"], refresh_token: tokens["refresh_token"], id_token: tokens["id_token"])
    user
  end

  # Login allowlist gate. Open while the table is empty; once entries exist, only
  # listed emails / Slack IDs may log in. Existing admins/creators always pass so
  # the list can't lock everyone out.
  def login_permitted?(identity)
    return true if LoginAllowlistEntry.permits?(
      email: identity["primary_email"], slack_id: identity["slack_id"]
    )

    existing = ActiveRecord::Base.connection.select_value(
      "SELECT role FROM users WHERE sub = #{ActiveRecord::Base.connection.quote(identity['id'])}"
    )
    %w[admin creator].include?(existing)
  end

  # The user's primary address from Hack Club Auth (identity["addresses"]), or {}.
  # Empty until the OAuth app is granted the `addresses` scope.
  def primary_address(identity)
    addrs = identity["addresses"]
    return {} unless addrs.is_a?(Array) && addrs.any?
    (addrs.find { |a| a["primary"] } || addrs.first || {})
  end

  def fetch_slack_profile(slack_id)
    resp = HTTParty.get(
      "https://slack.com/api/users.info?user=#{slack_id}",
      headers: { "Authorization" => "Bearer #{ENV['SLACK_BOT_TOKEN']}" }
    )
    return nil unless resp.success?
    data = resp.parsed_response
    return nil unless data["ok"]
    data.dig("user", "profile")
  rescue StandardError
    nil
  end

  # https://cachet.dunkirk.sh/swagger | { displayName, realName, pronouns, imageUrl, ... }
  def fetch_cachet_profile(slack_id)
    CACHET_ATTEMPTS.times do |attempt|
      sleep 1 if attempt.positive?
      resp = HTTParty.get("https://cachet.dunkirk.sh/users/#{slack_id}", timeout: 5)
      next if resp.code == 202
      return nil unless resp.success?
      data = resp.parsed_response
      return data.is_a?(Hash) ? data : nil
    end
    nil
  rescue StandardError
    nil
  end
end
