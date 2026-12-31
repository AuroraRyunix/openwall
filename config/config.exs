import Config

config :openwall, OpenwallWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  url: [host: "localhost"],
  pubsub_server: Openwall.PubSub,
  render_errors: [
    formats: [html: OpenwallWeb.ErrorHTML, json: OpenwallWeb.ErrorJSON],
    layout: false
  ],
  live_view: [signing_salt: "openwall-lv"]

# __Host-: this name only, over https only, and no neighbouring site can set it.
config :openwall, session_cookie: "__Host-openwall", secure_cookie: true

config :phoenix, :json_library, Jason
config :logger, :default_formatter, format: "$time [$level] $message\n"

import_config "#{config_env()}.exs"
