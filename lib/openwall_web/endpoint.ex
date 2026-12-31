defmodule OpenwallWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :openwall

  @session_options [
    store: :cookie,
    key: Application.compile_env!(:openwall, :session_cookie),
    secure: Application.compile_env!(:openwall, :secure_cookie),
    signing_salt: "openwall-session",
    encryption_salt: "openwall-session-enc",
    same_site: "Lax",
    http_only: true,
    path: "/",
    max_age: 30 * 24 * 3600
  ]

  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: false

  plug :headers

  plug Plug.Static,
    at: "/_app",
    from: {:openwall, "priv/static"},
    only: ~w(app.css app.js icon.svg public-sans.woff2)

  plug Plug.Static, at: "/_app", from: {:phoenix, "priv/static"}, only: ~w(phoenix.min.js)

  plug Plug.Static,
    at: "/_app",
    from: {:phoenix_live_view, "priv/static"},
    only: ~w(phoenix_live_view.min.js)

  # Pictures come over the live socket, so what comes in here is small: a login, or a move.
  plug Plug.Parsers,
    parsers: [:urlencoded, :json],
    json_decoder: Jason,
    length: 64_000,
    pass: ["*/*"]

  plug Plug.Head
  plug Plug.Session, @session_options
  plug OpenwallWeb.Router

  @csp "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; font-src 'self'; " <>
         "connect-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'"

  defp headers(conn, _) do
    Plug.Conn.merge_resp_headers(conn, [
      {"content-security-policy", @csp},
      {"x-content-type-options", "nosniff"},
      {"x-frame-options", "DENY"},
      {"referrer-policy", "same-origin"},
      {"x-robots-tag", "noindex, nofollow"}
    ])
  end
end
