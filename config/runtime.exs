import Config

if config_env() != :test do
  # name=salt.hash;name=salt.hash, made by scripts/make_logins.py
  users =
    for entry <- String.split(System.get_env("OPENWALL_USERS", ""), ";", trim: true), into: %{} do
      [name, stored] = String.split(entry, "=", parts: 2)
      {name, stored}
    end

  config :openwall,
    users: users,
    api_key_sha256: System.get_env("OPENWALL_API_KEY_SHA256", "")
end

if config_env() == :prod do
  host = System.fetch_env!("OPENWALL_HOST")

  config :openwall,
    database: System.get_env("OPENWALL_DATABASE", "/data/openwall.db"),
    socket: System.get_env("OPENWALL_SOCKET", "/socket/http.sock")

  config :openwall, OpenwallWeb.Endpoint,
    server: true,
    # A socket file, not a port: the container has no network.
    http: [ip: {:local, System.get_env("OPENWALL_SOCKET", "/socket/http.sock")}, port: 0],
    secret_key_base: System.fetch_env!("SECRET_KEY_BASE"),
    url: [host: host, scheme: "https", port: 443],
    check_origin: ["https://#{host}"]
end
