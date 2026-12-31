import Config

config :openwall, OpenwallWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4081],
  server: false,
  check_origin: false,
  secret_key_base: String.duplicate("test", 20)

config :openwall,
  session_cookie: "openwall",
  secure_cookie: false,
  database: ":memory:",
  hash_rounds: 10

config :logger, level: :warning
