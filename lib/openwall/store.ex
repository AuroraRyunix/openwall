defmodule Openwall.Store do
  @moduledoc """
  The cards, their todos and their screenshots, in one SQLite file, so a backup
  is one file. One process does all of it, one thing at a time. Every change is
  announced, and open pages load again.
  """
  use GenServer
  alias Exqlite.Sqlite3

  # The rows of the wall, in order, and the bin.
  @rows ~w(todo in_process done declined)
  @lists @rows ++ ["bin"]
  @max_cards 5000
  @max_todos 100
  @max_images 20
  @max_responses 200
  @max_response 10_000
  @max_history 10_000
  @labels %{
    "todo" => "To do",
    "in_process" => "In process",
    "done" => "Done",
    "declined" => "Declined",
    "bin" => "Bin"
  }
  # All screenshots together; the server's disk is shared with everything else.
  @max_total 1024 * 1024 * 1024

  # Which lists there are is checked in this module, so a new one needs no new table.
  @cards """
    id integer primary key autoincrement,
    list text not null,
    came_from text,
    position integer not null,
    title text not null,
    text text not null default '',
    created_by text not null,
    created_at text not null,
    updated_at text not null
  """

  @schema """
  create table if not exists cards (#{@cards});
  create table if not exists todos (
    id integer primary key autoincrement,
    card_id integer not null references cards(id) on delete cascade,
    text text not null,
    done integer not null default 0
  );
  create table if not exists images (
    id text primary key,
    card_id integer not null references cards(id) on delete cascade,
    name text not null,
    type text not null,
    size integer not null,
    created_by text not null,
    created_at text not null,
    data blob not null
  );
  create table if not exists responses (
    id integer primary key autoincrement,
    card_id integer not null references cards(id) on delete cascade,
    text text not null,
    created_by text not null,
    created_at text not null
  );
  create index if not exists responses_card on responses(card_id);
  create table if not exists history (
    id integer primary key autoincrement,
    at text not null,
    who text not null,
    card_id integer not null,
    verb text not null,
    rest text not null,
    title text not null
  );
  create index if not exists history_card on history(card_id);
  -- Cards from before there was a history start with who made them.
  insert into history (at, who, card_id, verb, rest, title)
    select created_at, created_by, id, 'made', '', title from cards
    where not exists (select 1 from history) order by id;
  create index if not exists todos_card on todos(card_id);
  create index if not exists images_card on images(card_id);
  """

  def lists, do: @lists
  @doc "The lists that are on the wall itself: all but the bin."
  def rows, do: @rows
  def label(list), do: @labels[list]
  def max_response, do: @max_response

  def start_link(path), do: GenServer.start_link(__MODULE__, path, name: __MODULE__)
  def subscribe, do: Phoenix.PubSub.subscribe(Openwall.PubSub, "wall")

  @doc "The cards of these lists, in order, each with its todos and what is known of its images."
  def cards(lists \\ @rows), do: call({:cards, lists})
  def card(id), do: call({:card, id})
  def image(id), do: call({:image, id})

  @doc "Who did what, newest first. `there?` says whether the card still exists."
  def history(limit), do: call({:history, limit})

  def ok?, do: match?([[1]], call(:ping))

  def add_card(list, title, by) when list in @lists,
    do: change({:add_card, list, clean(title, 200), by})

  def update_card(id, title, text, by),
    do: change({:update_card, id, clean(title, 200), limit(text, 20_000), by})

  @doc "To place `index` (0 is the top) of a list."
  def move(id, list, index, by) when list in @lists and is_integer(index),
    do: change({:move, id, list, index, by})

  @doc "Out of the bin, to the list it came from."
  def restore(id, by), do: change({:restore, id, by})
  @doc "For good, and only what is in the bin."
  def delete(id, by), do: change({:delete, id, by})
  def empty_bin(by), do: change({:empty_bin, by})

  def add_todo(card, text, by), do: change({:add_todo, card, clean(text, 500), by})
  def toggle_todo(card, id, by), do: change({:toggle_todo, card, id, by})
  def delete_todo(card, id, by), do: change({:delete_todo, card, id, by})

  def add_image(card, name, data, by), do: change({:add_image, card, clean(name, 120), data, by})
  def delete_image(card, id, by), do: change({:delete_image, card, id, by})

  def add_response(card, text, by), do: change({:add_response, card, String.trim(text), by})
  def delete_response(card, id, by), do: change({:delete_response, card, id, by})

  defp call(what), do: GenServer.call(__MODULE__, what, 30_000)

  defp change(what) do
    result = call({:change, what})

    unless match?({:error, _}, result),
      do: Phoenix.PubSub.broadcast(Openwall.PubSub, "wall", :changed)

    result
  end

  defp clean(text, max), do: text |> String.replace(~r/\s+/u, " ") |> String.trim() |> limit(max)
  defp limit(text, max), do: String.slice(text, 0, max)

  # ---- the process

  @impl true
  def init(path) do
    if path != ":memory:", do: File.mkdir_p!(Path.dirname(path))
    {:ok, db} = Sqlite3.open(path)

    for pragma <- [
          "journal_mode = wal",
          "foreign_keys = on",
          "busy_timeout = 5000",
          "secure_delete = on"
        ],
        do: :ok = Sqlite3.execute(db, "pragma #{pragma}")

    :ok = Sqlite3.execute(db, @schema)
    free_the_lists(db)
    {:ok, db}
  end

  # The first walls had the four lists of then written into the table, and SQLite
  # can only change that by making the table again. All of it happens or nothing.
  defp free_the_lists(db) do
    if count(db, "select count(*) from sqlite_master where name = 'cards' and sql like '%check%'") ==
         1 do
      # Or dropping the old table takes the todos and pictures along.
      :ok = Sqlite3.execute(db, "pragma foreign_keys = off")

      :ok =
        Sqlite3.execute(db, """
        begin immediate;
        create table new_cards (#{@cards});
        insert into new_cards select id, list, came_from, position, title, text, created_by, created_at, updated_at from cards;
        -- The number of a deleted card is never given out again: the history still names it.
        delete from sqlite_sequence where name = 'new_cards';
        insert into sqlite_sequence (name, seq) select 'new_cards', seq from sqlite_sequence where name = 'cards';
        drop table cards;
        alter table new_cards rename to cards;
        """)

      [] = q(db, "pragma foreign_key_check")
      :ok = Sqlite3.execute(db, "commit")
      :ok = Sqlite3.execute(db, "pragma foreign_keys = on")
    end
  end

  @impl true
  def handle_call({:change, what}, _from, db) do
    :ok = Sqlite3.execute(db, "begin immediate")

    result =
      try do
        run(what, db)
      rescue
        e ->
          Sqlite3.execute(db, "rollback")
          reraise e, __STACKTRACE__
      end

    :ok = Sqlite3.execute(db, if(match?({:error, _}, result), do: "rollback", else: "commit"))
    {:reply, result, db}
  end

  def handle_call(:ping, _from, db), do: {:reply, q(db, "select 1"), db}

  def handle_call({:history, limit}, _from, db) do
    rows =
      q(
        db,
        "select h.id, h.at, h.who, h.card_id, h.verb, h.rest, h.title, c.id is not null from history h left join cards c on c.id = h.card_id order by h.id desc limit ?",
        [limit]
      )

    lines =
      for [id, at, who, card, verb, rest, title, there] <- rows,
          do: %{
            id: id,
            at: at,
            who: who,
            card: card,
            verb: verb,
            rest: rest,
            title: title,
            there?: there == 1
          }

    {:reply, lines, db}
  end

  def handle_call({:cards, lists}, _from, db) do
    marks = Enum.map_join(lists, ",", fn _ -> "?" end)
    {:reply, load(db, "where list in (#{marks})", lists), db}
  end

  def handle_call({:card, id}, _from, db),
    do: {:reply, List.first(load(db, "where id = ?", [id])), db}

  def handle_call({:image, id}, _from, db) do
    image =
      case q(db, "select name, type, data from images where id = ?", [id]) do
        [[name, type, data]] -> %{name: name, type: type, data: data}
        [] -> nil
      end

    {:reply, image, db}
  end

  defp load(db, where, args) do
    cards =
      q(
        db,
        "select id, list, title, text, created_by, created_at, updated_at from cards #{where} order by position, id",
        args
      )

    ids = Enum.map_join(cards, ",", &to_string(hd(&1)))

    todos =
      db
      |> q("select card_id, id, text, done from todos where card_id in (#{ids}) order by id")
      |> Enum.group_by(&hd/1, fn [_, id, text, done] -> %{id: id, text: text, done: done == 1} end)

    images =
      db
      |> q(
        "select card_id, id, name, type, size from images where card_id in (#{ids}) order by created_at, rowid"
      )
      |> Enum.group_by(&hd/1, fn [_, id, name, type, size] ->
        %{id: id, name: name, type: type, size: size}
      end)

    responses =
      db
      |> q(
        "select card_id, id, text, created_by, created_at from responses where card_id in (#{ids}) order by id"
      )
      |> Enum.group_by(&hd/1, fn [_, id, text, by, at] ->
        %{id: id, text: text, created_by: by, created_at: at}
      end)

    for [id, list, title, text, by, created, updated] <- cards do
      %{
        id: id,
        list: list,
        title: title,
        text: text,
        created_by: by,
        created_at: created,
        updated_at: updated,
        todos: Map.get(todos, id, []),
        images: Map.get(images, id, []),
        responses: Map.get(responses, id, [])
      }
    end
  end

  # ---- the changes

  defp run({:add_card, _, "", _}, _), do: {:error, "A card needs a title."}

  defp run({:add_card, list, title, by}, db) do
    if count(db, "select count(*) from cards") >= @max_cards do
      {:error, "The wall is full. Empty the bin first."}
    else
      last = count(db, "select coalesce(max(position), -1) from cards where list = ?", [list])

      [[id]] =
        q(
          db,
          "insert into cards (list, position, title, created_by, created_at, updated_at) values (?, ?, ?, ?, ?, ?) returning id",
          [list, last + 1, title, by, now(), now()]
        )

      note(db, by, id, "made", "", title)
      {:ok, id}
    end
  end

  defp run({:update_card, _, "", _, _}, _), do: {:error, "A card needs a title."}

  defp run({:update_card, id, title, text, by}, db) do
    with_card(db, id, fn card ->
      if title != card.title, do: note(db, by, id, "renamed", ~s(from "#{card.title}"), title)
      if text != card.text, do: note(db, by, id, "changed the notes of", "", title)
      q(db, "update cards set title = ?, text = ? where id = ?", [title, text, id])
    end)
  end

  defp run({:move, id, list, index, by}, db) do
    with_card(db, id, fn %{list: from} = card ->
      others =
        db
        |> q("select id from cards where list = ? and id != ? order by position, id", [list, id])
        |> List.flatten()

      others
      |> List.insert_at(index |> max(0) |> min(length(others)), id)
      |> Enum.with_index(fn card, place ->
        q(db, "update cards set position = ? where id = ?", [place, card])
      end)

      came_from = if list == "bin" and from != "bin", do: from

      # Up or down in the same list is not worth a line in the history.
      if from != list do
        note(db, by, id, "moved", "from #{@labels[from]} to #{@labels[list]}", card.title)
        q(db, "update cards set list = ?, came_from = ? where id = ?", [list, came_from, id])
      end
    end)
  end

  defp run({:restore, id, by}, db) do
    case q(db, "select coalesce(came_from, 'todo') from cards where id = ? and list = 'bin'", [id]) do
      [[list]] -> run({:move, id, list, 0, by}, db)
      [] -> gone()
    end
  end

  defp run({:delete, id, by}, db) do
    case q(db, "delete from cards where id = ? and list = 'bin' returning title", [id]) do
      [[title]] ->
        note(db, by, id, "deleted", "for good", title)
        :ok

      [] ->
        gone()
    end
  end

  defp run({:empty_bin, by}, db) do
    for [id] <- q(db, "select id from cards where list = 'bin' order by position, id"),
        do: run({:delete, id, by}, db)

    :ok
  end

  defp run({:add_todo, _, "", _}, _), do: {:error, "Type what has to be done first."}

  defp run({:add_todo, id, text, by}, db) do
    if count(db, "select count(*) from todos where card_id = ?", [id]) >= @max_todos,
      do: {:error, "A card holds #{@max_todos} todos at most."},
      else:
        with_card(db, id, fn card ->
          q(db, "insert into todos (card_id, text) values (?, ?)", [id, text])
          note(db, by, id, "added a todo to", text, card.title)
        end)
  end

  defp run({:toggle_todo, id, todo, by}, db) do
    with_card(db, id, fn card ->
      sql = "update todos set done = 1 - done where id = ? and card_id = ? returning text, done"

      for [text, done] <- q(db, sql, [todo, id]) do
        verb = if done == 1, do: "ticked a todo on", else: "unticked a todo on"
        note(db, by, id, verb, text, card.title)
      end
    end)
  end

  defp run({:delete_todo, id, todo, by}, db) do
    with_card(db, id, fn card ->
      for [text] <-
            q(db, "delete from todos where id = ? and card_id = ? returning text", [todo, id]),
          do: note(db, by, id, "removed a todo from", text, card.title)
    end)
  end

  defp run({:add_image, card, name, data, by}, db) do
    type = Openwall.Image.type(data)

    cond do
      type == nil ->
        {:error, "That is not a PNG, JPEG, GIF or WebP picture."}

      byte_size(data) > max_image() ->
        {:error, "A picture can be 8 MB at most."}

      count(db, "select count(*) from images where card_id = ?", [card]) >= @max_images ->
        {:error, "A card holds #{@max_images} pictures at most."}

      count(db, "select coalesce(sum(size), 0) from images") + byte_size(data) > @max_total ->
        {:error, "The wall has no room for more pictures. Empty the bin first."}

      true ->
        id = 16 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

        with_card(db, card, fn %{title: title} ->
          q(
            db,
            "insert into images (id, card_id, name, type, size, created_by, created_at, data) values (?, ?, ?, ?, ?, ?, ?, ?)",
            [id, card, name, type, byte_size(data), by, now(), {:blob, data}]
          )

          note(db, by, card, "added a picture to", name, title)
        end)
    end
  end

  defp run({:delete_image, id, image, by}, db) do
    with_card(db, id, fn card ->
      for [name] <-
            q(db, "delete from images where id = ? and card_id = ? returning name", [image, id]),
          do: note(db, by, id, "deleted a picture from", name, card.title)
    end)
  end

  defp run({:add_response, _, "", _}, _), do: {:error, "A response needs a text."}

  defp run({:add_response, id, text, by}, db) do
    cond do
      # Refused, not cut off: whoever sent it would not know.
      String.length(text) > @max_response ->
        {:error, "A response can be #{@max_response} characters at most."}

      count(db, "select count(*) from responses where card_id = ?", [id]) >= @max_responses ->
        {:error, "A card holds #{@max_responses} responses at most."}

      true ->
        with_card(db, id, fn card ->
          q(
            db,
            "insert into responses (card_id, text, created_by, created_at) values (?, ?, ?, ?)",
            [id, text, by, now()]
          )

          note(db, by, id, "responded to", short(text), card.title)
        end)
    end
  end

  defp run({:delete_response, id, response, by}, db) do
    with_card(db, id, fn card ->
      sql = "delete from responses where id = ? and card_id = ? returning text"

      for [text] <- q(db, sql, [response, id]),
          do: note(db, by, id, "deleted a response on", short(text), card.title)
    end)
  end

  defp short(text) do
    line = clean(text, 101)
    if String.length(line) > 100, do: limit(line, 99) <> "…", else: line
  end

  # One line of history, in the same transaction as the change itself.
  defp note(db, by, card, verb, rest, title) do
    # Typing saves every half second. The same person still at the same thing
    # within ten minutes stays one line, with the first old title.
    recent =
      if verb in ["renamed", "changed the notes of"] do
        since = DateTime.utc_now() |> DateTime.add(-600) |> DateTime.to_iso8601()

        q(
          db,
          "select id from (select id, who, verb, at from history where card_id = ? order by id desc limit 1) where who = ? and verb = ? and at > ?",
          [card, by, verb, since]
        )
      else
        []
      end

    case recent do
      [[id]] ->
        q(db, "update history set at = ?, title = ? where id = ?", [now(), title, id])

      [] ->
        q(
          db,
          "insert into history (at, who, card_id, verb, rest, title) values (?, ?, ?, ?, ?, ?)",
          [now(), by, card, verb, rest, title]
        )

        q(db, "delete from history where id <= (select max(id) from history) - #{@max_history}")
    end
  end

  def max_image, do: 8 * 1024 * 1024

  defp with_card(db, id, fun) do
    case q(db, "select list, title, text from cards where id = ?", [id]) do
      [[list, title, text]] ->
        fun.(%{list: list, title: title, text: text})
        q(db, "update cards set updated_at = ? where id = ?", [now(), id])
        :ok

      [] ->
        gone()
    end
  end

  defp gone, do: {:error, "That card is no longer there."}
  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
  defp count(db, sql, args \\ []), do: db |> q(sql, args) |> hd() |> hd()

  defp q(db, sql, args \\ []) do
    {:ok, statement} = Sqlite3.prepare(db, sql)

    try do
      :ok = Sqlite3.bind(statement, args)
      {:ok, rows} = Sqlite3.fetch_all(db, statement)
      rows
    after
      Sqlite3.release(db, statement)
    end
  end
end
