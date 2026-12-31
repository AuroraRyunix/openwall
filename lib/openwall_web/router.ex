defmodule OpenwallWeb.Router do
  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {OpenwallWeb.Layouts, :root}
    plug :protect_from_forgery
  end

  pipeline :signed_in do
    plug OpenwallWeb.Auth, :require_user
  end

  pipeline :api do
    plug OpenwallWeb.Auth, :require_key
  end

  get "/health", OpenwallWeb.ApiController, :health

  scope "/", OpenwallWeb do
    pipe_through :browser
    get "/login", LoginController, :new
    post "/login", LoginController, :create
  end

  scope "/", OpenwallWeb do
    pipe_through [:browser, :signed_in]
    post "/logout", LoginController, :delete

    live_session :wall, on_mount: OpenwallWeb.Auth do
      live "/", WallLive, :wall
      live "/card/:id", WallLive, :card
      live "/bin", WallLive, :bin
      live "/history", WallLive, :history
    end
  end

  scope "/", OpenwallWeb do
    pipe_through [:fetch_session, :signed_in]
    get "/images/:id", ApiController, :image
  end

  # Reading, moving a card and responding to one. Nothing here edits or deletes.
  scope "/api", OpenwallWeb do
    pipe_through :api
    get "/cards", ApiController, :index
    get "/cards/:id", ApiController, :show
    post "/cards/:id/move", ApiController, :move
    post "/cards/:id/responses", ApiController, :respond
    get "/images/:id", ApiController, :image
  end
end
