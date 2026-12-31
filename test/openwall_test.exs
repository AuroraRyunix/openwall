defmodule OpenwallTest do
  use ExUnit.Case, async: false
  import Plug.Conn
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  alias Openwall.Store

  @endpoint OpenwallWeb.Endpoint
  @png <<0x89, "PNG\r\n", 0x1A, "\n", "pretend">>

  setup do
    for card <- Store.cards(Store.lists()), do: Store.move(card.id, "bin", 0, "alice")
    Store.empty_bin("alice")
    :sys.replace_state(Openwall.LoginLimit, fn _ -> %{} end)
    :ok
  end

  defp card(title \\ "Card", list \\ "todo") do
    {:ok, id} = Store.add_card(list, title, "alice")
    id
  end

  defp titles(list), do: [list] |> Store.cards() |> Enum.map(& &1.title)

  defp log_in(name \\ "alice", password \\ "right one", ip \\ "203.0.113.1") do
    page = build_conn() |> get("/login")
    [_, token] = Regex.run(~r/name="_csrf_token" value="([^"]+)"/, html_response(page, 200))

    page
    |> recycle()
    |> put_req_header("cf-connecting-ip", ip)
    |> post("/login", %{"_csrf_token" => token, "username" => name, "password" => password})
  end

  defp signed_in, do: recycle(log_in())

  defp api(path, key \\ "the key"),
    do: build_conn() |> put_req_header("authorization", "Bearer " <> key) |> get(path)

  describe "signing in" do
    test "the right password opens the wall, a wrong one or an unknown name does not" do
      assert redirected_to(log_in()) == "/"
      assert redirected_to(log_in(" Bob ", "other one")) == "/"
      assert html_response(log_in("alice", "other one"), 401) =~ "do not match"
      assert html_response(log_in("nobody", "nobody"), 401) =~ "do not match"
      assert html_response(log_in("nobody", ""), 401) =~ "do not match"
    end

    test "nothing opens without it" do
      id = card()
      :ok = Store.add_image(id, "a.png", @png, "alice")
      [%{id: image}] = Store.card(id).images

      for path <- ["/", "/bin", "/card/#{id}", "/images/#{image}"],
          do: assert(redirected_to(get(build_conn(), path)) == "/login")

      # The key is for the API, the session for the pages.
      assert redirected_to(api("/images/#{image}")) == "/login"
      assert json_response(get(signed_in(), "/api/cards"), 401)
    end

    test "ten wrong passwords and that address waits, another does not" do
      for _ <- 1..10, do: log_in("alice", "wrong")
      assert html_response(log_in(), 429) =~ "15 minutes"
      assert redirected_to(log_in("alice", "right one", "203.0.113.2")) == "/"
    end

    test "a form without its token is refused" do
      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        build_conn()
        |> get("/login")
        |> recycle()
        |> put_private(:plug_skip_csrf_protection, false)
        |> post("/login", %{"username" => "alice", "password" => "right one"})
      end
    end

    test "a new password, or thirty days, ends the session" do
      print = Openwall.Accounts.fingerprint("alice")
      session = %{"user" => "alice", "since" => System.os_time(:second), "password" => print}
      assert OpenwallWeb.Auth.user(session) == "alice"
      refute OpenwallWeb.Auth.user(%{session | "password" => "old"})
      refute OpenwallWeb.Auth.user(%{session | "since" => session["since"] - 31 * 24 * 3600})
      refute OpenwallWeb.Auth.user(%{session | "user" => "gone", "password" => nil})
    end

    test "signing out closes the page that is open" do
      conn = signed_in()
      page = get(conn, "/")
      [_, token] = Regex.run(~r/action="\/logout".*?value="([^"]+)"/s, html_response(page, 200))
      OpenwallWeb.Endpoint.subscribe(get_session(page, "live_socket_id"))
      out = page |> recycle() |> post("/logout", %{"_csrf_token" => token})
      assert redirected_to(out) == "/login"
      assert_receive %{event: "disconnect"}
      assert redirected_to(get(recycle(out), "/")) == "/login"
    end
  end

  describe "the wall" do
    test "a new card opens at once, and the other person sees it" do
      {:ok, mine, _} = live(signed_in(), "/")
      {:ok, theirs, _} = live(recycle(log_in("bob", "other one")), "/")

      mine |> form("#add-todo", %{title: "Fix the thing"}) |> render_submit()
      [%{id: id}] = Store.cards(["todo"])
      assert_patch(mine, "/card/#{id}")
      assert render(theirs) =~ "Fix the thing"

      assert mine |> form("#add-todo", %{title: "  "}) |> render_submit() =~ "needs a title"
    end

    test "dragging puts a card where it was dropped" do
      [a, _b, _c] = for t <- ~w(a b c), do: card(t)
      d = card("d", "in_process")
      {:ok, view, _} = live(signed_in(), "/")
      drag = &render_hook(view, "move", %{"id" => &1, "list" => &2, "index" => &3})

      drag.(a, "todo", 1)
      assert titles("todo") == ~w(b a c)
      drag.(a, "in_process", 0)
      assert {titles("todo"), titles("in_process")} == {~w(b c), ~w(a d)}
      drag.(d, "done", 99)
      assert titles("done") == ~w(d)
      # Not a list, not a card, not a number.
      drag.(d, "elsewhere", 0)
      drag.(999_999, "done", 0)
      drag.("x", "done", 0)
      assert titles("done") == ~w(d)
      assert has_element?(view, "section[data-list=done] #card-#{d}")
    end

    test "todos are added, ticked and removed" do
      id = card()
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      view |> form("#todo-form", %{todo: "<b>first</b>"}) |> render_submit()
      assert render(view) =~ "&lt;b&gt;first&lt;/b&gt;"
      [%{id: todo, done: false}] = Store.card(id).todos
      view |> element("#todo-#{todo} input") |> render_click()
      assert [%{done: true}] = Store.card(id).todos
      assert has_element?(view, "#card-#{id} .all", "1/1 done")
      view |> element("#todo-#{todo} button") |> render_click()
      assert Store.card(id).todos == []
    end

    test "title and notes are saved while typing" do
      id = card()
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      view |> form("#card-form-#{id}", %{title: "New", text: "line\nline"}) |> render_change()
      assert %{title: "New", text: "line\nline"} = Store.card(id)

      assert view |> form("#card-form-#{id}", %{title: "", text: ""}) |> render_change() =~
               "needs a title"

      assert %{title: "New", text: "line\nline"} = Store.card(id)
    end

    test "the bin keeps a card until it is emptied, and gives it back to its own list" do
      id = card("Oops", "done")
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      view |> element(".moves .danger") |> render_click()
      assert_patch(view, "/")
      assert titles("bin") == ["Oops"]

      {:ok, bin, _} = live(signed_in(), "/bin")
      bin |> element("#binned-#{id} button", "Put back") |> render_click()
      assert titles("done") == ["Oops"]
      # Only what is in the bin can be deleted.
      assert {:error, _} = Store.delete(id, "alice")
      render_hook(bin, "delete", %{"id" => "#{id}"})
      assert titles("done") == ["Oops"]

      Store.move(id, "bin", 0, "alice")
      bin |> element("button", "Empty the bin") |> render_click()
      assert Store.cards(Store.lists()) == []
    end

    test "a card the other person deletes closes" do
      id = card()
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      Store.move(id, "bin", 0, "alice")
      Store.empty_bin("alice")
      assert_patch(view, "/")
      assert {:error, {:live_redirect, %{to: "/"}}} = live(signed_in(), "/card/#{id}")
    end
  end

  describe "the history" do
    defp lines(id),
      do: for(l <- Store.history(1000), l.card == id, do: {l.who, l.verb, l.rest, l.title})

    test "says who did what, a person or the API, and outlives the card" do
      id = card("Menu")
      {:ok, view, _} = live(recycle(log_in("bob", "other one")), "/card/#{id}")
      view |> form("#todo-form", %{todo: "Test it"}) |> render_submit()
      [%{id: todo}] = Store.card(id).todos
      view |> element("#todo-#{todo} input") |> render_click()
      render_hook(view, "move", %{"id" => id, "list" => "todo", "index" => 0})
      render_hook(view, "move", %{"id" => id, "list" => "in_process", "index" => 0})

      build_conn()
      |> put_req_header("x-api-key", "the key")
      |> post("/api/cards/#{id}/move", %{"list" => "4"})

      assert lines(id) == [
               {"API", "moved", "from In process to Bin", "Menu"},
               {"bob", "moved", "from To do to In process", "Menu"},
               {"bob", "ticked a todo on", "Test it", "Menu"},
               {"bob", "added a todo to", "Test it", "Menu"},
               {"alice", "made", "", "Menu"}
             ]

      {:ok, page, html} = live(signed_in(), "/history")
      assert html =~ "from In process to Bin"
      assert has_element?(page, ".lines a[href='/card/#{id}']")
      Store.empty_bin("alice")
      # The open page follows, and no longer links to the card.
      assert [{"alice", "deleted", "for good", "Menu"} | _] = lines(id)
      assert render(page) =~ "for good"
      refute has_element?(page, ".lines a[href='/card/#{id}']")
    end

    test "typing is one line, and what did not work is none" do
      id = card("One")
      for title <- ["On", "Only", "Only two"], do: Store.update_card(id, title, "", "alice")

      assert [{"alice", "renamed", ~s(from "One"), "Only two"}, {"alice", "made", "", "One"}] =
               lines(id)

      Store.update_card(id, "Only two", "", "alice")
      Store.toggle_todo(id, 999_999, "alice")
      assert {:error, _} = Store.add_todo(id, " ", "alice")
      assert {:error, _} = Store.add_image(id, "a.png", "no picture", "alice")
      assert length(lines(id)) == 2
      # Someone else's change is a line of its own.
      Store.update_card(id, "Three", "", "bob")
      assert [{"bob", "renamed", ~s(from "Only two"), "Three"} | _] = lines(id)
    end

    test "older lines come when asked for, and it needs a login" do
      for n <- 1..101, do: card("c#{n}")
      {:ok, view, _} = live(signed_in(), "/history")
      count = fn -> view |> render() |> String.split("<time") |> length() |> Kernel.-(1) end
      assert count.() == 100
      view |> element("button", "Show older") |> render_click()
      assert count.() > 100
      assert redirected_to(get(build_conn(), "/history")) == "/login"
    end
  end

  describe "pictures" do
    defp upload(view, name, data) do
      view
      |> file_input("#picture-form", :pictures, [%{name: name, content: data, type: "image/png"}])
      |> render_upload(name)
    end

    test "one is stored and shown, and goes with its card" do
      id = card()
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      upload(view, "shot.png", @png)
      assert [%{id: image, name: "shot.png", type: "image/png"}] = Store.card(id).images
      assert has_element?(view, "#picture-#{image}")

      shown = get(signed_in(), "/images/#{image}")
      assert response(shown, 200) == @png
      assert get_resp_header(shown, "content-type") == ["image/png"]
      assert get_resp_header(shown, "x-content-type-options") == ["nosniff"]

      Store.move(id, "bin", 0, "alice")
      assert Store.image(image)
      Store.empty_bin("alice")
      refute Store.image(image)
    end

    test "a page dressed up as a picture is refused" do
      id = card()
      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      upload(view, "evil.png", "<html><script>alert(1)</script>")
      assert render(view) =~ "not a PNG"
      assert Store.card(id).images == []
      # And the next good one is not held up by it.
      upload(view, "good.png", @png)
      assert [%{name: "good.png"}] = Store.card(id).images
    end

    test "8 MB fits, one byte more does not" do
      id = card()
      full = @png <> :binary.copy("x", Store.max_image() - byte_size(@png))
      assert :ok = Store.add_image(id, "a.png", full, "alice")

      assert {:error, "A picture can be 8 MB at most."} =
               Store.add_image(id, "a.png", full <> "x", "alice")

      {:ok, view, _} = live(signed_in(), "/card/#{id}")
      file = %{name: "big.png", content: full <> "x", type: "image/png"}
      input = file_input(view, "#picture-form", :pictures, [file])
      assert {:error, [[_, :too_large]]} = render_upload(input, "big.png")
      assert length(Store.card(id).images) == 1
    end
  end

  describe "the API" do
    test "needs the key, and has nothing that edits or deletes" do
      assert json_response(get(build_conn(), "/api/cards"), 401)
      assert json_response(api("/api/cards", "wrong"), 401)
      assert json_response(get(build_conn(), "/api/cards?key=the%20key"), 401)

      assert build_conn()
             |> put_req_header("x-api-key", "the key")
             |> get("/api/cards")
             |> json_response(200)

      for method <- [:post, :put, :patch, :delete] do
        conn = build_conn() |> put_req_header("authorization", "Bearer the key")

        assert dispatch(conn, @endpoint, method, "/api/cards/1", %{}).status == 404
      end
    end

    defp move(id, body, key \\ "the key") do
      build_conn()
      |> put_req_header("authorization", "Bearer " <> key)
      |> put_req_header("content-type", "application/json")
      |> post("/api/cards/#{id}/move", Jason.encode!(body))
    end

    test "moves a card between the four, by name or by number" do
      a = card("a")
      card("b", "done")
      {:ok, view, _} = live(signed_in(), "/")

      assert %{"list" => "in_process", "title" => "a"} =
               json_response(move(a, %{list: "in_process"}), 200)

      # The open wall follows.
      assert has_element?(view, "section[data-list=in_process] #card-#{a}")
      assert %{"list" => "done"} = json_response(move(a, %{list: 3}), 200)
      assert titles("done") == ~w(a b)
      assert json_response(move(a, %{list: "3", index: 1}), 200)
      assert titles("done") == ~w(b a)
      assert %{"list" => "bin"} = json_response(move(a, %{list: 4}), 200)
      # The bin still knows where it came from, and it can come out again.
      assert :ok = Store.restore(a, "alice")
      assert titles("done") == ~w(a b)
      move(a, %{list: "bin"})
      assert %{"list" => "todo"} = json_response(move(a, %{list: 1}), 200)

      form =
        build_conn()
        |> put_req_header("x-api-key", "the key")
        |> post("/api/cards/#{a}/move", %{"list" => "2"})

      assert json_response(form, 200)["list"] == "in_process"
    end

    test "a move that makes no sense moves nothing" do
      a = card("a")
      assert json_response(move(a, %{list: "done"}, "wrong"), 401)
      # A signed-in browser is not a key.
      assert json_response(post(signed_in(), "/api/cards/#{a}/move", %{"list" => "done"}), 401)

      for bad <-
            [
              %{},
              %{list: "nope"},
              %{list: 6},
              %{list: 0},
              %{list: ["done"]},
              %{list: %{a: 1}},
              %{list: nil}
            ] ++
              for(i <- [-1, "x", 1.5, nil], do: %{list: "done", index: i}),
          do: assert(json_response(move(a, bad), 400))

      for id <- ["999999", "x", "-1"], do: assert(json_response(move(id, %{list: "done"}), 404))
      assert titles("todo") == ~w(a)
    end

    defp respond(id, body) do
      build_conn()
      |> put_req_header("x-api-key", "the key")
      |> put_req_header("content-type", "application/json")
      |> post("/api/cards/#{id}/responses", Jason.encode!(body))
    end

    test "responds to a card, and a person can delete that again" do
      a = card("a")
      {:ok, wall, _} = live(signed_in(), "/")
      {:ok, open, _} = live(signed_in(), "/card/#{a}")

      assert %{"responses" => [%{"id" => id, "text" => "One\n<b>two</b>", "created_by" => "API"}]} =
               json_response(respond(a, %{text: " One\n<b>two</b> \n"}), 201)

      # Both open pages follow, and it is text, not a page.
      assert has_element?(wall, "#card-#{a}", "1 response")
      assert render(open) =~ "One\n&lt;b&gt;two&lt;/b&gt;"
      assert [{"API", "responded to", "One <b>two</b>", "a"} | _] = lines(a)
      assert [%{"responses" => [_]}] = json_response(api("/api/cards"), 200)["cards"]

      # Not through another card.
      Store.delete_response(card("b"), id, "alice")
      assert [_] = Store.card(a).responses
      open |> element("#response-#{id} button") |> render_click()
      assert Store.card(a).responses == []
      assert [{"alice", "deleted a response on", _, "a"} | _] = lines(a)
    end

    test "a response that makes no sense is refused" do
      a = card("a")

      for body <- [
            %{},
            %{text: " "},
            %{text: 1},
            %{text: ["x"]},
            %{text: String.duplicate("a", 10_001)}
          ],
          do: assert(json_response(respond(a, body), 400)["error"])

      assert json_response(respond(999_999, %{text: "x"}), 404)
      assert json_response(post(build_conn(), "/api/cards/#{a}/responses", %{"text" => "x"}), 401)
      assert json_response(post(signed_in(), "/api/cards/#{a}/responses", %{"text" => "x"}), 401)
      assert Store.card(a).responses == []
      # The longest there can be, also when every letter takes four bytes.
      assert json_response(respond(a, %{text: String.duplicate("😀", 10_000)}), 201)
    end

    test "declined is a row of its own, and the bin is still 4" do
      a = card("a")
      {:ok, view, _} = live(signed_in(), "/")
      assert %{"list" => "declined"} = json_response(move(a, %{list: 5}), 200)
      assert has_element?(view, "section[data-list=declined] #card-#{a}")
      assert [%{"id" => ^a}] = json_response(api("/api/cards?list=declined"), 200)["cards"]
      assert [%{"id" => ^a}] = json_response(api("/api/cards"), 200)["cards"]
      assert json_response(api("/api/cards?list=open"), 200)["cards"] == []
      assert %{"list" => "bin"} = json_response(move(a, %{list: 4}), 200)
      assert :ok = Store.restore(a, "alice")
      assert titles("declined") == ["a"]
      view |> form("#add-declined", %{title: "New"}) |> render_submit()
      assert titles("declined") == ["a", "New"]
    end

    test "gives the lists, their todos and their pictures" do
      a = card("a")
      card("b", "in_process")
      card("c", "done")
      Store.move(card("d"), "bin", 0, "alice")
      Store.add_todo(a, "step", "alice")
      Store.add_image(a, "s.png", @png, "bob")

      names = fn path ->
        path |> api() |> json_response(200) |> Map.get("cards") |> Enum.map(& &1["title"])
      end

      assert names.("/api/cards") == ~w(a b c)
      assert names.("/api/cards?list=open") == ~w(a b)
      assert names.("/api/cards?list=todo") == ~w(a)
      assert names.("/api/cards?list=in_process") == ~w(b)
      assert names.("/api/cards?list=done") == ~w(c)
      assert names.("/api/cards?list=bin") == ~w(d)
      assert json_response(api("/api/cards?list=nope"), 400)

      one = json_response(api("/api/cards/#{a}"), 200)

      assert %{
               "list" => "todo",
               "created_by" => "alice",
               "todos" => [%{"text" => "step", "done" => false}]
             } = one

      assert [%{"url" => url, "size" => size}] = one["images"]
      assert size == byte_size(@png)
      assert response(api(URI.parse(url).path), 200) == @png

      for bad <- ["999999", "x", "-1", "99999999999999999999"],
          do: assert(json_response(api("/api/cards/#{bad}"), 404))

      assert json_response(api("/api/images/nope"), 404)
    end
  end

  test "the splash is on every page that opens, but not over a wrong password" do
    assert build_conn() |> get("/login") |> html_response(200) =~ ~s(id="splash")
    assert signed_in() |> get("/") |> html_response(200) =~ ~s(id="splash")
    refute "alice" |> log_in("wrong") |> html_response(401) =~ ~s(id="splash")
  end

  test "a wall from before Declined keeps everything" do
    path = Path.join(System.tmp_dir!(), "openwall-#{System.unique_integer([:positive])}.db")
    on_exit(fn -> for end_ <- ["", "-wal", "-shm"], do: File.rm(path <> end_) end)
    alias Exqlite.Sqlite3
    {:ok, old} = Sqlite3.open(path)

    :ok =
      Sqlite3.execute(
        old,
        """
        create table cards (id integer primary key autoincrement,
          list text not null check (list in ('todo','in_process','done','bin')), came_from text,
          position integer not null, title text not null, text text not null default '',
          created_by text not null, created_at text not null, updated_at text not null);
        create table todos (id integer primary key autoincrement,
          card_id integer not null references cards(id) on delete cascade, text text not null, done integer not null default 0);
        create table images (id text primary key, card_id integer not null references cards(id) on delete cascade,
          name text not null, type text not null, size integer not null, created_by text not null, created_at text not null, data blob not null);
        insert into cards values (3, 'bin', 'done', 0, 'Kept', 'notes', 'bob', 't1', 't1', 't2'), (9, 'todo', null, 0, 'Gone', '', 'bob', 't1', 't1');
        insert into todos (card_id, text) values (3, 'step');
        insert into images values ('i', 3, 'a.png', 'image/png', 1, 'bob', 't1', x'00');
        delete from cards where id = 9;
        """
        |> String.replace("'t1', 't1', 't2'", "'t1', 't2'")
      )

    :ok = Sqlite3.close(old)

    # Twice: the second start finds nothing left to do.
    for _ <- 1..2 do
      {:ok, db} = Store.init(path)
      ask = fn what -> Store.handle_call(what, self(), db) |> elem(1) end

      assert %{
               list: "bin",
               title: "Kept",
               text: "notes",
               updated_at: "t2",
               todos: [_],
               images: [_]
             } =
               ask.({:card, 3})

      :ok = Sqlite3.close(db)
    end

    {:ok, db} = Store.init(path)
    change = fn what -> Store.handle_call({:change, what}, self(), db) |> elem(1) end
    # It still knows the way out of the bin, and number 9 is not used again.
    assert :ok = change.({:restore, 3, "bob"})
    assert {:reply, %{list: "done"}, _} = Store.handle_call({:card, 3}, self(), db)
    assert {:ok, 10} = change.({:add_card, "declined", "New", "bob"})
    # Deleting a card still takes what is on it along.
    :ok = change.({:move, 3, "bin", 0, "bob"})
    :ok = change.({:delete, 3, "bob"})

    {:ok, left} =
      Sqlite3.prepare(db, "select (select count(*) from todos) + (select count(*) from images)")

    assert {:ok, [[0]]} = Sqlite3.fetch_all(db, left)
    Sqlite3.release(db, left)
    Sqlite3.close(db)
  end

  test "the health check answers" do
    assert text_response(get(build_conn(), "/health"), 200) == "ok"
  end
end
