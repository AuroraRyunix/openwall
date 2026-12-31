defmodule OpenwallWeb.Auth do
  @moduledoc "Who is signed in, for pages, for the live socket, and for the API."
  import Plug.Conn
  alias Openwall.Accounts

  @max_age 30 * 24 * 3600

  def init(what), do: what

  def call(conn, :require_user) do
    if user = user(get_session(conn)) do
      assign(conn, :user, user)
    else
      conn |> Phoenix.Controller.redirect(to: "/login") |> halt()
    end
  end

  def call(conn, :require_key) do
    if Accounts.api_key?(key(conn)) do
      conn
    else
      conn
      |> put_status(401)
      |> Phoenix.Controller.json(%{error: "Send your key as: Authorization: Bearer <key>"})
      |> halt()
    end
  end

  def on_mount(:default, _params, session, socket) do
    if user = user(session),
      do: {:cont, Phoenix.Component.assign(socket, :user, user)},
      else: {:halt, Phoenix.LiveView.redirect(socket, to: "/login")}
  end

  def sign_in(conn, user) do
    conn
    |> configure_session(renew: true)
    |> clear_session()
    |> put_session("user", user)
    |> put_session("since", System.os_time(:second))
    |> put_session("password", Accounts.fingerprint(user))
    # Lets a sign-out close the pages this browser still has open.
    |> put_session(
      "live_socket_id",
      "session:" <> Base.url_encode64(:crypto.strong_rand_bytes(12))
    )
  end

  def user(%{"user" => user, "since" => since, "password" => print}) do
    if is_binary(print) and Accounts.fingerprint(user) == print and
         System.os_time(:second) - since < @max_age,
       do: user
  end

  def user(_), do: nil

  # Never from the address: those end up in logs and histories.
  defp key(conn) do
    case {get_req_header(conn, "authorization"), get_req_header(conn, "x-api-key")} do
      {["Bearer " <> key | _], _} -> String.trim(key)
      {_, [key | _]} -> String.trim(key)
      _ -> nil
    end
  end
end
