defmodule OpenwallWeb.Layouts do
  use Phoenix.Component

  @static Path.expand("../../priv/static", __DIR__)
  for file <- ~w(app.css app.js), do: @external_resource(Path.join(@static, file))

  @versions Map.new(~w(app.css app.js), fn file ->
              {file,
               @static
               |> Path.join(file)
               |> File.read!()
               |> :erlang.md5()
               |> Base.encode16()
               |> binary_part(0, 8)}
            end)

  defp asset(file), do: "/_app/#{file}?v=#{@versions[file]}"

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Plug.CSRFProtection.get_csrf_token()} />
        <.live_title suffix=" · Openwall">{assigns[:page_title] || "Wall"}</.live_title>
        <link rel="icon" type="image/svg+xml" href="/_app/icon.svg" />
        <link rel="stylesheet" href={asset("app.css")} />
        <script defer src="/_app/phoenix.min.js">
        </script>
        <script defer src="/_app/phoenix_live_view.min.js">
        </script>
        <script defer src={asset("app.js")}>
        </script>
      </head>
      <body>
        <%!-- Not after a wrong password: then the message is what matters. --%>
        <div :if={!assigns[:error]} id="splash" aria-hidden="true">
          <div class="bars"><i></i><i></i><i></i></div>
          <span>Openwall</span>
        </div>
        {@inner_content}
      </body>
    </html>
    """
  end

  def login(assigns) do
    ~H"""
    <main class="login">
      <h1>Openwall</h1>
      <form method="post" action="/login">
        <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
        <p :if={@error} class="error" role="alert">{@error}</p>
        <label for="username">Username</label>
        <input
          id="username"
          name="username"
          value={@name}
          autocomplete="username"
          autocapitalize="none"
          spellcheck="false"
          required
          autofocus
        />
        <label for="password">Password</label>
        <input id="password" name="password" type="password" autocomplete="current-password" required />
        <button class="primary">Sign in</button>
      </form>
    </main>
    """
  end
end
