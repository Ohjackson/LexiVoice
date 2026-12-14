// Page side of the LexiVoice extension.
// - Remembers the selection at the moment of the right-click, so the background can ask for
//   the sentence around it (it becomes the example sentence in Pickle).
// - Shows the result: a dictionary card next to the word, or a short toast.

(() => {
  if (window.__lexiVoiceLoaded) return;
  window.__lexiVoiceLoaded = true;

  const BLOCK = "p, li, td, th, dd, dt, blockquote, figcaption, h1, h2, h3, h4, h5, h6, pre, article, section, div";
  let last = null; // { sentence, rect }

  document.addEventListener(
    "contextmenu",
    () => {
      const selection = window.getSelection();
      if (!selection || selection.rangeCount === 0 || selection.isCollapsed) return;
      const range = selection.getRangeAt(0);
      last = { sentence: sentenceAround(range), rect: range.getBoundingClientRect() };
    },
    true
  );

  /** The sentence that contains the range, from the closest block's text. */
  function sentenceAround(range) {
    let node = range.startContainer;
    let block = node.nodeType === Node.ELEMENT_NODE ? node : node.parentElement;
    block = block?.closest(BLOCK) ?? document.body;
    const before = document.createRange();
    before.setStart(block, 0);
    try {
      before.setEnd(range.startContainer, range.startOffset);
    } catch {
      return "";
    }
    const text = block.textContent ?? "";
    const start = before.toString().length;
    const end = start + range.toString().length;
    if (end > text.length) return "";

    // Sentence ends: . ! ? followed by a space or quote, or a line break.
    const boundary = /[.!?。！？]["'”’)\]]*(?=\s)|\n/g;
    let from = 0;
    let to = text.length;
    for (const match of text.matchAll(boundary)) {
      const stop = match.index + match[0].length;
      if (stop <= start) from = stop;
      else if (match.index >= end) {
        to = stop;
        break;
      }
    }
    return text.slice(from, to).replace(/\s+/g, " ").trim();
  }

  browser.runtime.onMessage.addListener((message) => {
    if (message?.type === "lexivoice-context") {
      return Promise.resolve({ sentence: last?.sentence ?? "" });
    }
    if (message?.type === "lexivoice-result") {
      show(message.action, message.word, message.reply ?? {});
    }
  });

  // MARK: UI (inside a shadow root so page styles do not leak in)

  let host = null;
  function root() {
    if (host?.isConnected) return host.shadowRoot;
    host = document.createElement("lexivoice-ui");
    host.style.cssText = "all: initial; position: absolute; top: 0; left: 0; z-index: 2147483647;";
    const shadow = host.attachShadow({ mode: "open" });
    shadow.innerHTML = `<style>
      :host { color-scheme: light dark; }
      .card, .toast {
        position: absolute; box-sizing: border-box;
        font: 13px/1.45 -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", sans-serif;
        color: CanvasText; background: Canvas;
        border: 1px solid color-mix(in srgb, CanvasText 15%, transparent);
        border-radius: 10px; box-shadow: 0 8px 28px rgba(0,0,0,.22);
      }
      .card { width: 340px; max-height: 320px; display: flex; flex-direction: column; overflow: hidden; }
      .head { display: flex; align-items: baseline; gap: 8px; padding: 10px 12px 6px; }
      .word { font-size: 16px; font-weight: 600; }
      .close { margin-left: auto; border: 0; background: none; color: inherit; opacity: .55; font-size: 16px; cursor: pointer; }
      .body { padding: 0 12px 10px; overflow: auto; white-space: pre-wrap; }
      .muted { opacity: .65; }
      .actions { display: flex; gap: 6px; padding: 8px 12px; border-top: 1px solid color-mix(in srgb, CanvasText 10%, transparent); }
      .actions button {
        font: inherit; padding: 4px 10px; border-radius: 6px; cursor: pointer; color: inherit;
        border: 1px solid color-mix(in srgb, CanvasText 20%, transparent); background: transparent;
      }
      .actions button:hover { background: color-mix(in srgb, CanvasText 8%, transparent); }
      .toast { padding: 8px 12px; max-width: 320px; }
      .toast.error { border-color: #d9534f; }
    </style>`;
    document.documentElement.appendChild(host);
    document.addEventListener("mousedown", (event) => {
      if (!event.composedPath().includes(host)) clear();
    }, true);
    document.addEventListener("keydown", (event) => {
      if (event.key === "Escape") clear();
    }, true);
    return shadow;
  }

  function clear() {
    host?.shadowRoot?.querySelectorAll(".card, .toast").forEach((el) => el.remove());
  }

  /** Places an element just under the remembered selection, kept inside the viewport. */
  function place(el) {
    const rect = last?.rect ?? { left: 24, bottom: 24, top: 24 };
    const width = el.offsetWidth;
    const height = el.offsetHeight;
    let left = Math.min(Math.max(8, rect.left), window.innerWidth - width - 8);
    let top = rect.bottom + 8;
    if (top + height > window.innerHeight - 8) top = Math.max(8, rect.top - height - 8);
    el.style.left = `${left + window.scrollX}px`;
    el.style.top = `${top + window.scrollY}px`;
  }

  function element(tag, className, text) {
    const el = document.createElement(tag);
    if (className) el.className = className;
    if (text != null) el.textContent = text;
    return el;
  }

  function toast(text, isError = false, seconds = 3) {
    const shadow = root();
    shadow.querySelectorAll(".toast").forEach((el) => el.remove());
    const el = element("div", isError ? "toast error" : "toast", text);
    shadow.appendChild(el);
    place(el);
    setTimeout(() => el.remove(), seconds * 1000);
  }

  function card(word, reply) {
    const shadow = root();
    clear();
    const el = element("div", "card");
    const head = element("div", "head");
    head.append(element("span", "word", word));
    const close = element("button", "close", "×");
    close.title = "닫기";
    close.addEventListener("click", clear);
    head.append(close);
    const body = reply.ok
      ? element("div", "body", reply.definition)
      : element("div", "body muted", reply.error ?? "뜻을 찾지 못했어요.");
    const actions = element("div", "actions");
    const buttons = [["save", "Pickle에 저장"], ["speak", "듣기"]].filter(([action]) => action !== "save" || reply.canSave !== false);
    for (const [action, label] of buttons) {
      const button = element("button", null, label);
      button.addEventListener("click", () => {
        browser.runtime.sendMessage({ type: "lexivoice-run", action, word });
      });
      actions.append(button);
    }
    el.append(head, body, actions);
    shadow.appendChild(el);
    place(el);
  }

  function show(action, word, reply) {
    if (action === "define") return card(word, reply);
    if (!reply.ok) return toast(reply.error ?? "실패했어요.", true, 5);
    if (action === "save") toast(`“${word}”을(를) Pickle로 보냈어요. 결과는 알림으로 알려 드려요.`);
    if (action === "speak") toast(`LexiVoice로 “${word}” 읽는 중`, false, 2);
  }
})();
