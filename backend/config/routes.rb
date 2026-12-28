Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check
  get "/", to: proc { [200, {}, ["if you dm @iamalive abt finding this you may get cool stickers"]] }

  # Auth
  get "oauth/callback", to: "auth#callback"
  get "api/auth/callback/hackclub", to: "auth#callback"
  scope :auth do
    post   "collect-email",  to: "auth#collect_email"
    get    "login",          to: "auth#login"
    get    "callback",       to: "auth#callback"
    get    "me",             to: "auth#me"
    post   "logout",         to: "auth#logout"
    get    "dev-login",      to: "auth#dev_login" if Rails.env.development?
  end

  scope :admin do
    mount Blazer::Engine, at: "blazer"
  end

  spa_navigation = ->(req) do
    req.get_header("HTTP_SEC_FETCH_DEST") == "document" ||
      req.get_header("HTTP_ACCEPT").to_s.include?("text/html")
  end
  get "*path", to: "static#fallback", constraints: spa_navigation, format: false

  # Projects
  scope :projects do
    get    "explore",              to: "projects#explore"
    get    "/",                    to: "projects#index"
    post   "/",                    to: "projects#create"
    get    ":id",                  to: "projects#show"
    put    ":id",                  to: "projects#update"
    delete ":id",                  to: "projects#destroy"
    post   ":id/restore",          to: "projects#restore"
    post   ":id/submit",           to: "projects#submit"
    post   ":id/unsubmit",         to: "projects#unsubmit"
    get    ":id/reviews",          to: "projects#reviews"
    get    ":id/payout-roll",      to: "projects#payout_roll"
    post   ":id/payout-roll/roll", to: "projects#payout_roll_roll"
    post   ":id/payout-roll/keep", to: "projects#payout_roll_keep"
  end

  # Shop
  scope :shop do
    get    "items",                        to: "shop#items"
    get    "items/:id",                    to: "shop#show_item"
    post   "items/:id/heart",              to: "shop#heart"
    post   "items/:id/purchase",           to: "shop#purchase"
    post   "items/:id/try-luck",           to: "shop#try_luck"
    post   "items/:id/upgrade-probability", to: "shop#upgrade_probability"
    post   "items/:id/refinery/undo",      to: "shop#refinery_undo"
    post   "items/:id/refinery/undo-all",  to: "shop#refinery_undo_all"
    get    "items/:id/leaderboard",        to: "shop#item_leaderboard"
    get    "items/:id/buyers",             to: "shop#item_buyers"
    get    "items/:id/hearts",             to: "shop#item_hearts"
    get    "categories",                   to: "shop#categories"
    get    "balance",                      to: "shop#balance"
    get    "orders",                       to: "shop#orders"
    get    "orders/pending-address",       to: "shop#pending_address"
    post   "orders/:id/address",           to: "shop#set_address"
    post   "orders/:id/size",              to: "shop#set_order_size"
    get    "addresses",                    to: "shop#addresses"
    post   "addresses/resync",             to: "shop#resync_addresses"
    get    "daily",                        to: "shop#daily_picks"
    get    "retained",                     to: "shop#retained_items"
    post   "suggestions",                  to: "shop#suggest_item"
    post   "retained/:id",                 to: "shop#retain_item"
    delete "retained/:id",                 to: "shop#unretain_item"
    get    "gachapons",                    to: "shop#gachapons"
    post   "gachapons/:id/purchase",       to: "shop#purchase_gachapon"
    get    "consolation",                  to: "shop#consolation_credits"
    post   "consolation/:id/claim",        to: "shop#claim_consolation"
  end

  get "community-goal", to: "community_goal#show"

  # Referrals
  scope :referrals do
    get "me",          to: "referrals#me"
    get "leaderboard", to: "referrals#leaderboard"
    post "claim/:reward", to: "referrals#claim"
  end

  # Leaderboard
  scope :leaderboard do
    get "/",                  to: "leaderboard#index"
    get "views",              to: "leaderboard#views"
    get "probability-leaders", to: "leaderboard#probability_leaders"
  end

  # News
  scope :emojis do
    get "/",      to: "emojis#search"
    get "lookup", to: "emojis#lookup"
  end

  scope :news do
    get "/",       to: "news#index"
    get "latest",  to: "news#latest"
  end

  # User
  scope :user do
    get    "me",                to: "user#me"
    put    "language",          to: "user#update_language"
    post   "complete-tutorial", to: "user#complete_tutorial"
    get    "tutorial-gachapon", to: "user#tutorial_gachapon"
    get    "profile/:id",       to: "user#profile"
    get    "settings",          to: "user#settings"
    put    "settings",          to: "user#update_settings"
  end

  scope :streak do
    get  "/",     to: "streak#show"
    post "claim", to: "streak#claim"
  end

  scope :raffle do
    get "entries",       to: "raffle#show"
    put "entries/:week", to: "raffle#update"
  end

  scope :showntell do
    get  "/", to: "showntell#show"
    post "/", to: "showntell#create"
    post "votes/:project_id", to: "showntell#vote"
  end

  # Hackatime
  scope :hackatime do
    get "projects", to: "hackatime#projects"
  end

  # Upload
  scope :upload do
    post "image", to: "upload#image"
  end

  # Admin
  scope :admin do
    get    "stats",                           to: "admin#stats"
    get    "config",                          to: "admin#pricing_config"
    get    "budget",                          to: "admin#budget"
    get    "raffle-tickets",                  to: "admin#raffle_tickets"
    get    "item-suggestions",                to: "admin#item_suggestions"
    delete "item-suggestions/:id",            to: "admin#delete_item_suggestion"
    get    "site-settings",                   to: "admin#site_settings"
    put    "site-settings/:key",              to: "admin#update_site_setting"
    get    "community-goal",                  to: "admin#community_goal"
    put    "community-goal",                  to: "admin#save_community_goal"
    delete "community-goal",                  to: "admin#delete_community_goal"

    # Referrals
    get    "referrals",                       to: "referrals#admin_list"

    get    "signup-sources",                  to: "signup_sources#index"
    post   "signup-sources",                  to: "signup_sources#create"
    delete "signup-sources/:id",              to: "signup_sources#destroy"

    get    "review-macros",                   to: "review_macros#index"
    post   "review-macros",                   to: "review_macros#create"
    put    "review-macros/:id",               to: "review_macros#update"
    delete "review-macros/:id",               to: "review_macros#destroy"

    # Login allowlist
    get    "login-allowlist",                 to: "admin#login_allowlist"
    get    "login-allowlist/users",           to: "admin#login_allowlist_users"
    post   "login-allowlist",                 to: "admin#add_login_allowlist"
    delete "login-allowlist/:id",             to: "admin#delete_login_allowlist"

    # Users
    get    "users",                           to: "admin#users"
    get    "users/:id",                       to: "admin#show_user"
    delete "users/:id",                       to: "admin#delete_user"
    put    "users/:id/role",                  to: "admin#update_role"
    put    "users/:id/deadline-overrides",    to: "admin#update_deadline_overrides"
    put    "users/:id/notes",                 to: "admin#update_notes"
    get    "users/:id/bonuses",               to: "admin#user_bonuses"
    get    "users/:id/timeline",              to: "admin#user_timeline"
    post   "users/:id/reject-all-orders",     to: "admin#reject_all_orders"
    post   "users/:id/adjust-balance",        to: "admin#adjust_balance"
    post   "users/:id/raffle-tickets",        to: "admin#adjust_raffle_tickets"
    post   "users/:id/fetch-address",         to: "admin#fetch_user_address"
    post   "users/:id/resync-orders",         to: "admin#resync_user_orders"
    delete "bonuses/:id",                     to: "admin#delete_bonus"

    # Reviews
    get    "reviews",                         to: "admin#reviews"
    get    "reviews/:id",                     to: "admin#show_review"
    post   "reviews/:id",                     to: "admin#submit_review"


    # Orders
    get    "orders",                          to: "admin#orders"
    get    "orders/needs-info-count",         to: "admin#orders_needs_info_count"
    get    "orders/:id",                      to: "admin#show_order"
    post   "orders/fulfill",                  to: "admin#fulfill_orders"
    patch  "orders/:id",                      to: "admin#update_order"
    patch  "orders/:id/notes",                to: "admin#update_order_notes"
    patch  "orders/:id/later",                to: "admin#update_order_later"
    get    "orders/:id/undo-preview",         to: "admin#undo_order_preview"
    post   "orders/:id/undo",                 to: "admin#undo_order"
    delete "orders/:id",                      to: "admin#delete_order"
    post   "orders/:id/restore",              to: "admin#restore_order"

    # Shop management
    post   "shop/compute-pricing",            to: "admin#compute_pricing"
    post   "shop/compute-roll-costs",         to: "admin#compute_roll_costs"
    get    "shop/items",                      to: "admin#shop_items"
    post   "shop/items",                      to: "admin#create_shop_item"
    put    "shop/items/:id",                  to: "admin#update_shop_item"
    delete "shop/items/:id",                  to: "admin#delete_shop_item"
    get    "shop/gachapons",                  to: "admin#gachapons"
    post   "shop/gachapons",                  to: "admin#create_gachapon"
    put    "shop/gachapons/:id",              to: "admin#update_gachapon"
    delete "shop/gachapons/:id",              to: "admin#delete_gachapon"

    # News
    get    "news",                            to: "admin#news_index"
    post   "news",                            to: "admin#create_news"
    put    "news/:id",                        to: "admin#update_news"
    delete "news/:id",                        to: "admin#delete_news"

    # Projects (admin actions)
    get    "projects",                        to: "admin#projects_index"
    post   "projects/:id/sync-hours",         to: "admin#sync_hours"
    post   "projects/:id/unship",             to: "admin#unship_project"
    put    "projects/:id/notes",              to: "admin#update_project_notes"

  end

  # Serves the SvelteKit SPA for any route not matched above, so client-side routing
  # (e.g. a hard refresh on /projects/123) works when Rails serves the built frontend.
  get "*path", to: "static#fallback", constraints: ->(req) { req.format.html? }
end
