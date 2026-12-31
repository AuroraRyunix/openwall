import Config

config :openwall, OpenwallWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4080],
  check_origin: false,
  secret_key_base: String.duplicate("dev", 30)

config :openwall,
  session_cookie: "openwall",
  secure_cookie: false,
  database: Path.expand("../tmp/dev.db", __DIR__)
