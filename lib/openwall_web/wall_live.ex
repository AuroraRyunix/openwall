defmodule OpenwallWeb.WallLive do
  use Phoenix.LiveView
  alias Openwall.Store

  @lists Store.lists()
  @rows Store.rows()
  @columns Enum.map(@rows, &{&1, Store.label(&1)})

  # How many lines of history at first, and how many more each time.
  @lines 100

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Store.subscribe()

    {:ok,
     socket
     |> assign(columns: @columns, card: nil, problem: nil, history: [], lines: 0)
     |> allow_upload(:pictures,
       accept: ~w(.png .jpg .jpeg .gif .webp),
       max_entries: 10,
       max_file_size: Store.max_image(),
       auto_upload: true,
       progress: &progress/3
     )
     |> load()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, problem: nil)

    case socket.assigns.live_action do
      :card ->
        case find(params["id"]) do
          nil ->
            {:noreply,
             socket |> assign(problem: "That card is no longer there.") |> push_patch(to: "/")}

          card ->
            {:noreply, assign(socket, card: card, page_title: card.title)}
        end

      :bin ->
        {:noreply, assign(socket, card: nil, page_title: "Bin")}

      :history ->
        {:noreply,
         socket |> assign(card: nil, page_title: "History", lines: @lines) |> load_history()}

      :wall ->
        {:noreply, assign(socket, card: nil, page_title: "Wall")}
    end
  end

  @impl true
  def handle_info(:changed, socket) do
    socket = socket |> load() |> load_history()

    case socket.assigns.card && Store.card(socket.assigns.card.id) do
      # Nothing open, or the other person just deleted it.
      nil when socket.assigns.card != nil -> {:noreply, push_patch(socket, to: "/")}
      card -> {:noreply, assign(socket, card: card)}
    end
  end

  @impl true
  def handle_event("add", %{"list" => list, "title" => title}, socket)
      when list in @rows do
    case Store.add_card(list, title, socket.assigns.user) do
      {:ok, id} -> {:noreply, push_patch(socket, to: "/card/#{id}")}
      {:error, text} -> {:noreply, assign(socket, problem: text)}
    end
  end

  def handle_event("move", %{"id" => id, "list" => list, "index" => index}, socket)
      when is_integer(id) and is_integer(index) and list in @lists,
      do: did(socket, Store.move(id, list, index, socket.assigns.user))

  def handle_event("send", %{"list" => list}, %{assigns: %{card: %{id: id}}} = socket)
      when list in @lists do
    socket = put(socket, Store.move(id, list, 0, socket.assigns.user))
    {:noreply, if(list == "bin", do: push_patch(socket, to: "/"), else: socket)}
  end

  def handle_event(
        "save",
        %{"title" => title, "text" => text},
        %{assigns: %{card: %{id: id}}} = socket
      ),
      do: did(socket, Store.update_card(id, title, text, socket.assigns.user))

  def handle_event("add-todo", %{"todo" => text}, %{assigns: %{card: %{id: id}}} = socket) do
    result = Store.add_todo(id, text, socket.assigns.user)
    socket = if result == :ok, do: push_event(socket, "clear", %{id: "new-todo"}), else: socket
    did(socket, result)
  end

  def handle_event("toggle", %{"id" => todo}, %{assigns: %{card: %{id: id}}} = socket),
    do: did(socket, Store.toggle_todo(id, number(todo), socket.assigns.user))

  def handle_event("drop-todo", %{"id" => todo}, %{assigns: %{card: %{id: id}}} = socket),
    do: did(socket, Store.delete_todo(id, number(todo), socket.assigns.user))

  def handle_event("drop-picture", %{"id" => picture}, %{assigns: %{card: %{id: id}}} = socket),
    do: did(socket, Store.delete_image(id, picture, socket.assigns.user))

  def handle_event("drop-response", %{"id" => response}, %{assigns: %{card: %{id: id}}} = socket),
    do: did(socket, Store.delete_response(id, number(response), socket.assigns.user))

  def handle_event("pictures", _params, socket) do
    uploads = socket.assigns.uploads.pictures

    refused =
      for entry <- uploads.entries,
          error <- upload_errors(uploads, entry),
          do: {entry.ref, reason(error, entry)}

    refused = refused ++ for(error <- upload_errors(uploads), do: {nil, reason(error, nil)})
    # Taken out again, or one wrong file would hold up the next good one.
    socket =
      Enum.reduce(refused, socket, fn {ref, _}, s ->
        if ref, do: cancel_upload(s, :pictures, ref), else: s
      end)

    {:noreply,
     assign(socket,
       problem: refused |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.join(" ") |> none()
     )}
  end

  def handle_event("restore", %{"id" => id}, socket),
    do: did(socket, Store.restore(number(id), socket.assigns.user))

  def handle_event("delete", %{"id" => id}, socket),
    do: did(socket, Store.delete(number(id), socket.assigns.user))

  def handle_event("empty", _, socket), do: did(socket, Store.empty_bin(socket.assigns.user))

  def handle_event("older", _, socket),
    do: {:noreply, socket |> update(:lines, &(&1 + @lines)) |> load_history()}

  def handle_event("close", _, socket), do: {:noreply, push_patch(socket, to: "/")}
  # A click on a card that has just been closed or deleted.
  def handle_event(_, _, socket), do: {:noreply, socket}

  defp progress(:pictures, entry, %{assigns: %{card: %{id: id}, user: user}} = socket) do
    if entry.done? do
      result =
        consume_uploaded_entry(socket, entry, fn %{path: path} ->
          {:ok, Store.add_image(id, entry.client_name, File.read!(path), user)}
        end)

      did(socket, result)
    else
      {:noreply, socket}
    end
  end

  defp progress(:pictures, _, socket), do: {:noreply, socket}

  defp did(socket, result), do: {:noreply, put(socket, result)}
  defp put(socket, {:error, text}), do: assign(socket, problem: text)
  defp put(socket, _), do: assign(socket, problem: nil)

  defp load(socket) do
    cards = Store.cards(@lists)
    assign(socket, cards: Enum.group_by(cards, & &1.list))
  end

  # One line more than is shown, to know whether there are older ones.
  defp load_history(%{assigns: %{live_action: :history, lines: lines}} = socket),
    do: assign(socket, history: Store.history(lines + 1))

  defp load_history(socket), do: socket

  defp find(id), do: with(n when n > 0 <- number(id), do: Store.card(n), else: (_ -> nil))

  defp number(text) when is_binary(text) and byte_size(text) < 16 do
    case Integer.parse(text) do
      {n, ""} -> n
      _ -> 0
    end
  end

  defp number(_), do: 0

  defp none(""), do: nil
  defp none(text), do: text

  defp reason(:too_large, entry), do: "#{entry.client_name} is larger than 8 MB."

  defp reason(:not_accepted, entry),
    do: "#{entry.client_name} is not a PNG, JPEG, GIF or WebP picture."

  defp reason(:too_many_files, _), do: "Ten pictures at a time at most."
  defp reason(_, _), do: "The upload did not work. Try again."

  # ---- what it looks like

  @impl true
  def render(assigns) do
    ~H"""
    <header class="top">
      <.link patch="/" class="name">Openwall</.link>
      <nav>
        <.link patch="/history" id="history" class={["tab", @live_action == :history && "here"]}>History</.link>
        <.link patch="/bin" class={["bin", @live_action == :bin && "here"]} data-list="bin" id="bin">
          Bin <span class="count">{length(@cards["bin"] || [])}</span>
        </.link>
        <span class="who">{@user}</span>
        <form method="post" action="/logout">
          <input type="hidden" name="_csrf_token" value={Plug.CSRFProtection.get_csrf_token()} />
          <button class="plain">Sign out</button>
        </form>
      </nav>
    </header>
    <p :if={@problem && !@card} class="error wide" role="alert">{@problem}</p>
    <.bin :if={@live_action == :bin} cards={@cards["bin"] || []} />
    <.history
      :if={@live_action == :history}
      lines={Enum.take(@history, @lines)}
      more={length(@history) > @lines}
    />
    <main :if={@live_action in [:wall, :card]} class="wall" id="wall" phx-hook="Wall">
      <section :for={{list, label} <- @columns} class="column" data-list={list} aria-label={label}>
        <h2>{label} <span class="count">{length(@cards[list] || [])}</span></h2>
        <div class="cards">
          <.link
            :for={card <- @cards[list] || []}
            id={"card-#{card.id}"}
            patch={"/card/#{card.id}"}
            class="card"
            draggable="true"
            data-card={card.id}
          >
            <img
              :if={card.images != []}
              src={"/images/#{hd(card.images).id}"}
              alt=""
              loading="lazy"
              draggable="false"
            />
            <span class="title">{card.title}</span>
            <span class="facts">
              <span :if={card.todos != []} class={Enum.all?(card.todos, & &1.done) && "all"}>
                {Enum.count(card.todos, & &1.done)}/{length(card.todos)} done
              </span>
              <span :if={length(card.images) > 1}>{length(card.images)} pictures</span>
              <span :if={card.responses != []}>
                {length(card.responses)} {if length(card.responses) == 1,
                  do: "response",
                  else: "responses"}
              </span>
              <span>{card.created_by}</span>
            </span>
          </.link>
        </div>
        <form id={"add-#{list}"} class="add" phx-submit="add">
          <input type="hidden" name="list" value={list} />
          <input
            name="title"
            placeholder="Add a card"
            aria-label={"Add a card to #{label}"}
            maxlength="200"
            autocomplete="off"
          />
          <button>Add</button>
        </form>
      </section>
    </main>
    <.open_card :if={@card} card={@card} columns={@columns} uploads={@uploads} problem={@problem} />
    """
  end

  defp bin(assigns) do
    ~H"""
    <main class="binned">
      <h1>Bin</h1>
      <p :if={@cards == []} class="quiet">The bin is empty. Drag a card onto Bin to throw it away.</p>
      <button
        :if={@cards != []}
        class="danger"
        phx-click="empty"
        data-confirm={"Delete all #{length(@cards)} cards in the bin, with their pictures? This cannot be undone."}
      >
        Empty the bin
      </button>
      <ul>
        <li :for={card <- @cards} id={"binned-#{card.id}"}>
          <span class="title">{card.title}</span>
          <button phx-click="restore" phx-value-id={card.id}>Put back</button>
          <button
            class="danger"
            phx-click="delete"
            phx-value-id={card.id}
            data-confirm={"Delete \"#{card.title}\" with its pictures? This cannot be undone."}
          >
            Delete
          </button>
        </li>
      </ul>
    </main>
    """
  end

  # "moved X from here to there", but "added a todo to X (the todo)".
  defp rest(%{verb: verb, rest: rest}) when verb in ~w(moved renamed deleted), do: rest
  defp rest(%{rest: rest}), do: "(#{rest})"

  defp history(assigns) do
    ~H"""
    <main class="binned">
      <h1>History</h1>
      <p :if={@lines == []} class="quiet">Nothing has happened yet.</p>
      <ol :if={@lines != []} class="lines">
        <li :for={line <- @lines} id={"line-#{line.id}"}>
          <time id={"at-#{line.id}"} datetime={line.at} phx-hook="When">{line.at}</time>
          <span>
            <strong>{line.who}</strong>
            {line.verb}
            <.link :if={line.there?} patch={"/card/#{line.card}"}>{line.title}</.link>
            <span :if={!line.there?} class="title">{line.title}</span>
            <span :if={line.rest != ""} class="quiet">{rest(line)}</span>
          </span>
        </li>
      </ol>
      <button :if={@more} phx-click="older">Show older</button>
    </main>
    """
  end

  defp open_card(assigns) do
    ~H"""
    <div class="over" id="over" phx-hook="Card" data-card-id={@card.id}>
      <div
        class="sheet"
        role="dialog"
        aria-modal="true"
        aria-label={@card.title}
        phx-drop-target={@uploads.pictures.ref}
      >
        <form id={"card-form-#{@card.id}"} phx-change="save" phx-submit="save">
          <div class="line">
            <input
              name="title"
              class="big"
              value={@card.title}
              aria-label="Title"
              maxlength="200"
              phx-debounce="500"
              autocomplete="off"
            />
            <button type="button" class="plain" phx-click="close">Close</button>
          </div>
          <p :if={@problem} class="error" role="alert">{@problem}</p>
          <label for={"text-#{@card.id}"}>Notes</label>
          <textarea id={"text-#{@card.id}"} name="text" rows="4" maxlength="20000" phx-debounce="500">{Phoenix.HTML.Form.normalize_value("textarea", @card.text)}</textarea>
        </form>

        <h3 :if={@card.responses != []}>Responses</h3>
        <ol :if={@card.responses != []} class="responses">
          <li :for={response <- @card.responses} id={"response-#{response.id}"}>
            <div class="line">
              <span>
                <strong>{response.created_by}</strong>
                <time
                  id={"responded-#{response.id}"}
                  class="quiet"
                  datetime={response.created_at}
                  phx-hook="When"
                >{response.created_at}</time>
              </span>
              <button
                class="plain"
                phx-click="drop-response"
                phx-value-id={response.id}
                data-confirm="Delete this response? This cannot be undone."
              >
                Delete
              </button>
            </div>
            <p phx-no-format>{response.text}</p>
          </li>
        </ol>

        <h3>Todos</h3>
        <ul class="todos">
          <li :for={todo <- @card.todos} id={"todo-#{todo.id}"}>
            <label>
              <input type="checkbox" checked={todo.done} phx-click="toggle" phx-value-id={todo.id} />
              <span class={todo.done && "ticked"}>{todo.text}</span>
            </label>
            <button
              class="plain"
              phx-click="drop-todo"
              phx-value-id={todo.id}
              aria-label={"Remove #{todo.text}"}
            >
              Remove
            </button>
          </li>
        </ul>
        <form id="todo-form" class="add" phx-submit="add-todo">
          <input
            id="new-todo"
            name="todo"
            placeholder="Add a todo"
            aria-label="Add a todo"
            maxlength="500"
            autocomplete="off"
          />
          <button>Add</button>
        </form>

        <h3>Pictures</h3>
        <div class="pictures">
          <figure :for={image <- @card.images} id={"picture-#{image.id}"}>
            <a href={"/images/#{image.id}"} target="_blank" rel="noopener"><img
              src={"/images/#{image.id}"}
              alt={image.name}
            /></a>
            <button
              class="plain"
              phx-click="drop-picture"
              phx-value-id={image.id}
              data-confirm="Delete this picture? This cannot be undone."
            >
              Delete
            </button>
          </figure>
        </div>
        <form id="picture-form" phx-change="pictures" phx-submit="pictures">
          <label class="pick">
            <.live_file_input upload={@uploads.pictures} />
            <span>Paste a screenshot, drop it here, or <u>choose a file</u> (8 MB at most)</span>
          </label>
          <progress :for={entry <- @uploads.pictures.entries} value={entry.progress} max="100">{entry.progress}%</progress>
        </form>

        <div class="line foot">
          <span class="quiet">Made by {@card.created_by}</span>
          <span class="moves">
            <button
              :for={{list, label} <- @columns}
              :if={list != @card.list}
              phx-click="send"
              phx-value-list={list}
            >
              Move to {label}
            </button>
            <button :if={@card.list != "bin"} class="danger" phx-click="send" phx-value-list="bin">Bin</button>
          </span>
        </div>
      </div>
    </div>
    """
  end
end
