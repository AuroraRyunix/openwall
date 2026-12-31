defmodule OpenwallWeb.LoginController do
  use Phoenix.Controller, formats: [:html]
  import Plug.Conn
  alias Openwall.{Accounts, LoginLimit}

  plug :put_view, html: OpenwallWeb.Layouts

  def new(conn, _) do
    if OpenwallWeb.Auth.user(get_session(conn)),
      do: redirect(conn, to: "/"),
      else: page(conn, 200, nil, "")
  end

  def create(conn, params) do
    address = address(conn)
    name = text(params["username"])

    with :ok <- LoginLimit.take(address),
         user when is_binary(user) <- Accounts.check(name, text(params["password"])) do
      LoginLimit.clear(address)
      conn |> OpenwallWeb.Auth.sign_in(user) |> redirect(to: "/")
    else
      :blocked -> page(conn, 429, "Too many wrong passwords. Try again in 15 minutes.", name)
      nil -> page(conn, 401, "That username and password do not match.", name)
    end
  end

  def delete(conn, _) do
    if id = get_session(conn, "live_socket_id"),
      do: OpenwallWeb.Endpoint.broadcast(id, "disconnect", %{})

    conn |> configure_session(drop: true) |> redirect(to: "/login")
  end

  defp page(conn, status, error, name) do
    conn
    |> put_status(status)
    |> put_resp_header("cache-control", "no-store")
    |> render(:login, error: error, name: name, page_title: "Sign in")
  end

  defp text(v) when is_binary(v), do: v
  defp text(_), do: ""

  # Cloudflare sets this header, and only the proxy can reach the socket. Without
  # it everybody counts as one address.
  defp address(conn) do
    with [value | _] <- get_req_header(conn, "cf-connecting-ip"),
         {:ok, ip} <- value |> String.to_charlist() |> :inet.parse_address() do
      # One house has a whole IPv6 range, so that counts as one address.
      if tuple_size(ip) == 8, do: ip |> Tuple.to_list() |> Enum.take(4), else: ip
    else
      _ -> :unknown
    end
  end
end

defmodule OpenwallWeb.ApiController do
  use Phoenix.Controller, formats: [:json]
  import Plug.Conn
  alias Openwall.Store

  @lists Map.new(Store.lists(), &{&1, [&1]}) |> Map.put("open", ~w(todo in_process))

  # In the history. Usernames are lower case, so nobody can be called this.
  @who "API"

  # The bin was 4 before there was a Declined, and stays it for whoever uses that.
  @levels Map.new(Enum.with_index(~w(todo in_process done bin declined), 1), fn {list, n} ->
            {to_string(n), list}
          end)
          |> Map.merge(Map.new(Store.lists(), &{&1, &1}))

  def health(conn, _), do: text(conn, if(Store.ok?(), do: "ok"))

  def index(conn, params) do
    case if(params["list"], do: @lists[params["list"]], else: Store.rows()) do
      nil -> problem(conn, 400, "list is one of: open, todo, in_process, done, declined, bin")
      lists -> json(conn, %{cards: lists |> Store.cards() |> sort(lists) |> Enum.map(&card/1)})
    end
  end

  def show(conn, %{"id" => id}) do
    if card = find(id), do: json(conn, card(card)), else: problem(conn, 404, "no such card")
  end

  @doc "To a list by its name or its number, at the top unless an index says otherwise."
  def move(conn, %{"id" => id} = params) do
    list = @levels[to_level(params["list"])]
    index = to_index(Map.get(params, "index", 0))

    cond do
      list == nil ->
        problem(
          conn,
          400,
          "list is one of: todo (1), in_process (2), done (3), bin (4), declined (5)"
        )

      index == nil ->
        problem(conn, 400, "index is a whole number, 0 is the top")

      card = find(id) ->
        case Store.move(card.id, list, index, @who) do
          :ok -> show(conn, %{"id" => id})
          {:error, _} -> problem(conn, 404, "no such card")
        end

      true ->
        problem(conn, 404, "no such card")
    end
  end

  @doc "Writes a response under a card, and gives the card back."
  def respond(conn, %{"id" => id} = params) do
    text = params["text"]

    cond do
      not is_binary(text) ->
        problem(conn, 400, "text is what the response says")

      card = find(id) ->
        case Store.add_response(card.id, text, @who) do
          :ok -> conn |> put_status(201) |> show(%{"id" => id})
          {:error, why} -> problem(conn, 400, why)
        end

      true ->
        problem(conn, 404, "no such card")
    end
  end

  defp to_level(n) when is_integer(n), do: to_string(n)
  defp to_level(text), do: text

  defp to_index(n) when is_integer(n) and n >= 0, do: n

  defp to_index(text) when is_binary(text) do
    case Integer.parse(text) do
      {n, ""} when n >= 0 -> n
      _ -> nil
    end
  end

  defp to_index(_), do: nil

  defp find(id) do
    case Integer.parse(id) do
      {n, ""} when n in 1..0xFFFFFFFF -> Store.card(n)
      _ -> nil
    end
  end

  def image(conn, %{"id" => id}) do
    if image = Store.image(id) do
      conn
      |> put_resp_content_type(image.type, nil)
      |> put_resp_header("content-disposition", "inline")
      |> put_resp_header("cache-control", "private, max-age=86400")
      |> send_resp(200, image.data)
    else
      problem(conn, 404, "no such picture")
    end
  end

  defp sort(cards, lists),
    do: Enum.sort_by(cards, fn c -> Enum.find_index(lists, &(&1 == c.list)) end)

  defp card(card) do
    %{
      card
      | images:
          Enum.map(
            card.images,
            &Map.put(&1, :url, OpenwallWeb.Endpoint.url() <> "/api/images/" <> &1.id)
          )
    }
  end

  defp problem(conn, status, text), do: conn |> put_status(status) |> json(%{error: text})
end

defmodule OpenwallWeb.ErrorHTML do
  def render(template, _), do: Phoenix.Controller.status_message_from_template(template)
end

defmodule OpenwallWeb.ErrorJSON do
  def render(template, _), do: %{error: Phoenix.Controller.status_message_from_template(template)}
end
