Rails.application.config.after_initialize do
  if defined?(Rails::Server) && !Rails.env.test?
    Thread.new { Rails.application.executor.wrap { EmojiService.warm } }
  end
end
