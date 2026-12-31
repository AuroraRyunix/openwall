// The live page, dragging cards, and pasting screenshots.
(function () {
  var Hooks = {
    // Dragging works with a mouse. On a phone the open card has "Move to" buttons.
    Wall: {
      mounted: function () {
        var self = this, card = null;
        var mark = document.createElement("div");
        mark.className = "mark";

        var target = function (e) { return e.target.closest && e.target.closest("[data-list]"); };
        var others = function (list) {
          return Array.prototype.filter.call(list.querySelectorAll("[data-card]"), function (c) {
            return c.dataset.card !== card;
          });
        };
        // The place among the other cards: above the first one whose middle is below the mouse.
        var place = function (list, y) {
          var cards = others(list);
          for (var i = 0; i < cards.length; i++) {
            var box = cards[i].getBoundingClientRect();
            if (y < box.top + box.height / 2) return i;
          }
          return cards.length;
        };
        var tidy = function () {
          mark.remove();
          document.querySelectorAll(".over-me").forEach(function (el) { el.classList.remove("over-me"); });
        };

        this.start = function (e) {
          var el = e.target.closest && e.target.closest("[data-card]");
          if (!el) return;
          card = el.dataset.card;
          e.dataTransfer.effectAllowed = "move";
          e.dataTransfer.setData("text/plain", el.textContent.trim());
          el.classList.add("dragged");
        };
        this.over = function (e) {
          var list = target(e);
          tidy();
          if (!card || !list) return;
          e.preventDefault();
          list.classList.add("over-me");
          var box = list.querySelector(".cards");
          if (box) box.insertBefore(mark, others(list)[place(list, e.clientY)] || null);
        };
        this.drop = function (e) {
          var list = target(e);
          if (!card || !list) return;
          e.preventDefault();
          var index = list.dataset.list === "bin" ? 0 : place(list, e.clientY);
          self.pushEvent("move", { id: Number(card), list: list.dataset.list, index: index });
        };
        this.end = function () {
          tidy();
          card = null;
          document.querySelectorAll(".dragged").forEach(function (el) { el.classList.remove("dragged"); });
        };
        // On the document: the bin is in the header, outside this element.
        document.addEventListener("dragstart", this.start);
        document.addEventListener("dragover", this.over);
        document.addEventListener("drop", this.drop);
        document.addEventListener("dragend", this.end);
      },
      destroyed: function () {
        document.removeEventListener("dragstart", this.start);
        document.removeEventListener("dragover", this.over);
        document.removeEventListener("drop", this.drop);
        document.removeEventListener("dragend", this.end);
      }
    },

    // The server knows the time in UTC, the browser where its reader is.
    When: {
      mounted: function () { this.updated(); },
      updated: function () {
        var at = new Date(this.el.getAttribute("datetime"));
        this.el.textContent = at.toLocaleString("en-GB", {
          day: "numeric", month: "short", hour: "2-digit", minute: "2-digit",
          year: at.getFullYear() === new Date().getFullYear() ? undefined : "numeric"
        });
      }
    },

    Card: {
      mounted: function () {
        var self = this;
        var before = document.activeElement;
        this.back = function () { if (before && document.contains(before)) before.focus(); };
        var close = function () {
          // Leaving a field saves what was just typed in it.
          if (document.activeElement) document.activeElement.blur();
          self.pushEvent("close", {});
        };
        this.paste = function (e) {
          var files = Array.prototype.filter.call((e.clipboardData || {}).files || [], function (f) {
            return f.type.indexOf("image/") === 0;
          });
          if (!files.length) return;
          e.preventDefault();
          self.upload("pictures", files);
        };
        this.key = function (e) {
          if (e.key === "Escape") return close();
          if (e.key !== "Tab") return;
          // Keep the keyboard inside the open card.
          var all = self.el.querySelectorAll("a[href], button, input:not([type=hidden]), textarea");
          var first = all[0], last = all[all.length - 1];
          if (e.shiftKey && document.activeElement === first) { e.preventDefault(); last.focus(); }
          else if (!e.shiftKey && document.activeElement === last) { e.preventDefault(); first.focus(); }
        };
        document.addEventListener("paste", this.paste);
        document.addEventListener("keydown", this.key);
        this.el.addEventListener("mousedown", function (e) { if (e.target === self.el) close(); });
        this.handleEvent("clear", function (what) {
          var field = document.getElementById(what.id);
          if (field) field.value = "";
        });
        var first = document.getElementById("new-todo");
        if (first) first.focus({ preventScroll: true });
      },
      destroyed: function () {
        document.removeEventListener("paste", this.paste);
        document.removeEventListener("keydown", this.key);
        this.back();
      }
    }
  };

  // The splash stays until the page works, and long enough to be seen. When this
  // script does not run at all, the stylesheet takes it away.
  var ready = function () {
    var splash = document.getElementById("splash");
    if (!splash) return;
    setTimeout(function () {
      splash.classList.add("gone");
      setTimeout(function () { splash.remove(); }, 350);
    }, Math.max(0, 1000 - performance.now()));
  };

  if (!document.querySelector("[data-phx-main]")) return ready();
  window.addEventListener("phx:page-loading-stop", ready, { once: true });
  var token = document.querySelector("meta[name='csrf-token']").getAttribute("content");
  var socket = new window.LiveView.LiveSocket("/live", window.Phoenix.Socket, {
    hooks: Hooks,
    params: { _csrf_token: token }
  });
  socket.connect();
  window.liveSocket = socket;
})();
